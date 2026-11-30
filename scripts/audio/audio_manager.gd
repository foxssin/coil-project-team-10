extends Node

# ---------------------------------------------------------------------------
# GameAudio (autoload, see project.godot): the single owner of all playback.
#
# WHY AN AUTOLOAD
# Scenes are replaced on every transition (title -> selection -> arena ->
# title). An autoload stays in the SceneTree, so there is exactly ONE music
# player for the whole game: returning to the title can never stack a
# second copy of the theme, and the theme continues seamlessly between the
# title and the character selection.
#
# PAUSE BEHAVIOR
# process_mode is ALWAYS, so music, UI blips, the upgrade jingle and result
# stingers keep working while the arena pauses the tree. Gameplay scripts
# simply never REQUEST gameplay sounds while paused (their own processing
# stops), and delayed cues such as the shotgun pump are counted down by the
# Player node itself, so they freeze with the game and die with the scene.
#
# BUSES AND LEVELS
# Two buses are created at startup when missing: "Music" and "SFX", both
# sending to Master. A hard limiter on SFX catches rare peaks when many
# sounds coincide. Default levels (linear 0..1, applied as bus volume):
#   music_volume = 0.45 (about -7 dB), sfx_volume = 0.8 (about -2 dB)
# There is no Options menu yet; change these at runtime with
# GameAudio.music_volume = 0.3 (or edit DEFAULT_* below).
#
# CACHING
# Every SFX is rendered once in _ready() and cached as an AudioStreamWAV.
# The 16 s title loop is rendered on a WorkerThreadPool thread so the first
# frame is not delayed; play_music() calls made before it is ready are
# remembered and start automatically when the render finishes.
#
# POLYPHONY
# A fixed pool of VOICE_COUNT AudioStreamPlayers on the SFX bus plays all
# effects. Per-group limits, minimum intervals and priorities come from
# sound_bank.gd, so a wave of 80 zombies cannot produce 80 groans.
# ---------------------------------------------------------------------------

const SoundBank := preload("res://scripts/audio/sound_bank.gd")
const Synth := preload("res://scripts/audio/retro_synth.gd")

const MUSIC_BUS := &"Music"
const SFX_BUS := &"SFX"
const VOICE_COUNT := 16
const DEFAULT_MUSIC_VOLUME := 0.45
const DEFAULT_SFX_VOLUME := 0.8
# Volume the music fades toward before stopping (effectively silent).
const FADE_FLOOR_DB := -40.0

# Navigation actions that may voice a focus change (see _input()).
const NAVIGATION_ACTIONS := [&"ui_up", &"ui_down", &"ui_left", &"ui_right", &"ui_focus_next", &"ui_focus_prev"]

# Linear 0..1 levels. Setters apply them to the buses immediately.
var music_volume: float = DEFAULT_MUSIC_VOLUME: set = set_music_volume
var sfx_volume: float = DEFAULT_SFX_VOLUME: set = set_sfx_volume

# Counters for debugging and the validation scripts. "throttled" means the
# group's min_interval rejected a request, "voice_limited" means the group
# was full and does not steal, "stolen" means an older voice was restarted,
# "dropped" means every voice was busy with higher-priority sounds.
var stats := {"played": 0, "throttled": 0, "voice_limited": 0, "stolen": 0, "dropped": 0, "unknown": 0}

var _sfx_streams: Dictionary = {}      # StringName -> AudioStreamWAV
var _music_streams: Dictionary = {}    # StringName -> AudioStreamWAV (looping)
var _music_tasks: Dictionary = {}      # StringName -> WorkerThreadPool task ID
var _music_results: Dictionary = {}    # StringName -> PackedByteArray, filled by workers
var _results_mutex := Mutex.new()
var _music_player: AudioStreamPlayer
var _music_tween: Tween
var _current_cue: StringName = &""

