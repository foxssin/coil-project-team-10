extends RefCounted

# ---------------------------------------------------------------------------
# SoundBank: every sound in the game, described as data and rendered by
# RetroSynth. All material is original and generated in code: no samples,
# no external packs, no copyrighted melodies.
#
# OWNERSHIP
# GameAudio (scripts/audio/audio_manager.gd) renders each SFX entry once at
# startup, caches the AudioStreamWAV and uses the playback fields below to
# decide whether a request may play. Gameplay scripts only ever pass an ID
# such as &"gun_shot"; WeaponDefinition/EnemyDefinition resources store
# these IDs, so new content can reuse sounds without code changes.
#
# PLAYBACK FIELDS (per SFX entry)
#   volume_db     mix level of this sound before the SFX bus volume
#   pitch_jitter  random +/- pitch_scale variation so repeats feel less robotic
#   group         sounds sharing a group share the limits below
#                 (all enemy deaths are one group, for example)
#   max_voices    simultaneous voices allowed for the group
#   min_interval  seconds that must pass between two starts in the group
#   steal         true: when the group is full, restart its oldest voice
#                 (weapon shots stay responsive); false: drop the request
#                 (crowd noises simply skip)
#   priority      0 enemy, 1 weapon, 2 UI, 3 stinger. When all 16 voices are
#                 busy, a request may only steal a voice of <= priority
#   gameplay      true for sounds that belong to a run; GameAudio stops them
#                 when a new arena or the title screen opens
#   layers        RetroSynth layer dictionaries (see retro_synth.gd)
#
# ADDING A SOUND
# Copy an entry, give it a new &"id", tweak its layers, and reference the ID
# from a definition resource or a play_sfx() call. It is cached automatically.
# ---------------------------------------------------------------------------

const Synth := preload("res://scripts/audio/retro_synth.gd")

# Peak level of every rendered one-shot. Volume differences come from
# volume_db, so the synthesis layers can be designed at a comfortable level.
const SFX_PEAK := 0.8
const MUSIC_PEAK := 0.6

