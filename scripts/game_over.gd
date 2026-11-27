extends Control

# This UI processes while the arena is paused. Scene changes unpause
# the tree first so the new arena or title screen can run normally.
# The root node's Process Mode is Always in game_over.tscn; the script
# relies on that scene setting for button input while gameplay is paused.
# res:// starts at the Godot project root, independent of install location.
const TITLE_PATH := "res://scenes/title_screen.tscn"

# @onready caches these references once the child nodes are available.
# Both paths start at the GameOver root and follow its UI containers.
@onready var restart_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/RestartButton
@onready var title_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/TitleButton


func _ready() -> void:
	# Register callbacks for the pressed signals. Connecting does not call
	# these methods immediately; a mouse or keyboard activation does.
	restart_button.pressed.connect(_restart)
	title_button.pressed.connect(_back_to_title)


func _restart() -> void:
	# Use the shared transition method, requesting a fresh current scene.
	_change_scene(true)


func _back_to_title() -> void:
	# The false argument selects the title screen instead of a reload.
	_change_scene(false)


func _change_scene(restart: bool) -> void:
	# Disable both buttons while the scene change is being requested.
	restart_button.disabled = true
	title_button.disabled = true

	# Pausing belongs to the SceneTree, not to the current scene. Without
	# clearing it here, a replacement scene would inherit the paused tree.
	get_tree().paused = false

	# Godot scene-change methods return an Error code, not the new scene.
	# Both branches assign the result for the shared failure handling below.
	var error: Error
	if restart:
		# Recreate the arena from its saved scene. This discards existing
		# enemies/bullets and resets the player's position and spawn timers.
		error = get_tree().reload_current_scene()
	else:
		# Replace the entire arena with the existing title-screen scene.
		error = get_tree().change_scene_to_file(TITLE_PATH)
	if error != OK:
		# If loading fails, the old scene remains. Restore the paused modal
		# and enabled buttons so the player is not left in a broken state.
		get_tree().paused = true
		restart_button.disabled = false
		title_button.disabled = false
		restart_button.grab_focus()
		# Report the numeric code in Godot's debugger for troubleshooting.
		push_error("Could not change scene. Error: %s" % error)