# Parallel arrays describing the voice pool.
var _voices: Array[AudioStreamPlayer] = []
var _voice_sound: Array[StringName] = []
var _voice_started_msec: Array[int] = []
var _last_group_start_msec: Dictionary = {}  # group -> Time.get_ticks_msec()
var _warned_ids: Dictionary = {}
# Frame number of the most recent keyboard/gamepad navigation event.
var _navigation_frame: int = -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_bus(MUSIC_BUS, false)
	_ensure_bus(SFX_BUS, true)
	set_music_volume(music_volume)
	set_sfx_volume(sfx_volume)

	_music_player = AudioStreamPlayer.new()
	_music_player.name = "MusicPlayer"
	_music_player.bus = MUSIC_BUS
	add_child(_music_player)

	for index in range(VOICE_COUNT):
		var voice := AudioStreamPlayer.new()
		voice.name = "SfxVoice%d" % index
		voice.bus = SFX_BUS
		add_child(voice)
		_voices.append(voice)
		_voice_sound.append(&"")
		_voice_started_msec.append(0)

	# Render every effect once. Most last under a second; result stingers
	# are slightly longer. This is a small one-time cost before the title.
	for id in SoundBank.SFX.keys():
		var pcm := Synth.to_pcm16(SoundBank.render_sfx(id))
		_sfx_streams[id] = Synth.make_stream(pcm, false)

	# Start the long music render immediately in the background.
	for cue in SoundBank.MUSIC_CUES:
		_start_music_render(cue)


func _exit_tree() -> void:
	# Never leave a worker running past the autoload (e.g. quitting during
	# the first second); waiting also releases the task IDs cleanly.
	for task_id in _music_tasks.values():
		WorkerThreadPool.wait_for_task_completion(task_id)
	_music_tasks.clear()


func _process(_delta: float) -> void:
	# Poll background renders. Processing is disabled once none are pending.
	for cue in _music_tasks.keys():
		var task_id: int = _music_tasks[cue]
		if not WorkerThreadPool.is_task_completed(task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(task_id)
		_music_tasks.erase(cue)
		_results_mutex.lock()
		var pcm: PackedByteArray = _music_results.get(cue, PackedByteArray())
		_music_results.erase(cue)
		_results_mutex.unlock()
		if pcm.is_empty():
			push_warning("GameAudio: music cue %s rendered no samples." % cue)
			continue
		_music_streams[cue] = Synth.make_stream(pcm, true)
		# Start it now if a scene asked for this cue while it was rendering.
		if _current_cue == cue and not _music_player.playing:
			_start_music_stream(_music_streams[cue])
	if _music_tasks.is_empty():
		set_process(false)


func _input(event: InputEvent) -> void:
	# _input() runs before Control GUI handling, so when a navigation key
	# moves focus, this frame number is already recorded when the newly
	# focused button emits focus_entered. Programmatic grab_focus() calls
	# (opening a menu, restoring a selection) have no such event and stay
	# silent. Echo (held key) events count, so holding an arrow still ticks.
	# The event is only observed, never consumed.
	if not event.is_pressed():
		return
	for action in NAVIGATION_ACTIONS:
		if event.is_action_pressed(action, true):
			_navigation_frame = Engine.get_process_frames()
			return


# ---------------------------------------------------------------- volumes --

func set_music_volume(value: float) -> void:
	music_volume = clampf(value, 0.0, 1.0)
	_apply_bus_volume(MUSIC_BUS, music_volume)


func set_sfx_volume(value: float) -> void:
	sfx_volume = clampf(value, 0.0, 1.0)
	_apply_bus_volume(SFX_BUS, sfx_volume)


func _apply_bus_volume(bus_name: StringName, linear: float) -> void:
	var index := AudioServer.get_bus_index(bus_name)
	if index < 0:
		return
	# linear_to_db(0) is -inf, so mute explicitly at zero instead.
	AudioServer.set_bus_mute(index, linear <= 0.0)
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(linear, 0.0001)))


func _ensure_bus(bus_name: StringName, add_limiter: bool) -> void:
	# Respect a bus layout that already defines the bus (for example a
	# future default_bus_layout.tres made in the editor's Audio panel).
	if AudioServer.get_bus_index(bus_name) >= 0:
		return
	AudioServer.add_bus()
	var index := AudioServer.bus_count - 1
	AudioServer.set_bus_name(index, bus_name)
	AudioServer.set_bus_send(index, &"Master")
	if add_limiter:
		# Ceiling just below full scale: overlapping effects are squeezed
		# instead of clipping harshly at the output.
		var limiter := AudioEffectHardLimiter.new()
		limiter.ceiling_db = -1.0
		AudioServer.add_bus_effect(index, limiter)


# ------------------------------------------------------------------ music --

