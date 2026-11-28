extends Node

# Registered as the RunSession autoload in project.godot. An autoload
# stays in the SceneTree when the title screen or arena is replaced.
# Keep only the chosen mode here. Statistics belong to each Arena instance
# so elapsed time and kills automatically reset when restarting a run.
enum Mode { ENDLESS, SURVIVAL }

# The title stores the choice before opening the arena. Restart preserves
# it, and the title preselects it when returning. F6 on arena.tscn in a
# fresh process defaults to Endless because no menu choice was made yet.
var selected_mode: Mode = Mode.ENDLESS


func format_time(total_seconds: int) -> String:
	# Share one MM:SS formatter between HUD and result screen. Clamp below
	# zero so countdowns cannot go negative; keep minutes unbounded so
	# Endless runs lasting more than an hour still display correctly.
	var seconds := maxi(0, total_seconds)
	var minutes := floori(float(seconds) / 60.0)
	var remainder := seconds % 60
	return "%02d:%02d" % [minutes, remainder]
