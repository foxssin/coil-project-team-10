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
# Title-screen Options edits these bus levels live and saves them in the
# user's Godot data folder. Defaults apply only when no valid save exists.
#
# CACHING
# Every SFX is rendered once in _ready() and cached as an AudioStreamWAV.
# The music loops (16 s title, 57.6 s arena theme, 38.4 s boss theme added
# in package 3, 21.3 s game-over loop) are rendered on WorkerThreadPool
# threads so the first frame is not delayed. (Package 5 appends the 34.1 s
# "Cistern Depths" loop, about 1.5 MB, LAST in the prefetch order, so the
# order of the four older cues below is unchanged; the area cue is requested
# through the same play_music() path on every area swap, and the boss
# director's cached map cue follows the current area, so a boss-death
# restore can never restart the music of an area the player has left.)
# Startup prefetch renders them
# ONE AT A TIME in SoundBank.MUSIC_CUES order (title, arena, boss, game
# over), so at most one background render competes with the game and the
# title is never queued behind a longer cue; a scene that asks for a cue
# that is not even queued yet starts it immediately. play_music() calls made
# before a cue is ready are remembered and start automatically when the
# render finishes. Cached music costs about 5.8 MB (16-bit mono PCM: 0.7 MB
# title + 2.5 MB arena + 1.7 MB boss + 0.94 MB game over) and is never
# re-rendered.
#
# BOSS MUSIC (package 3)
# The BossDirector calls play_music(&"boss_battle") when a boss emerges and
# play_music(map cue) on the next PLAYING frame after it dies. Both go
# through the same single player and generation tokens as every other
# request, so a result screen (stop_music + stinger), Restart or Back to
# Title always wins, the upgrade/pause duck applies unchanged, and the saved
# Music/SFX bus volumes apply to the boss loop like to any other cue.
# Package 10: the optional Insight boss uses the SAME path with its own
# appended cue (&"thirsting_saint", "Mirage Litany", 29.3 s, ~1.3 MB, LAST in
# SoundBank.MUSIC_CUES so no older cue's prefetch position moves). It is
# requested by the same BossDirector at the optional boss's spawn and the
# area cue is restored after its death; there is no second audio owner.
#
# DELAYED HANDOVER (game-over loop after the defeat stinger)
# play_music_after(cue, delay, fade_in) remembers the music generation at
# the moment of the request and starts the cue only if no other play/stop
# happened in between. Restart (arena play_music), Back to Title (title
# play_music) or a pause-menu transition (stop_music) therefore cancel it
# automatically, without any timer bookkeeping in the scenes. The render is
# kicked off immediately so the cue is usually cached by the time it fires.
#
# MUSIC OWNERSHIP (one player, no stale playback)
# _current_cue is the cue the game currently WANTS. A render that finishes
# for any other cue (the player went back to the title, or a result screen
# called stop_music) is cached but never started. Every play/stop also
# bumps _music_generation, and a fade-out only stops the player if no newer
# request happened meanwhile, so an old fade can never silence new music.
#
# MUSIC GAIN = fade + duck (both in dB, added onto the player volume)
#   fade  short fade-in on every start (no click when a loop begins on a
#         non-zero sample) and the fade-out of stop_music()
#   duck  a temporary dip while the upgrade modal (or, since package 4, the
#         oasis gift modal) pauses the run, so the jingle and menu blips
#         stand out; the music keeps running. Going from the gift modal
#         straight into an upgrade modal keeps the duck (idempotent call)
# The two are tweened separately, so a fade never cancels a duck or the
# other way round. A new cue (scene change) always starts un-ducked.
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
const AUDIO_SETTINGS_PATH := "user://audio_settings.cfg"
# Volume the music fades toward before stopping (effectively silent).
const FADE_FLOOR_DB := -40.0
# Fade-in applied to every music start; too short to hear as a fade.
const MUSIC_FADE_IN_SECONDS := 0.05
# Upgrade-modal duck: depth and ramp times (down fast, back up gently).
const MUSIC_DUCK_DB := -8.0
const MUSIC_DUCK_IN_SECONDS := 0.15
const MUSIC_DUCK_OUT_SECONDS := 0.4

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
# Started voices per sound ID (StringName -> int), cleared by reset_stats().
# Lets validation assert "exactly one saber_swing for this swing" even when
# hit/death sounds of the struck enemies start in the same frame.
var sfx_counts: Dictionary = {}
# Music diagnostics for the validation scripts: how many times a music
# stream actually started, the worker render time per cue, and the
# Time.get_ticks_msec() at which each cue became playable.
var music_start_count: int = 0
var music_render_msec: Dictionary = {}  # StringName -> int
var music_ready_msec: Dictionary = {}   # StringName -> int

