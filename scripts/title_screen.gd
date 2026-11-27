extends Control

# Store the arena scene's resource path in one place.
# res:// refers to the root folder of the Godot project.
# const prevents this value from being reassigned while the game runs.
const ARENA_PATH := "res://scenes/arena.tscn"

# Cache the menu buttons once their nodes are available in the scene tree.
# @onready delays these assignments until just before _ready() runs.
# Each $ expression follows a node path relative to this TitleScreen node.
# These paths must match the names and hierarchy in title_screen.tscn.
@onready var start_button: Button = $MarginContainer/VBoxContainer/MenuButtons/NewGameButton
@onready var controls_button: Button = $MarginContainer/VBoxContainer/MenuButtons/ControlsButton
@onready var quit_button: Button = $MarginContainer/VBoxContainer/MenuButtons/QuitButton


func _ready() -> void:
	# Godot calls _ready() after this node and its children are ready.
	# Connect each button's pressed signal to the corresponding method.
	# Connecting a signal registers the method for later; it does not
	# execute that method immediately.
	start_button.pressed.connect(_start_game)
	quit_button.pressed.connect(_quit_game)

	# The Controls button is cached above, but this script does not
	# connect it to a method yet. Unless its signal is connected elsewhere,
	# pressing it will currently do nothing.

	# Give the Start button keyboard focus when the title screen opens.
	# This lets the player activate it immediately with ui_accept
	# and navigate between focusable buttons using the UI actions.
	start_button.grab_focus()


func _start_game() -> void:
	# Disable the Start button before requesting the scene change.
	# This prevents repeated activation while Godot replaces the menu.
	start_button.disabled = true

	# Ask the SceneTree to load the arena from its resource path
	# and replace the current title screen scene with it.
	# The returned Error value tells us whether the request succeeded;
	# it does not contain a reference to the newly loaded scene.
	var error := get_tree().change_scene_to_file(ARENA_PATH)

	# OK means Godot accepted the scene change successfully.
	# If the request fails, keep the menu usable by enabling Start again.
	# Report the error code in the debugger to help identify the problem.
	if error != OK:
		start_button.disabled = false
		push_error("Could not open arena.tscn. Error: %s" % error)


func _quit_game() -> void:
	# Ask the SceneTree to shut down the running game.
	# When testing from the editor, this stops the game instance;
	# the Godot editor itself stays open.
	get_tree().quit()
