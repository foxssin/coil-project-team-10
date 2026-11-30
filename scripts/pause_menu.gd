extends Control

# The arena owns the actual pause state and scene transitions. This Always-
# processing overlay only collects input, so it remains usable while the
# player, enemies, bullets, spawn timer and run clock are all frozen.
signal toggle_requested
signal restart_requested
signal title_requested

@onready var continue_button: Button = %ContinueButton
@onready var restart_button: Button = %RestartButton
@onready var title_button: Button = %TitleButton
var busy := false


func _ready() -> void:
	continue_button.pressed.connect(func(): toggle_requested.emit())
	restart_button.pressed.connect(func(): restart_requested.emit())
	title_button.pressed.connect(func(): title_requested.emit())
	GameAudio.connect_ui_sounds(self)


func _input(event: InputEvent) -> void:
	# Hidden Control nodes still receive _input(). That is intentional: this
	# node must also hear the first Escape while gameplay is running. The
	# arena rejects requests during upgrades/results; Escape never dismisses
	# those mandatory screens. Ignoring key repeats prevents flickering.
	if not busy and event.is_action_pressed("ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		toggle_requested.emit()


func present() -> void:
	set_busy(false)
	show()
	continue_button.grab_focus()


func set_busy(value: bool) -> void:
	# Scene replacement can be deferred by Godot. Lock all actions immediately
	# to prevent two reloads or a Continue arriving during the same transition.
	busy = value
	for button in [continue_button, restart_button, title_button]:
		button.disabled = value
