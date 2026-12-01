extends Node

# Registered as the RunSession autoload in project.godot. An autoload
# stays in the SceneTree when the title screen or arena is replaced.
# Keep menu choices and the one-shot debug-entry flag here. Statistics belong
# to each Arena instance, so elapsed time and kills reset when restarting.
enum Mode { ENDLESS, SURVIVAL }

# The title stores the choice before opening the arena. Restart preserves
# it, and the title preselects it when returning. F6 on arena.tscn in a
# fresh process defaults to Endless because no menu choice was made yet.
var selected_mode: Mode = Mode.ENDLESS

# Persist the chosen character as well as the game mode across scene
# changes. Weapon ranks still live on each fresh Player and never persist.
# The value is an index into CharacterCatalog.DEFINITIONS (catalog order,
# not menu display order); 0 is the default Gunslinger.
var selected_character: int = 0

# The developer command-line route is consumed once per process. Returning to
# Title from a debug fixture must not immediately launch it again.
var debug_cli_consumed := false


func format_time(total_seconds: int) -> String:
	# Share one MM:SS formatter between HUD and result screen. Clamp below
	# zero so countdowns cannot go negative; keep minutes unbounded so
	# Endless runs lasting more than an hour still display correctly.
	var seconds := maxi(0, total_seconds)
	var minutes := floori(float(seconds) / 60.0)
	var remainder := seconds % 60
	return "%02d:%02d" % [minutes, remainder]
