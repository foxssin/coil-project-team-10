extends Control

# Store the arena scene's resource path in one place.
# res:// refers to the root folder of the Godot project.
# const prevents this value from being reassigned while the game runs.
const CHARACTER_SELECT_PATH := "res://scenes/ui/menus/character_select.tscn"
# Optional developer fixture (excluded from exports; loaded only by path).
const DEBUG_ARENA_PATH := "res://scenes/debug/debug_arena.tscn"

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
# Read-only meta-progression view (achievements and content availability).
@onready var progress_button: Button = $MarginContainer/VBoxContainer/MenuButtons/ProgressButton
@onready var progress_screen: Control = $ProgressScreen
@onready var menu_root: Control = $MarginContainer
@onready var navigation_hint: Label = $MarginContainer/VBoxContainer/NavigationHint

# OptionButton is a dropdown. Its item IDs match RunSession.Mode values,
# so menu order can change without changing the meaning of a saved choice.
@onready var mode_selector: OptionButton = $MarginContainer/VBoxContainer/MenuButtons/ModeRow/ModeSelector

# Device-aware hint row replacing the fixed "Arrow keys" text.
var prompt_bar: PromptBar


func _ready() -> void:
	# Runtime gate and a dynamic path keep release exports independent of the
	# optional developer scenes. There is deliberately no debug menu button.
	if OS.is_debug_build() and not RunSession.debug_cli_consumed and OS.get_cmdline_user_args().has("--debug-arena"):
		RunSession.debug_cli_consumed = true
		get_tree().change_scene_to_file.call_deferred(DEBUG_ARENA_PATH)
		return
	# Build the mode choices once. Restore the previous selection when
	# returning from the arena; a fresh game process defaults to Endless.
	# select() expects an item index, while get_item_index() resolves an ID.
	# Item texts are English SOURCE messages; Godot translates
	# them at display, so get_item_text() keeps returning the stable source.
	mode_selector.clear()
	mode_selector.add_item(LocText.mark("Endless"), RunSession.Mode.ENDLESS)
	# Timed Survival (RunModePolicy): its own authored timeline (Runner ring,
	# optional Cursed Obelisk, Vulture wave) and the Dune Abomination finale at
	# 5:00; only the genuine finale kill wins (never the timer alone). No
	# Endless optional events; director pacing clock at 2x.
	mode_selector.add_item(LocText.mark("Survive 5 Min"), RunSession.Mode.SURVIVAL)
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
	progress_button.pressed.connect(_open_progress)
	progress_screen.connect(&"closed", _close_progress)
	# Left/Right cycles the mode without opening the popup.
	mode_selector.gui_input.connect(_cycle_mode)
	_link_focus()
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")]])
	navigation_hint.add_sibling(prompt_bar)
	navigation_hint.hide()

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


func _link_focus() -> void:
	# Explicit wrap-around order (mode -> start -> progress -> options ->
	# quit), so the D-pad and arrows never depend on geometric guesses.
	MenuFocus.link_vertical([mode_selector, start_button, progress_button, options_button, quit_button])


func _cycle_mode(event: InputEvent) -> void:
	if quitting or mode_selector.disabled or not mode_selector.has_focus():
		return
	var step := 0
	if event.is_action_pressed(&"ui_left", true):
		step = -1
	elif event.is_action_pressed(&"ui_right", true):
		step = 1
	if step == 0:
		return
	mode_selector.accept_event()
	mode_selector.select(wrapi(mode_selector.selected + step, 0, mode_selector.item_count))
	_on_mode_selected(mode_selector.selected)


func _open_options() -> void:
	if quitting:
		return
	# Disable the underlying menu for both keyboard and mouse interaction.
	# The fullscreen overlay also blocks clicks outside its centered panel.
	# The menu behind also becomes unfocusable, so a controller
	# cannot navigate out of the modal into these disabled buttons.
	_set_menu_enabled(false)
	GameAudio.play_sfx(&"ui_select")
	audio_options.present()


func _close_options() -> void:
	_set_menu_enabled(true)
	options_button.grab_focus()


func _open_progress() -> void:
	# Same modal rules as Options: the menu behind is disabled and cannot
	# take focus; Back closes only the Progress screen.
	if quitting:
		return
	_set_menu_enabled(false)
	GameAudio.play_sfx(&"ui_select")
	progress_screen.call(&"present")


func _close_progress() -> void:
	_set_menu_enabled(true)
	progress_button.grab_focus()


func _set_menu_enabled(enabled: bool) -> void:
	for button in [start_button, progress_button, options_button, quit_button, mode_selector]:
		button.disabled = not enabled
	MenuFocus.set_branch_focus(menu_root, enabled)
	if enabled:
		_link_focus()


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
	progress_button.disabled = true
	mode_selector.disabled = true
	# Stop old effects, play a short closing cue and fade the loop. Give
	# the audio mixer time to release playback references before shutdown;
	# quitting on the same frame can leave AudioStreamPlaybackWAV warnings.
	GameAudio.stop_all_sfx()
	GameInput.stop_rumble()
	GameAudio.play_sfx(&"ui_back")
	GameAudio.stop_music(0.12)
	await get_tree().create_timer(0.24, true).timeout
	# This closes only the game instance, never the Godot editor.
	get_tree().quit()