const SFX := {
	# ---------------- UI (priority 2, processed while paused) ----------------
	&"ui_move": {
		"volume_db": -16.0, "group": &"ui_move", "max_voices": 1, "min_interval": 0.045,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 1180.0, "f1": 1240.0, "len": 0.035, "vol": 0.5, "release": 0.015},
		],
	},
	&"ui_select": {
		"volume_db": -11.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.0, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 83, "at": 0.045, "len": 0.08, "vol": 0.5, "release": 0.04},
		],
	},
	&"ui_confirm": {
		"volume_db": -10.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 72, "at": 0.0, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.05, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 84, "at": 0.1, "len": 0.12, "vol": 0.5, "decay": 8.0, "release": 0.05},
		],
	},
	&"ui_back": {
		"volume_db": -11.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 79, "at": 0.0, "len": 0.06, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 72, "at": 0.06, "len": 0.1, "vol": 0.45, "release": 0.05},
		],
	},
	&"ui_start": {
		"volume_db": -8.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 66, "at": 0.06, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.12, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.18, "len": 0.3, "vol": 0.5, "vib_rate": 6.0, "vib_depth": 0.01, "release": 0.12},
			{"wave": "triangle", "note": 50, "at": 0.0, "len": 0.45, "vol": 0.5, "release": 0.1},
		],
	},
	&"upgrade_unlock": {
		# Plays when the upgrade modal opens while the tree is paused.
		"volume_db": -8.0, "group": &"upgrade", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 74, "at": 0.0, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 78, "at": 0.07, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.14, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 86, "at": 0.21, "len": 0.3, "vol": 0.5, "vib_rate": 7.0, "vib_depth": 0.01, "release": 0.15},
			{"wave": "pulse", "duty": 0.5, "note": 86, "at": 0.245, "len": 0.25, "vol": 0.12, "release": 0.15},
			{"wave": "triangle", "f0": 300.0, "f1": 900.0, "at": 0.0, "len": 0.3, "vol": 0.25},
		],
	},
	&"upgrade_choose": {
		"volume_db": -8.0, "group": &"upgrade", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 420.0, "f1": 1700.0, "at": 0.0, "len": 0.16, "vol": 0.45, "release": 0.03},
			{"wave": "pulse", "duty": 0.5, "note": 86, "at": 0.14, "len": 0.22, "vol": 0.4, "decay": 6.0, "release": 0.1},
			{"wave": "triangle", "note": 74, "at": 0.14, "len": 0.22, "vol": 0.4, "release": 0.1},
		],
	},

	# ---------------- Weapons (priority 1, one per attack trigger) ----------
	&"gun_shot": {
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"gun", "max_voices": 3,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 1100.0, "f1": 180.0, "len": 0.09, "vol": 0.6, "decay": 22.0, "attack": 0.001},
			{"wave": "noise", "f0": 12000.0, "len": 0.05, "vol": 0.5, "decay": 60.0, "attack": 0.001},
		],
	},
	&"saber_swing": {
		# Filtered noise whose cutoff rises: an airy "whoosh", not a gunshot.
		"volume_db": -9.0, "pitch_jitter": 0.08, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 4200.0, "len": 0.17, "vol": 0.9, "attack": 0.04, "release": 0.09},
			{"wave": "triangle", "f0": 260.0, "f1": 140.0, "len": 0.12, "vol": 0.2, "attack": 0.01},
		],
	},
	&"shotgun_blast": {
		# ONE blast per trigger: player.gd plays it outside the pellet loop.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.26, "vol": 0.8, "decay": 13.0, "attack": 0.001, "release": 0.05},
			{"wave": "pulse", "duty": 0.5, "f0": 160.0, "f1": 45.0, "len": 0.17, "vol": 0.7, "decay": 15.0, "attack": 0.001},
			{"wave": "noise", "f0": 3000.0, "len": 0.08, "vol": 0.3, "decay": 40.0, "attack": 0.001, "seed": 0x1234},
		],
	},
	&"shotgun_pump": {
		# Two mechanical clicks ("chk-chak") about 110 ms apart. Player
		# schedules it at 45% of the current cooldown after each blast.
		"volume_db": -10.0, "pitch_jitter": 0.03, "group": &"pump", "max_voices": 1,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 15000.0, "at": 0.0, "len": 0.025, "vol": 0.7, "decay": 110.0, "attack": 0.001, "release": 0.005},
			{"wave": "pulse", "duty": 0.5, "f0": 1300.0, "f1": 800.0, "at": 0.0, "len": 0.018, "vol": 0.3, "attack": 0.001, "release": 0.005},
			{"wave": "noise", "f0": 7000.0, "at": 0.11, "len": 0.045, "vol": 0.85, "decay": 60.0, "attack": 0.001, "release": 0.01, "seed": 0x2D11},
			{"wave": "pulse", "duty": 0.5, "f0": 520.0, "f1": 300.0, "at": 0.11, "len": 0.035, "vol": 0.45, "attack": 0.001, "release": 0.01},
			{"wave": "triangle", "f0": 180.0, "f1": 120.0, "at": 0.11, "len": 0.05, "vol": 0.3, "attack": 0.001},
		],
	},

	# ---------------- Enemies (priority 0, heavily throttled) --------------
	&"enemy_hit": {
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 6000.0, "len": 0.05, "vol": 0.6, "decay": 55.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 520.0, "f1": 260.0, "len": 0.05, "vol": 0.45, "attack": 0.001, "release": 0.01},
		],
	},
	&"walker_groan": {
		"volume_db": -18.0, "pitch_jitter": 0.1, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 150.0, "f1": 118.0, "len": 0.45, "vol": 0.5, "vib_rate": 6.0, "vib_depth": 0.04, "attack": 0.05, "release": 0.15},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 300.0, "len": 0.45, "vol": 0.25, "attack": 0.05, "release": 0.15},
		],
	},
	&"runner_shriek": {
		"volume_db": -19.0, "pitch_jitter": 0.1, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 430.0, "f1": 720.0, "len": 0.22, "vol": 0.45, "vib_rate": 13.0, "vib_depth": 0.03, "attack": 0.02, "release": 0.08},
			{"wave": "noise", "short": true, "f0": 8000.0, "len": 0.1, "vol": 0.08, "attack": 0.02},
		],
	},
	&"tank_roar": {
		"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 92.0, "f1": 68.0, "len": 0.6, "vol": 0.55, "vib_rate": 4.0, "vib_depth": 0.05, "attack": 0.08, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 380.0, "lp1": 200.0, "len": 0.6, "vol": 0.4, "attack": 0.08, "release": 0.2},
			{"wave": "triangle", "f0": 70.0, "f1": 55.0, "len": 0.6, "vol": 0.4, "attack": 0.08, "release": 0.2},
		],
	},
	&"walker_death": {
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 5000.0, "len": 0.2, "vol": 0.6, "decay": 15.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 320.0, "f1": 80.0, "len": 0.2, "vol": 0.5, "release": 0.05},
		],
	},
	&"runner_death": {
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "len": 0.14, "vol": 0.5, "decay": 25.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 620.0, "f1": 150.0, "len": 0.14, "vol": 0.45, "release": 0.04},
		],
	},
	&"tank_death": {
		"volume_db": -12.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 3500.0, "len": 0.45, "vol": 0.7, "decay": 7.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 200.0, "f1": 40.0, "len": 0.4, "vol": 0.6, "release": 0.1},
			{"wave": "triangle", "f0": 110.0, "f1": 40.0, "len": 0.45, "vol": 0.5, "release": 0.1},
		],
	},

	# ---------------- Result stingers (priority 3) ------------------------
	&"victory": {
		"volume_db": -7.0, "group": &"stinger", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 66, "at": 0.15, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.3, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.45, "len": 0.8, "vol": 0.5, "vib_rate": 5.5, "vib_depth": 0.008, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 66, "at": 0.45, "len": 0.8, "vol": 0.25, "release": 0.3},
			{"wave": "triangle", "note": 50, "at": 0.0, "len": 0.45, "vol": 0.35},
			{"wave": "triangle", "note": 38, "at": 0.45, "len": 0.8, "vol": 0.5, "release": 0.3},
			{"wave": "noise", "f0": 9000.0, "at": 0.45, "len": 0.2, "vol": 0.25, "decay": 15.0, "attack": 0.001},
		],
	},
	&"defeat": {
		"volume_db": -7.0, "group": &"stinger", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 69, "at": 0.0, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 65, "at": 0.24, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 62, "at": 0.48, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 61, "note_to": 56, "at": 0.72, "len": 0.9, "vol": 0.45, "vib_rate": 5.0, "vib_depth": 0.015, "release": 0.4},
			{"wave": "triangle", "note": 38, "note_to": 33, "at": 0.72, "len": 0.9, "vol": 0.5, "release": 0.4},
			{"wave": "noise", "f0": 22050.0, "lp0": 800.0, "lp1": 150.0, "at": 0.72, "len": 0.7, "vol": 0.2, "attack": 0.05, "release": 0.3},
		],
	},
}