var _sfx_streams: Dictionary = {}      # StringName -> AudioStreamWAV
var _music_streams: Dictionary = {}    # StringName -> AudioStreamWAV (looping)
var _music_tasks: Dictionary = {}      # StringName -> WorkerThreadPool task ID
var _music_results: Dictionary = {}    # StringName -> {"pcm", "msec"}, filled by workers
var _music_failed: Dictionary = {}     # StringName -> true; prefetch skips these
var _results_mutex := Mutex.new()
var _music_player: AudioStreamPlayer
var _music_tween: Tween                # fade-in / fade-out (owns _fade_db)
var _duck_tween: Tween                 # upgrade duck (owns _duck_db)
var _current_cue: StringName = &""
var _music_generation: int = 0
var _fade_db: float = 0.0
var _duck_db: float = 0.0
var _music_ducked := false
# Fade-in to use when the wanted cue starts (immediately or after a render).
var _pending_fade_in: float = MUSIC_FADE_IN_SECONDS
# Diagnostics: delayed requests made / started / cancelled by a newer one.
var scheduled_music_requests: int = 0
var scheduled_music_started: int = 0
var scheduled_music_cancelled: int = 0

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
	_load_audio_settings()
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

	# Start the music renders in the background, one cue at a time (title
	# first); _process() queues the next cue when one finishes.
	_prefetch_next_music()


func _exit_tree() -> void:
	# Never leave a worker running past the autoload; waiting also releases
	# the task IDs cleanly. Quitting within the first few seconds therefore
	# waits for the remaining part of the arena-loop render (renders cannot
	# be interrupted half-way; the validation report lists the measured time).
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
		var result: Dictionary = _music_results.get(cue, {})
		_music_results.erase(cue)
		_results_mutex.unlock()
		var pcm: PackedByteArray = result.get("pcm", PackedByteArray())
		if pcm.is_empty():
			_music_failed[cue] = true
			push_warning("GameAudio: music cue %s rendered no samples." % cue)
			continue
		_music_streams[cue] = Synth.make_stream(pcm, true)
		music_render_msec[cue] = int(result.get("msec", 0))
		music_ready_msec[cue] = Time.get_ticks_msec()
		# Start it now only if a scene asked for THIS cue while it was
		# rendering and still wants it. A late result for a cue the game has
		# moved away from stays cached and silent (see MUSIC OWNERSHIP).
		if _current_cue == cue and not _music_player.playing:
			_start_music_stream(_music_streams[cue], _pending_fade_in)
	_prefetch_next_music()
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

func _load_audio_settings() -> void:
	# ConfigFile is stored outside the repository and exported game files.
	# Missing/malformed files fall back to defaults; inspect Variant types
	# before conversion so an edited config cannot break game startup.
	var config := ConfigFile.new()
	if config.load(AUDIO_SETTINGS_PATH) != OK:
		return
	var music: Variant = config.get_value("audio", "music", DEFAULT_MUSIC_VOLUME)
	var sfx: Variant = config.get_value("audio", "sfx", DEFAULT_SFX_VOLUME)
	if (music is float or music is int) and is_finite(float(music)):
		music_volume = clampf(float(music), 0.0, 1.0)
	if (sfx is float or sfx is int) and is_finite(float(sfx)):
		sfx_volume = clampf(float(sfx), 0.0, 1.0)


# Nest-safe developer-session leases block persistence without changing the
# live bus values. Each fixture releases its own lease on every exit path.
var debug_persistence_leases: int = 0


