extends RefCounted

# ---------------------------------------------------------------------------
# RetroSynth: a tiny offline synthesizer for chiptune-style audio.
#
# WHAT IT DOES
# It renders "layers" (one oscillator with a pitch sweep and an envelope)
# into a mono PackedFloat32Array, then converts the result into 16-bit PCM
# for an AudioStreamWAV. Nothing here touches nodes or the AudioServer, so
# every function is safe to call from a WorkerThreadPool task (the title
# music is rendered on a worker thread by GameAudio).
#
# WAVEFORMS (the classic console palette)
#   pulse    square wave with adjustable duty cycle (0.125 thin, 0.5 hollow)
#   triangle soft bass/kick voice
#   noise    15-bit linear-feedback shift register (LFSR), like 8-bit consoles;
#            "short": true selects the metallic short-loop mode
# A noise layer may also add "lp0"/"lp1" (Hz): a one-pole low-pass filter
# whose cutoff glides between those values, used for the saber "whoosh".
#
# LAYER DICTIONARY KEYS (all optional except len)
#   wave  "pulse" | "triangle" | "noise"         at   start time (s)
#   len   duration (s)                           vol  peak amplitude 0..1
#   f0/f1 start/end frequency (Hz), exponential glide; for noise = clock rate
#   note/note_to  MIDI note numbers instead of f0/f1 (69 = A4 = 440 Hz)
#   duty  pulse duty 0.05..0.95   attack/release ramp (s)   decay  exp rate /s
#   vib_rate (Hz) / vib_depth (fraction of pitch)        seed  LFSR start
#
# CLICK/POP PREVENTION
# - every layer gets a linear attack and release ramp (min 1 sample, default
#   3 ms / 20 ms), so no layer starts or stops on a non-zero sample;
# - pulse waves are made zero-mean by subtracting their DC offset
#   (2 * duty - 1), so thin duties do not shift the waveform off center;
# - one-shots are faded over their first/last 2 ms after normalizing;
# - looping music renders with wrap_around = true: tails that run past the end are
#   added to the beginning, so the loop seam is just another sample step.
# ---------------------------------------------------------------------------

# 22.05 kHz is plenty for 8-bit style audio and halves render cost versus
# 44.1 kHz. Godot resamples to the output device rate during playback.
const SAMPLE_RATE := 22050

const WAVE_PULSE := 0
const WAVE_TRIANGLE := 1
const WAVE_NOISE := 2


static func midi_to_hz(note: float) -> float:
	# Equal temperament: every 12 semitones doubles the frequency.
	return 440.0 * pow(2.0, (note - 69.0) / 12.0)


static func new_buffer(seconds: float) -> PackedFloat32Array:
	var buffer := PackedFloat32Array()
	buffer.resize(maxi(1, ceili(seconds * SAMPLE_RATE)))
	# Explicitly zero the samples; layers are ADDED into the buffer.
	buffer.fill(0.0)
	return buffer


static func layer_end_time(layer: Dictionary) -> float:
	return float(layer.get("at", 0.0)) + float(layer.get("len", 0.1))