# ---------------------------------------------------------------------------
# TITLE THEME "Restless Sands" (original composition for this project)
# 8 bars of 4/4 at 120 BPM = exactly 16.0 s, looped seamlessly.
# Key: D Phrygian dominant (D Eb F# G A Bb C), a common "desert" color.
# Chords per bar: D | Eb | D | Cm | Gm | Eb | D | Eb (the final Eb leans back
# into the D of bar 1, so the loop point feels like a resolution).
# Voices: pulse lead (25% duty) + quiet echo, thin 12.5% pulse arpeggio,
# triangle bass, and triangle-kick / noise snare / short-noise hi-hat drums.
# Timing unit: one "step" = a sixteenth note = 0.125 s.
# ---------------------------------------------------------------------------
const TITLE_BPM := 120.0
const TITLE_BARS := 8
# [start step, length in steps, MIDI note]
const TITLE_LEAD := [
	[0, 4, 69], [4, 2, 66], [6, 2, 67], [8, 2, 69], [10, 2, 70], [12, 4, 69],
	[16, 6, 67], [22, 2, 66], [24, 4, 63], [28, 4, 62],
	[32, 2, 74], [34, 2, 72], [36, 2, 70], [38, 2, 69], [40, 2, 67], [42, 2, 69], [44, 4, 66],
	[48, 4, 67], [52, 2, 63], [54, 2, 67], [56, 8, 72],
	[64, 4, 70], [68, 2, 69], [70, 2, 67], [72, 4, 74], [76, 4, 70],
	[80, 2, 72], [82, 2, 70], [84, 4, 67], [88, 4, 75], [92, 4, 74],
	[96, 4, 69], [100, 2, 66], [102, 2, 69], [104, 6, 74], [110, 2, 72],
	[112, 2, 70], [114, 2, 69], [116, 2, 67], [118, 2, 66], [120, 4, 63],
]
# One chord (four MIDI notes) per bar for the arpeggio voice.
const TITLE_CHORDS := [
	[50, 54, 57, 62], [51, 55, 58, 63], [50, 54, 57, 62], [48, 51, 55, 60],
	[55, 58, 62, 67], [51, 55, 58, 63], [50, 54, 57, 62], [51, 55, 58, 63],
]
# Chord-tone index for each eighth note of a bar.
const ARP_PATTERN := [0, 1, 2, 3, 2, 1, 2, 3]
# Bass root per bar (octave 2) and its eighth-note offsets: root, fifth, octave.
const TITLE_BASS := [38, 39, 38, 36, 43, 39, 38, 39]
const BASS_PATTERN := [0, 0, 7, 0, 0, 7, 12, 7]