func save_audio_settings() -> void:
	if debug_persistence_leases > 0:
		return
	# Saving once when Options closes avoids disk writes for each slider tick.
	# A write failure never discards the live values or locks the menu.
	var config := ConfigFile.new()
	config.set_value("audio", "music", music_volume)
	config.set_value("audio", "sfx", sfx_volume)
	var error := config.save(AUDIO_SETTINGS_PATH)
	if error != OK:
		push_warning("Could not save audio settings. Error: %s" % error)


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

func play_music(cue: StringName, fade_in_seconds: float = MUSIC_FADE_IN_SECONDS) -> void:
	# Idempotent: requesting the cue that is already playing (or rendering)
	# does nothing, which is what keeps the title theme continuous between
	# the title and selection screens without duplicates or restarts.
	# fade_in_seconds defaults to the near-instant anti-click fade; the
	# game-over handover passes a long, audible fade instead.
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
	_music_generation += 1
	_pending_fade_in = maxf(MUSIC_FADE_IN_SECONDS, fade_in_seconds)
	_kill_music_tween()
	# A new cue means a new scene: never carry an upgrade duck into it.
	_reset_music_duck()
	_music_player.stop()
	_set_music_fade_db(0.0)
	if _music_streams.has(cue):
		_start_music_stream(_music_streams[cue], _pending_fade_in)
	elif not _music_tasks.has(cue):
		_start_music_render(cue)
	# Otherwise the render is in flight; _process() starts the cue later.


func play_music_after(cue: StringName, delay_seconds: float, fade_in_seconds: float = MUSIC_FADE_IN_SECONDS) -> void:
	# Schedule `cue` to replace whatever the music is doing after a delay
	# (see DELAYED HANDOVER in the header). The callback carries the current
	# generation; any play_music()/stop_music() before it fires makes the
	# request stale, and a stale request does nothing. The timer processes
	# while the tree is paused (result screens pause gameplay).
	if not SoundBank.has_music(cue):
		_warn_once(cue, "GameAudio: unknown music cue %s." % cue)
		return
	scheduled_music_requests += 1
	# Start rendering now (no-op if cached or in flight), so a slow cue is
	# usually ready when the delay ends. It is never started by the render
	# itself unless the request below is still current.
	_start_music_render(cue)
	var generation := _music_generation
	if not is_inside_tree() or delay_seconds <= 0.0:
		_on_scheduled_music(cue, generation, fade_in_seconds)
		return
	get_tree().create_timer(delay_seconds, true).timeout.connect(
		_on_scheduled_music.bind(cue, generation, fade_in_seconds))


func _on_scheduled_music(cue: StringName, generation: int, fade_in_seconds: float) -> void:
	# Ignore a handover that a newer play/stop request has superseded, e.g.
	# the player pressed Restart while the defeat stinger was still ringing.
	if generation != _music_generation:
		scheduled_music_cancelled += 1
		return
	scheduled_music_started += 1
	play_music(cue, fade_in_seconds)


func stop_music(fade_seconds: float = 0.4) -> void:
	_current_cue = &""
	_music_generation += 1
	_kill_music_tween()
	if not _music_player.playing:
		_set_music_fade_db(0.0)
		return
	if fade_seconds <= 0.0:
		_music_player.stop()
		_set_music_fade_db(0.0)
		return
	# The tween belongs to this Always-processing node, so it also runs
	# while the arena is paused (e.g. a result screen fading map music).
	# It starts from the current fade level, so calling stop_music() again
	# during a fade (or a fade-in) continues smoothly instead of jumping.
	# The callback carries this request's generation: if play_music() or
	# another stop_music() happens first, the old callback does nothing.
	_music_tween = create_tween()
	_music_tween.tween_method(_set_music_fade_db, _fade_db, FADE_FLOOR_DB, fade_seconds)
	_music_tween.tween_callback(_finish_fade_out.bind(_music_generation))