func play_music(cue: StringName) -> void:
	# Idempotent: requesting the cue that is already playing (or rendering)
	# does nothing, which is what keeps the title theme continuous between
	# the title and selection screens without duplicates or restarts.
	if cue == &"":
		stop_music()
		return
	if not SoundBank.has_music(cue):
		_warn_once(cue, "GameAudio: unknown music cue %s." % cue)
		return
	# (stop_music() clears _current_cue, so a cue that is fading out does
	# not count as "already playing" and is restarted from its beginning.)
	if cue == _current_cue and (_music_player.playing or _music_tasks.has(cue)):
		return
	_current_cue = cue
	_kill_music_tween()
	_music_player.stop()
	if _music_streams.has(cue):
		_start_music_stream(_music_streams[cue])
	elif not _music_tasks.has(cue):
		_start_music_render(cue)
	# Otherwise the render is in flight; _process() starts the cue later.


func stop_music(fade_seconds: float = 0.4) -> void:
	_current_cue = &""
	_kill_music_tween()
	if not _music_player.playing:
		return
	if fade_seconds <= 0.0:
		_music_player.stop()
		_music_player.volume_db = 0.0
		return
	# The tween belongs to this Always-processing node, so it also runs
	# while the arena is paused (e.g. a result screen fading map music).
	_music_tween = create_tween()
	_music_tween.tween_property(_music_player, "volume_db", FADE_FLOOR_DB, fade_seconds)
	_music_tween.tween_callback(_finish_fade_out)


func is_music_playing(cue: StringName = &"") -> bool:
	if not _music_player.playing:
		return false
	return cue == &"" or cue == _current_cue


func is_music_ready(cue: StringName) -> bool:
	return _music_streams.has(cue)


func get_current_music_cue() -> StringName:
	return _current_cue


func get_music_stream(cue: StringName) -> AudioStreamWAV:
	return _music_streams.get(cue, null)


func _finish_fade_out() -> void:
	_music_player.stop()
	_music_player.volume_db = 0.0


func _kill_music_tween() -> void:
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = null
	if _music_player != null:
		_music_player.volume_db = 0.0


func _start_music_stream(stream: AudioStreamWAV) -> void:
	_music_player.stream = stream
	_music_player.volume_db = 0.0
	_music_player.play()


func _start_music_render(cue: StringName) -> void:
	if _music_tasks.has(cue) or _music_streams.has(cue):
		return
	_music_tasks[cue] = WorkerThreadPool.add_task(_render_music_task.bind(cue), false, "GameAudio music render")
	set_process(true)


func _render_music_task(cue: StringName) -> void:
	# WORKER THREAD: pure computation only, no nodes and no AudioServer.
	# The mutex protects the shared results dictionary from the main thread.
	var pcm := Synth.to_pcm16(SoundBank.render_music(cue))
	_results_mutex.lock()
	_music_results[cue] = pcm
	_results_mutex.unlock()


# -------------------------------------------------------------------- sfx --

func play_sfx(id: StringName, pitch_scale: float = 1.0) -> bool:
	# Returns true when a voice actually started. An empty ID is a valid
	# "no sound" choice in definition resources and is ignored silently.
	if id == &"":
		return false
	if not _sfx_streams.has(id):
		stats["unknown"] += 1
		_warn_once(id, "GameAudio: unknown sound effect %s." % id)
		return false
	var spec := SoundBank.get_sfx_spec(id)
	var group: StringName = spec.get("group", id)
	var now := Time.get_ticks_msec()

	# 1) Throttle: at most one start per min_interval for the whole group.
	#    Several pellets/kills in the same physics frame collapse into one.
	var min_interval_msec := int(float(spec.get("min_interval", 0.0)) * 1000.0)
	if min_interval_msec > 0 and _last_group_start_msec.has(group):
		if now - int(_last_group_start_msec[group]) < min_interval_msec:
			stats["throttled"] += 1
			return false

	# 2) Per-group polyphony: steal the group's oldest voice or drop.
	var voice_index := -1
	var group_voices := _active_voices_in_group(group)
	if group_voices.size() >= int(spec.get("max_voices", 4)):
		if not bool(spec.get("steal", false)):
			stats["voice_limited"] += 1
			return false
		voice_index = _oldest_of(group_voices)
		stats["stolen"] += 1
	else:
		# 3) Global pool: a free voice, else the oldest voice whose sound
		#    has the same or lower priority. UI and stingers win over enemies.
		voice_index = _find_free_voice()
		if voice_index < 0:
			voice_index = _find_stealable_voice(int(spec.get("priority", 0)))
			if voice_index < 0:
				stats["dropped"] += 1
				return false
			stats["stolen"] += 1

	var voice := _voices[voice_index]
	voice.stop()
	voice.stream = _sfx_streams[id]
	voice.volume_db = float(spec.get("volume_db", 0.0))
	var jitter := float(spec.get("pitch_jitter", 0.0))
	voice.pitch_scale = maxf(0.05, pitch_scale * (1.0 + randf_range(-jitter, jitter)))
	voice.play()
	_voice_sound[voice_index] = id
	_voice_started_msec[voice_index] = now
	_last_group_start_msec[group] = now
	stats["played"] += 1
	return true


