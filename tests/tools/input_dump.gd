extends SceneTree
# Diagnostic tool (not a pass/fail suite): prints the live InputMap events of
# a few actions and the events GameInput captured from project settings.
#   <godot_console.exe> --headless --path . --script res://tests/tools/input_dump.gd
func _initialize() -> void:
	go.call_deferred()
func go() -> void:
	for action in [&"ui_accept", &"ui_cancel", &"ui_up", &"shoot"]:
		print("ACTION ",action)
		for event in InputMap.action_get_events(action):
			print(event.as_text(), " device=",event.device, " type=",event.get_class())
	var service := root.get_node("GameInput")
	print("CAPTURED=",service._project_events.keys())
	quit()
