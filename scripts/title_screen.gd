extends Control

# Store the arena scene's resource path in one place.
# res:// refers to the root folder of the Godot project.
# const prevents this value from being reassigned while the game runs.
const CHARACTER_SELECT_PATH := "res://scenes/character_select.tscn"

# Closing is asynchronous so the final UI cue and music fade can finish.
# This guard prevents repeated clicks from scheduling several quit timers.
var quitting := false

# Cache the menu buttons once their nodes are available in the scene tree.
# @onready delays these assignments until just before _ready() runs.
# Each $ expression follows a node path relative to this TitleScreen node.
# These paths must match the names and hierarchy in title_screen.tscn.
@onready var start_button: Button = $MarginContainer/VBoxContainer/MenuButtons/NewGameButton
@onready var options_button: Button = $MarginContainer/VBoxContainer/MenuButtons/OptionsButton
@onready var quit_button: Button = $MarginContainer/VBoxContainer/MenuButtons/QuitButton
@onready var audio_options: Control = $AudioOptions

# OptionButton is a dropdown. Its item IDs match RunSession.Mode values,
# so menu order can change without changing the meaning of a saved choice.
@onready var mode_selector: OptionButton = $MarginContainer/VBoxContainer/MenuButtons/ModeRow/ModeSelector


func _ready() -> void:
	# Runtime gate and a dynamic path keep release exports independent of the
	# optional developer scenes. There is deliberately no debug menu button.
	if OS.is_debug_build() and not RunSession.debug_cli_consumed and OS.get_cmdline_user_args().has("--debug-arena"):
		RunSession.debug_cli_consumed = true
		get_tree().change_scene_to_file.call_deferred("res://scenes/debug/debug_arena.tscn")
		return
	# Build the mode choices once. Restore the previous selection when
	# returning from the arena; a fresh game process defaults to Endless.
	# select() expects an item index, while get_item_index() resolves an ID.
	mode_selector.clear()
	mode_selector.add_item("Endless", RunSession.Mode.ENDLESS)
	# Package 3: Survival is no longer "just survive". The finale boss
	# arrives at 4:00 and must be slain; the run is won once BOTH the five
	# minutes are over and the boss is dead (it can go into overtime).
	mode_selector.add_item("Survive 5 Min", RunSession.Mode.SURVIVAL)
	# Keep the mode labels short and leave their hover tooltips empty.
	# The Survival rules still belong to the arena; this is presentation only.
	mode_selector.select(mode_selector.get_item_index(RunSession.selected_mode))
	# Godot calls _ready() after this node and its children are ready.
	# Connect each button's pressed signal to the corresponding method.
	# Connecting a signal registers the method for later; it does not
	# execute that method immediately.
	start_button.pressed.connect(_start_game)
	quit_button.pressed.connect(_quit_game)

	options_button.pressed.connect(_open_options)
	audio_options.closed.connect(_close_options)

	# Give the Start button keyboard focus when the title screen opens.
	# This lets the player activate it immediately with ui_accept
	# and navigate between focusable buttons using the UI actions.
	start_button.grab_focus()

	# Audio: GameAudio is an autoload, so it outlives this scene. Returning
	# from a run cuts any leftover result stinger, then (re)starts the title
	# theme. play_music() is idempotent, so coming back from the character
	# selection keeps the already-running loop instead of restarting it.
	# UI blips are connected after grab_focus() above; programmatic focus
	# never makes a sound, only mouse hover and navigation keys do.
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_music(&"title")
	GameAudio.connect_ui_sounds(self)
	# select() above does not emit item_selected, so connecting afterwards
	# means only a real dropdown choice by the player plays the click.
	mode_selector.item_selected.connect(_on_mode_selected)


func _open_options() -> void:
	if quitting:
		return
	# Disable the underlying menu for both keyboard and mouse interaction.
	# The fullscreen overlay also blocks clicks outside its centered panel.
	for button in [start_button, options_button, quit_button, mode_selector]:
		button.disabled = true
	GameAudio.play_sfx(&"ui_select")
	audio_options.present()


func _close_options() -> void:
	for button in [start_button, options_button, quit_button, mode_selector]:
		button.disabled = false
	options_button.grab_focus()


func _on_mode_selected(_index: int) -> void:
	GameAudio.play_sfx(&"ui_select")


func _start_game() -> void:
	# Persist only the selected mode in the autoload before replacing this
	# scene. A new arena creates its own fresh timer, score and difficulty.
	# Restart reads the same mode; Back to Title restores it in the dropdown.
	# Option IDs match RunSession.Mode; explicitly convert the UI's integer.
	RunSession.selected_mode = mode_selector.get_selected_id() as RunSession.Mode
	# The confirm blip is played by the autoload, so it keeps sounding
	# after this scene is freed by the transition below.
	GameAudio.play_sfx(&"ui_confirm")
	# Disable the Start button before requesting the scene change.
	# This prevents repeated activation while Godot replaces the menu.
	start_button.disabled = true
	mode_selector.disabled = true

	# Ask the SceneTree to load the arena from its resource path
	# and replace the current title screen scene with it.
	# The returned Error value tells us whether the request succeeded;
	# it does not contain a reference to the newly loaded scene.
	# Choose a character before constructing the fresh gameplay arena.
	var error := get_tree().change_scene_to_file(CHARACTER_SELECT_PATH)

	# OK means Godot accepted the scene change successfully.
	# If the request fails, keep the menu usable by enabling Start again.
	# Report the error code in the debugger to help identify the problem.
	if error != OK:
		start_button.disabled = false
		mode_selector.disabled = false
		push_error("Could not open character selection. Error: %s" % error)


func _quit_game() -> void:
	if quitting:
		return
	quitting = true
	start_button.disabled = true
	quit_button.disabled = true
	options_button.disabled = true
	mode_selector.disabled = true
	# Stop old effects, play a short closing cue and fade the loop. Give
	# the audio mixer time to release playback references before shutdown;
	# quitting on the same frame can leave AudioStreamPlaybackWAV warnings.
	GameAudio.stop_all_sfx()
	GameAudio.play_sfx(&"ui_back")
	GameAudio.stop_music(0.12)
	await get_tree().create_timer(0.24, true).timeout
	# This closes only the game instance, never the Godot editor.
	get_tree().quit()