func set_music_ducked(ducked: bool) -> void:
	# Called by arena.gd when the upgrade modal opens (true) and when play
	# resumes (false). The music keeps playing underneath at a lower level.
	# Repeated calls with the same value (a burst of milestones re-presenting
	# the modal) do nothing.
	if ducked == _music_ducked:
		return
	_music_ducked = ducked
	_kill_duck_tween()
	var target := MUSIC_DUCK_DB if ducked else 0.0
	if not is_inside_tree():
		# No SceneTree for a tween (e.g. during shutdown): apply directly.
		_set_music_duck_db(target)
		return
	# Always-processing node: the ramp runs although the tree is paused.
	_duck_tween = create_tween()
	_duck_tween.tween_method(_set_music_duck_db, _duck_db, target,
		MUSIC_DUCK_IN_SECONDS if ducked else MUSIC_DUCK_OUT_SECONDS)


func is_music_ducked() -> bool:
	return _music_ducked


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


func _finish_fade_out(generation: int) -> void:
	# Ignore a fade that a newer play_music()/stop_music() has superseded.
	if generation != _music_generation:
		return
	_music_player.stop()
	_set_music_fade_db(0.0)


func _kill_music_tween() -> void:
	# Only stops the running fade; callers decide which level to continue
	# from (stop_music fades from wherever the old fade was).
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = null


func _kill_duck_tween() -> void:
	if _duck_tween != null and _duck_tween.is_valid():
		_duck_tween.kill()
	_duck_tween = null


func _reset_music_duck() -> void:
	_kill_duck_tween()
	_music_ducked = false
	_set_music_duck_db(0.0)


func _set_music_fade_db(value: float) -> void:
	_fade_db = value
	_apply_music_gain()


func _set_music_duck_db(value: float) -> void:
	_duck_db = value
	_apply_music_gain()


func _apply_music_gain() -> void:
	if _music_player != null:
		_music_player.volume_db = _fade_db + _duck_db


func _start_music_stream(stream: AudioStreamWAV, fade_in_seconds: float = MUSIC_FADE_IN_SECONDS) -> void:
	# The only place that starts the music player. A loop may begin on a
	# non-zero sample (wrapped note tails), so it fades in (50 ms by default)
	# from the floor instead of jumping to full level with a click.
	_kill_music_tween()
	_music_player.stream = stream
	_set_music_fade_db(FADE_FLOOR_DB)
	_music_player.play()
	music_start_count += 1
	if not is_inside_tree():
		# No SceneTree for a tween (private test instances): full level now.
		_set_music_fade_db(0.0)
		return
	_music_tween = create_tween()
	_music_tween.tween_method(_set_music_fade_db, FADE_FLOOR_DB, 0.0, maxf(MUSIC_FADE_IN_SECONDS, fade_in_seconds))


func _prefetch_next_music() -> void:
	# Background prefetch keeps at most one render of its own in flight and
	# goes through SoundBank.MUSIC_CUES in order. Failed cues are skipped so
	# a broken cue can never cause an endless render loop.
	if not _music_tasks.is_empty():
		return
	for cue in SoundBank.MUSIC_CUES:
		if not _music_streams.has(cue) and not _music_failed.has(cue):
			_start_music_render(cue)
			return


func _start_music_render(cue: StringName) -> void:
	if _music_tasks.has(cue) or _music_streams.has(cue):
		return
	_music_tasks[cue] = WorkerThreadPool.add_task(_render_music_task.bind(cue), false, "GameAudio music render")
	set_process(true)


func _render_music_task(cue: StringName) -> void:
	# WORKER THREAD: pure computation only, no nodes and no AudioServer.
	# The mutex protects the shared results dictionary from the main thread.
	# The arena loop takes a few seconds of GDScript work, the title well
	# under one; the measured time is kept for the validation report.
	var started := Time.get_ticks_msec()
	var pcm := Synth.to_pcm16(SoundBank.render_music(cue))
	var elapsed := Time.get_ticks_msec() - started
	_results_mutex.lock()
	_music_results[cue] = {"pcm": pcm, "msec": elapsed}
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
	sfx_counts[id] = int(sfx_counts.get(id, 0)) + 1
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
	sfx_counts.clear()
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
