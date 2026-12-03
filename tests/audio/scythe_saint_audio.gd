extends SceneTree

# Renders the Thirsting Saint music, the Scythe swing and every saint_* SFX
# recipe and checks length, finiteness and peak level. Versioned test suite,
# never exported.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/audio/scythe_saint_audio.gd
# Prints "AUDIO PCM checked=N failed=M"; exits 1 on failure.

func _initialize():
	call_deferred("run")

func run():
	var bank = load("res://scripts/audio/sound_bank.gd")
	var constants: Dictionary = bank.get_script_constant_map()
	var count := 0
	var failures := 0
	var ids: Array = [&"thirsting_saint", &"scythe_swing"]
	for id in constants.SFX.keys():
		if String(id).begins_with("saint_"):
			ids.append(id)
	for id in ids:
		var music: bool = id == &"thirsting_saint"
		var pcm: PackedFloat32Array = bank.render_music(id) if music else bank.render_sfx(id)
		var peak := 0.0
		var finite := true
		for sample in pcm:
			if not is_finite(sample):
				finite = false
			peak = maxf(peak, absf(sample))
		var expected: int = bank.get_music_loop_frames(id) if music else pcm.size()
		if pcm.is_empty() or pcm.size() != expected or not finite or peak <= 0.0 or peak > (0.5001 if music else 0.8001):
			failures += 1
		print("PCM ", id, " frames=", pcm.size(), " peak=", peak, " finite=", finite)
		count += 1
	root.get_node("GameAudio").stop_all_sfx()
	root.get_node("GameAudio").stop_music(0.0)
	await create_timer(0.25, true, false, true).timeout
	print("AUDIO PCM checked=", count, " failed=", failures)
	quit(1 if failures > 0 else 0)
