extends Control

# The arena owns the actual pause state and scene transitions. This Always-
# processing overlay only collects input, so it remains usable while the
# player, enemies, bullets, spawn timer and run clock are all frozen.
#
# INPUT, OPTIONS AND CONTROLLER LOSS
#   - The dedicated `pause` action (Escape, pad Start) opens/closes the menu
#     during play. While the menu is open, Back (ui_cancel: Escape, pad B by
#     default) also continues. Pad B no longer pauses gameplay by accident.
#   - Options (audio, language, controls) opens the shared Options modal on
#     top; its own Back closes only that layer and focus returns here.
#   - Progress opens the read-only meta-progression screen the same way.
#     The run stays paused underneath and nothing is awarded by viewing it.
#   - A controller-disconnect notice explains why the run paused and how to
#     resume. Reconnecting never resumes on its own: the player chooses
#     Continue explicitly (Arena "CONTROLLER DISCONNECT").
signal toggle_requested
signal restart_requested
signal title_requested

@onready var continue_button: Button = %ContinueButton
@onready var options_button: Button = %OptionsButton
@onready var restart_button: Button = %RestartButton
@onready var title_button: Button = %TitleButton
@onready var notice_label: Label = %Notice
@onready var hint_label: Label = $Center/Panel/Margin/Items/Hint
@onready var options: Control = $AudioOptions
@onready var progress_button: Button = %ProgressButton
@onready var progress_screen: Control = $ProgressScreen
var busy := false
# True while this pause was caused by a lost controller (notice text).
var controller_pause := false
var prompt_bar: PromptBar


func _ready() -> void:
	continue_button.pressed.connect(func(): toggle_requested.emit())
	options_button.pressed.connect(_open_options)
	restart_button.pressed.connect(func(): restart_requested.emit())
	title_button.pressed.connect(func(): title_requested.emit())
	options.connect(&"closed", _on_options_closed)
	progress_button.pressed.connect(_open_progress)
	progress_screen.connect(&"closed", _on_progress_closed)
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PAUSE_ACTION, LocText.mark("Continue")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")]])
	hint_label.add_sibling(prompt_bar)
	hint_label.hide()
	GameInput.device_mode_changed.connect(_on_device_mode_changed)
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameInput.device_mode_changed.is_connected(_on_device_mode_changed):
		GameInput.device_mode_changed.disconnect(_on_device_mode_changed)
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func _input(event: InputEvent) -> void:
	# Hidden Control nodes still receive _input(). That is intentional: this
	# node must also hear the first pause press while gameplay is running.
	# The arena rejects requests during upgrades/results; neither key ever
	# dismisses those mandatory screens. Key repeats are ignored.
	if busy or event.is_echo() or options.visible or progress_screen.visible:
		return
	var pause_pressed := event.is_action_pressed(GameInput.PAUSE_ACTION)
	var back_pressed := visible and event.is_action_pressed(&"ui_cancel")
	if pause_pressed or back_pressed:
		# Raw input is dispatched to this overlay before the input autoload.
		# Observe it before consuming it so the very first Menu/Options press
		# selects its controller prompts, including when play used the mouse.
		GameInput.observe_input(event)
		if get_viewport().is_input_handled():
			# A different pad's first press only takes input ownership.
			return
		get_viewport().set_input_as_handled()
		toggle_requested.emit()


func present(from_controller_loss: bool = false) -> void:
	set_busy(false)
	controller_pause = from_controller_loss
	options.hide()
	progress_screen.hide()
	MenuFocus.set_branch_focus($Center, true)
	_render_notice()
	show()
	_link_focus()
	continue_button.grab_focus()


func hide_menu() -> void:
	# Arena calls this when leaving PAUSED; also closes a nested Options.
	if options.visible:
		options.call(&"close")
	if progress_screen.visible:
		progress_screen.call(&"close")
	controller_pause = false
	hide()


func set_busy(value: bool) -> void:
	# Scene replacement can be deferred by Godot. Lock all actions immediately
	# to prevent two reloads or a Continue arriving during the same transition.
	busy = value
	for button in [continue_button, options_button, progress_button, restart_button, title_button]:
		button.disabled = value


func _link_focus() -> void:
	MenuFocus.link_vertical([continue_button, options_button, progress_button, restart_button, title_button])


func _open_options() -> void:
	if busy or not visible:
		return
	GameAudio.play_sfx(&"ui_select")
	MenuFocus.set_branch_focus($Center, false)
	options.call(&"present")


func _on_options_closed() -> void:
	MenuFocus.set_branch_focus($Center, true)
	if visible:
		_link_focus()
		options_button.grab_focus()


func _open_progress() -> void:
	if busy or not visible:
		return
	GameAudio.play_sfx(&"ui_select")
	MenuFocus.set_branch_focus($Center, false)
	progress_screen.call(&"present")


func _on_progress_closed() -> void:
	MenuFocus.set_branch_focus($Center, true)
	if visible:
		_link_focus()
		progress_button.grab_focus()


func _on_device_mode_changed(_mode: int) -> void:
	if visible:
		_render_notice()


func _on_locale_changed(_locale: String) -> void:
	_render_notice()


func _render_notice() -> void:
	# Shown while a controller is missing, and after a disconnect pause until
	# the player continues (it then confirms the controller is back).
	if GameInput.is_controller_lost():
		notice_label.text = LocText.translate("Controller disconnected. The run is paused. Reconnect it, or continue with keyboard and mouse.")
		notice_label.show()
	elif controller_pause:
		notice_label.text = LocText.tr_format("Input is back. Press {input:menu_confirm} on Continue when you are ready.", {})
		notice_label.show()
	else:
		notice_label.hide()