static func add_layer(buffer: PackedFloat32Array, layer: Dictionary, wrap_around: bool = false) -> PackedFloat32Array:
	# Mixes one layer into buffer and returns it. Callers always reassign
	# (buffer = add_layer(buffer, ...)) so the code stays correct whether a
	# packed array argument is shared or copied on write.
	var size := buffer.size()
	var start := int(float(layer.get("at", 0.0)) * SAMPLE_RATE)
	var count := int(float(layer.get("len", 0.1)) * SAMPLE_RATE)
	if count <= 0 or size == 0:
		return buffer

	var wave_name: String = layer.get("wave", "pulse")
	var wave := WAVE_PULSE
	if wave_name == "triangle":
		wave = WAVE_TRIANGLE
	elif wave_name == "noise":
		wave = WAVE_NOISE

	var f0: float = float(layer.get("f0", 440.0))
	var f1: float = float(layer.get("f1", f0))
	if layer.has("note"):
		f0 = midi_to_hz(float(layer["note"]))
		f1 = midi_to_hz(float(layer.get("note_to", layer["note"])))
	f0 = maxf(f0, 1.0)
	f1 = maxf(f1, 1.0)

	var volume: float = float(layer.get("vol", 0.5))
	var duty: float = clampf(float(layer.get("duty", 0.5)), 0.05, 0.95)
	# Mean of a +1/-1 pulse is (duty * 1 + (1 - duty) * -1) = 2 * duty - 1.
	var dc_offset: float = 2.0 * duty - 1.0
	var attack_samples: int = maxi(1, int(float(layer.get("attack", 0.003)) * SAMPLE_RATE))
	var release_samples: int = maxi(1, int(float(layer.get("release", 0.02)) * SAMPLE_RATE))
	# Exponential decay multiplies the envelope by exp(-decay / rate) per
	# sample, i.e. the level falls to 1/e after 1/decay seconds.
	var decay: float = float(layer.get("decay", 0.0))
	var decay_step: float = exp(-decay / SAMPLE_RATE)
	var decay_gain: float = 1.0
	# Exponential glide: multiplying by ratio^(1/count) each sample reaches
	# f1 exactly after count samples and sounds even across octaves.
	var frequency: float = f0
	var sweep_step: float = pow(f1 / f0, 1.0 / float(count))
	var vibrato_depth: float = float(layer.get("vib_depth", 0.0))
	var vibrato_step: float = TAU * float(layer.get("vib_rate", 0.0)) / SAMPLE_RATE

	# Noise state: the LFSR advances once per "clock" (phase wrap), giving a
	# pitch-like control over the noise color; low clocks sound grainy.
	var lfsr: int = int(layer.get("seed", 0x5A3C)) & 0x7FFF
	if lfsr == 0:
		lfsr = 1
	var tap: int = 6 if bool(layer.get("short", false)) else 1
	var noise_value: float = 1.0

	# Optional one-pole low-pass for noise: y += a * (x - y), where
	# a = 1 - exp(-2 * PI * cutoff / rate). The cutoff glides like f0 -> f1.
	var use_filter: bool = layer.has("lp0")
	var cutoff: float = float(layer.get("lp0", 1000.0))
	var cutoff_step: float = pow(maxf(float(layer.get("lp1", cutoff)), 1.0) / maxf(cutoff, 1.0), 1.0 / float(count))
	var filtered: float = 0.0

	var phase: float = 0.0
	for i in range(count):
		var index: int = start + i
		if index >= size:
			if not wrap_around:
				break
			index = index % size

		var current: float = frequency
		if vibrato_depth > 0.0:
			current *= 1.0 + vibrato_depth * sin(vibrato_step * i)
		phase += current / SAMPLE_RATE

		var sample: float = 0.0
		if wave == WAVE_NOISE:
			if phase >= 1.0:
				phase -= floorf(phase)
				# XOR bit 0 with bit 1 (long mode) or bit 6 (short mode), shift
				# right and feed the result back into bit 14.
				var bit: int = (lfsr ^ (lfsr >> tap)) & 1
				lfsr = (lfsr >> 1) | (bit << 14)
				noise_value = 1.0 if (lfsr & 1) == 1 else -1.0
			sample = noise_value
			if use_filter:
				var alpha: float = 1.0 - exp(-TAU * cutoff / SAMPLE_RATE)
				filtered += alpha * (sample - filtered)
				sample = filtered
				cutoff *= cutoff_step
		else:
			phase -= floorf(phase)
			if wave == WAVE_TRIANGLE:
				sample = 4.0 * absf(phase - 0.5) - 1.0
			else:
				sample = (1.0 if phase < duty else -1.0) - dc_offset

		var envelope: float = decay_gain
		if i < attack_samples:
			envelope *= float(i) / float(attack_samples)
		var remaining: int = count - i
		if remaining < release_samples:
			envelope *= float(remaining) / float(release_samples)
		decay_gain *= decay_step
		frequency *= sweep_step
		buffer[index] += sample * envelope * volume
	return buffer


static func peak_of(buffer: PackedFloat32Array) -> float:
	var peak := 0.0
	for value in buffer:
		peak = maxf(peak, absf(value))
	return peak


static func normalize(buffer: PackedFloat32Array, peak_target: float) -> PackedFloat32Array:
	# Scale so the loudest sample equals peak_target (< 1.0 leaves headroom
	# for several overlapping sounds). Silent buffers are returned unchanged.
	var peak := peak_of(buffer)
	if peak < 0.000001:
		return buffer
	var gain := peak_target / peak
	for i in range(buffer.size()):
		buffer[i] *= gain
	return buffer


static func fade_edges(buffer: PackedFloat32Array, seconds: float) -> PackedFloat32Array:
	# Guarantee a silent first and last sample for one-shot effects.
	var count := mini(int(seconds * SAMPLE_RATE), buffer.size() >> 1)
	if count <= 0:
		return buffer
	var last := buffer.size() - 1
	for i in range(count):
		var gain := float(i) / float(count)
		buffer[i] *= gain
		buffer[last - i] *= gain
	return buffer


static func to_pcm16(buffer: PackedFloat32Array) -> PackedByteArray:
	# Little-endian signed 16-bit samples, the layout AudioStreamWAV expects
	# for FORMAT_16_BITS. Non-finite values become silence and everything is
	# clamped, so a synthesis bug can never produce a wrapped-around click.
	var bytes := PackedByteArray()
	bytes.resize(buffer.size() * 2)
	for i in range(buffer.size()):
		var value: float = buffer[i]
		if not is_finite(value):
			value = 0.0
		bytes.encode_s16(i * 2, int(round(clampf(value, -1.0, 1.0) * 32767.0)))
	return bytes


static func make_stream(pcm: PackedByteArray, loop: bool) -> AudioStreamWAV:
	# Wraps finished PCM bytes in a playable stream. GameAudio calls this on
	# the main thread; worker threads only produce the PCM bytes.
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = pcm
	if loop:
		# loop_begin/loop_end are measured in sample frames, not bytes.
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = pcm.size() >> 1
	else:
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	return stream