func stop_gameplay_sfx() -> void:
	# Called when a new arena or the title opens. Gameplay sounds (weapons,
	# enemies, stingers) from the previous scene stop; UI sounds such as the
	# Restart/Title confirmation click are left to finish naturally.
	for index in range(_voices.size()):
		if not _voices[index].playing:
			continue
		var spec := SoundBank.get_sfx_spec(_voice_sound[index])
		if bool(spec.get("gameplay", false)):
			_voices[index].stop()


func stop_all_sfx() -> void:
	# Shutdown differs from a scene transition: even old UI confirmations
	# should end before closing the audio server. Keep that operation here
	# instead of letting menu code reach into the private voice pool.
	for voice in _voices:
		voice.stop()


func get_active_voice_count(group: StringName = &"") -> int:
	if group == &"":
		var total := 0
		for voice in _voices:
			if voice.playing:
				total += 1
		return total
	return _active_voices_in_group(group).size()


func get_sfx_stream(id: StringName) -> AudioStreamWAV:
	return _sfx_streams.get(id, null)


func reset_stats() -> void:
	for key in stats.keys():
		stats[key] = 0
	_last_group_start_msec.clear()


func _active_voices_in_group(group: StringName) -> Array[int]:
	var result: Array[int] = []
	for index in range(_voices.size()):
		if not _voices[index].playing:
			continue
		var spec := SoundBank.get_sfx_spec(_voice_sound[index])
		if StringName(spec.get("group", _voice_sound[index])) == group:
			result.append(index)
	return result


func _oldest_of(indices: Array[int]) -> int:
	var best := indices[0]
	for index in indices:
		if _voice_started_msec[index] < _voice_started_msec[best]:
			best = index
	return best


func _find_free_voice() -> int:
	for index in range(_voices.size()):
		if not _voices[index].playing:
			return index
	return -1


func _find_stealable_voice(priority: int) -> int:
	var best := -1
	for index in range(_voices.size()):
		var spec := SoundBank.get_sfx_spec(_voice_sound[index])
		if int(spec.get("priority", 0)) > priority:
			continue
		if best < 0 or _voice_started_msec[index] < _voice_started_msec[best]:
			best = index
	return best


# --------------------------------------------------------------------- ui --

func connect_ui_sounds(root: Node) -> void:
	# Give every button below root a hover blip and a keyboard-focus blip.
	# Called by each menu's _ready() (and again after building dynamic
	# cards). The connections live on the buttons, so Godot removes them
	# automatically when the menu scene is freed: no stale callbacks.
	# Accept/press sounds are NOT connected here; each menu plays its own
	# confirm/back/select sound where the action is actually handled.
	for child in root.get_children():
		if child is BaseButton:
			var button := child as BaseButton
			var hover := _on_ui_hover.bind(button)
			if not button.mouse_entered.is_connected(hover):
				button.mouse_entered.connect(hover)
			var focus := _on_ui_focus.bind(button)
			if not button.focus_entered.is_connected(focus):
				button.focus_entered.connect(focus)
		connect_ui_sounds(child)


func _on_ui_hover(button: BaseButton) -> void:
	if button.disabled or not button.is_visible_in_tree():
		return
	play_sfx(&"ui_move")


func _on_ui_focus(button: BaseButton) -> void:
	# Only voice focus changes caused by a navigation key in this frame.
	if button.disabled or Engine.get_process_frames() != _navigation_frame:
		return
	play_sfx(&"ui_move")


func _warn_once(id: StringName, message: String) -> void:
	if _warned_ids.has(id):
		return
	_warned_ids[id] = true
	push_warning(message)