const MUSIC_CUES := [&"title"]


static func has_sfx(id: StringName) -> bool:
	return SFX.has(id)


static func get_sfx_spec(id: StringName) -> Dictionary:
	return SFX.get(id, {})


static func render_sfx(id: StringName) -> PackedFloat32Array:
	# Mix all layers of one effect into a buffer just long enough for the
	# latest-ending layer, then normalize and fade the edges.
	var spec: Dictionary = SFX[id]
	var layers: Array = spec["layers"]
	var length := 0.0
	for layer in layers:
		length = maxf(length, Synth.layer_end_time(layer))
	var buffer := Synth.new_buffer(length + 0.01)
	for layer in layers:
		buffer = Synth.add_layer(buffer, layer, false)
	buffer = Synth.normalize(buffer, SFX_PEAK)
	return Synth.fade_edges(buffer, 0.002)


static func has_music(cue: StringName) -> bool:
	return MUSIC_CUES.has(cue)


static func render_music(cue: StringName) -> PackedFloat32Array:
	# Runs on a WorkerThreadPool thread: pure computation only.
	if cue == &"title":
		return _render_title_theme()
	return PackedFloat32Array()


static func _render_title_theme() -> PackedFloat32Array:
	var step := 60.0 / TITLE_BPM / 4.0
	var buffer := Synth.new_buffer(TITLE_BARS * 16 * step)

	# Lead melody plus a quiet dotted-eighth echo (3 steps later). wrap_around
	# lets the echo of the last notes continue at the start of the loop.
	for note in TITLE_LEAD:
		var start: float = float(note[0]) * step
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": note[2], "at": start,
			"len": steps * step * 0.92, "vol": 0.2, "attack": 0.004, "release": 0.05,
		}
		if steps >= 4:
			# Gentle vibrato only on held notes, like a hand-tuned chip track.
			lead["vib_rate"] = 5.5
			lead["vib_depth"] = 0.006
		buffer = Synth.add_layer(buffer, lead, true)
		var echo := lead.duplicate()
		echo["at"] = start + 3.0 * step
		echo["vol"] = 0.06
		echo["duty"] = 0.5
		buffer = Synth.add_layer(buffer, echo, true)

	for bar in range(TITLE_BARS):
		var bar_start := float(bar * 16) * step
		var chord: Array = TITLE_CHORDS[bar]
		var root: int = TITLE_BASS[bar]
		for eighth in range(8):
			var at := bar_start + float(eighth * 2) * step
			# Arpeggio: thin pulse, short decaying blips.
			buffer = Synth.add_layer(buffer, {
				"wave": "pulse", "duty": 0.125, "note": chord[ARP_PATTERN[eighth]], "at": at,
				"len": 0.18, "vol": 0.07, "decay": 5.0, "release": 0.04,
			}, true)
			# Bass: triangle eighth notes, slightly detached.
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "note": root + int(BASS_PATTERN[eighth]), "at": at,
				"len": 0.22, "vol": 0.34, "attack": 0.005, "release": 0.03,
			}, true)

		# Drums. Kick on beats 1 and 3 (plus a pickup in bars 4 and 8),
		# snare on 2 and 4, closed hats on the off-beats.
		var kicks := [0, 8]
		if bar == 3 or bar == 7:
			kicks = [0, 6, 8]
		for kick in kicks:
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "f0": 160.0, "f1": 50.0, "at": bar_start + float(kick) * step,
				"len": 0.1, "vol": 0.5, "decay": 18.0, "attack": 0.001, "release": 0.02,
			}, true)
		for snare in [4, 12]:
			var snare_at := bar_start + float(snare) * step
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "f0": 9000.0, "at": snare_at, "len": 0.13, "vol": 0.22,
				"decay": 22.0, "attack": 0.001,
			}, true)
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "f0": 240.0, "f1": 170.0, "at": snare_at, "len": 0.05,
				"vol": 0.18, "attack": 0.001,
			}, true)
		for hat in [2, 6, 10, 14]:
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "short": true, "f0": 14000.0, "at": bar_start + float(hat) * step,
				"len": 0.035, "vol": 0.07, "decay": 70.0, "attack": 0.001,
			}, true)
		if bar >= 4:
			# Second half: an extra open hat on the last off-beat adds drive.
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "f0": 12000.0, "at": bar_start + 15.0 * step, "len": 0.1,
				"vol": 0.05, "decay": 20.0, "attack": 0.001,
			}, true)

	return Synth.normalize(buffer, MUSIC_PEAK)
