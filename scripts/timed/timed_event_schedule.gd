class_name TimedEventSchedule
extends Resource

# ---------------------------------------------------------------------------
# TimedEventSchedule: the authored Timed Survival timeline as read-only DATA
# (data/run/standard_timed_events.tres). TimedEventModel/TimedEventController
# (scripts/timed/) work on a sanitized() COPY; nothing writes the shared file.
#
# DEFAULT TIMELINE (five active minutes; all times are ACTIVE play seconds)
#     0 -  90  warm-up: ordinary arrivals at the Timed 2x pacing clock
#    90        RUNNER RING: ring_warning_seconds of warning (audible cue, a
#              ground ring that follows the player, banner), ordinary arrivals
#              paused; then ring_count WEAK Runners (unscaled 1 HP, every
#              weapon kills one per hit) emerge on a closed ring of
#              ring_radius metres in batches of ring_batch_size every
#              ring_batch_interval seconds and converge. The escape is to
#              break through: any character shoots/slashes one Runner and
#              walks out (no dash needed). 11 m at 3.5 m/s = more than 2.9 s
#              before a standing player can be touched; at 18 slots the
#              initial gaps are about 3.2 m.
#   150        CURSED OBELISK (optional): a marked circle (obelisk_radius)
#              obelisk_distance metres away. Standing inside for
#              obelisk_hold_seconds of CONTINUOUS active time summons
#              obelisk_elite_count tracked guardian elites; genuinely
#              defeating that cohort earns ONE reward chest (1 bonus level +
#              1 Cure). Ignoring it changes nothing else. It sinks when the
#              finale warning begins unless the guardians were summoned.
#   225        CARRION VULTURE WAVE: vulture_warning_seconds of warning, then
#              vulture_subwaves staggered subwaves of vulture_per_subwave
#              birds every vulture_subwave_interval seconds; at most
#              vulture_max_alive Vultures live at once (ordinary ones
#              included). Ordinary income is multiplied by
#              vulture_income_scale for vulture_wave_seconds. Dives keep the
#              real Vulture telegraphs and the run's shared attack budget
#              (one Vulture dive at a time), so the flock never strikes at once.
#   300        FINALE: the Dune Abomination (BossSchedule, not this resource)
#
# LATE STARTS: an event that is more than late_grace_seconds overdue when its
# frame comes (a debug clock jump) is MISSED, never caught up; at most ONE
# event starts per frame. Events at or after the finale time never start.
# Tests may build their own instance with other times (no new menu mode).
# ---------------------------------------------------------------------------

@export_group("Runner ring")
@export var ring_seconds: float = 90.0
@export var ring_warning_seconds: float = 2.0
@export var ring_count: int = 18
@export var ring_radius: float = 11.0
@export var ring_batch_size: int = 6
@export var ring_batch_interval: float = 0.15
# Ordinary arrivals stay paused this long after the last batch.
@export var ring_hold_after_seconds: float = 1.0
# How long the side line keeps the "break out" objective after emission.
@export var ring_objective_seconds: float = 6.0
@export var ring_enemy: EnemyDefinition

@export_group("Cursed Obelisk")
@export var obelisk_seconds: float = 150.0
@export var obelisk_hold_seconds: float = 12.0
@export var obelisk_radius: float = 3.0
@export var obelisk_distance: float = 12.0
@export var obelisk_elites: Array[EnemyDefinition] = []
# Guardian health = base x the director's real-time health curve x the elite
# multiplier x this authored factor (deterministic, no RNG draw).
@export var obelisk_health_multiplier: float = 2.0
# Replacement spawns for guardians that left WITHOUT a genuine death.
@export var obelisk_replacements: int = 3
# Active seconds a guardian may fail to find a fair spawn point before the
# cohort is abandoned (no reward, no softlock).
@export var obelisk_spawn_give_up_seconds: float = 10.0

@export_group("Vulture wave")
@export var vulture_seconds: float = 225.0
@export var vulture_warning_seconds: float = 2.5
@export var vulture_subwaves: int = 4
@export var vulture_per_subwave: int = 2
@export var vulture_subwave_interval: float = 6.0
@export var vulture_wave_seconds: float = 30.0
@export var vulture_max_alive: int = 6
@export var vulture_income_scale: float = 0.5
@export var vulture_enemy: EnemyDefinition

@export_group("Safety")
@export var late_grace_seconds: float = 10.0

# Absolute bounds (independent of data).
const MAX_RING_COUNT := 24
const MAX_RING_BATCH := 8
const MAX_ELITES := 3
const MIN_ELITES := 2
const MAX_REPLACEMENTS := 6
const MAX_SUBWAVES := 6
const MAX_PER_SUBWAVE := 3
const MAX_VULTURES_ALIVE := 8


func sanitized() -> TimedEventSchedule:
	var copy := TimedEventSchedule.new()
	copy.ring_seconds = _finite_clamp(ring_seconds, 1.0, 3600.0, 90.0)
	copy.ring_warning_seconds = _finite_clamp(ring_warning_seconds, 1.0, 5.0, 2.0)
	copy.ring_count = clampi(ring_count, 6, MAX_RING_COUNT)
	copy.ring_radius = _finite_clamp(ring_radius, 8.0, 16.0, 11.0)
	copy.ring_batch_size = clampi(ring_batch_size, 1, MAX_RING_BATCH)
	copy.ring_batch_interval = _finite_clamp(ring_batch_interval, 0.05, 0.5, 0.15)
	copy.ring_hold_after_seconds = _finite_clamp(ring_hold_after_seconds, 0.0, 4.0, 1.0)
	copy.ring_objective_seconds = _finite_clamp(ring_objective_seconds, 1.0, 20.0, 6.0)
	copy.ring_enemy = ring_enemy
	copy.obelisk_seconds = _finite_clamp(obelisk_seconds, 1.0, 3600.0, 150.0)
	copy.obelisk_hold_seconds = _finite_clamp(obelisk_hold_seconds, 1.0, 60.0, 12.0)
	copy.obelisk_radius = _finite_clamp(obelisk_radius, 1.5, 6.0, 3.0)
	copy.obelisk_distance = _finite_clamp(obelisk_distance, 6.0, 30.0, 12.0)
	for definition in obelisk_elites:
		if definition != null and not definition.is_boss_definition() and copy.obelisk_elites.size() < MAX_ELITES:
			copy.obelisk_elites.append(definition)
	copy.obelisk_health_multiplier = _finite_clamp(obelisk_health_multiplier, 1.0, 6.0, 2.0)
	copy.obelisk_replacements = clampi(obelisk_replacements, 0, MAX_REPLACEMENTS)
	copy.obelisk_spawn_give_up_seconds = _finite_clamp(obelisk_spawn_give_up_seconds, 1.0, 60.0, 10.0)
	copy.vulture_seconds = _finite_clamp(vulture_seconds, 1.0, 3600.0, 225.0)
	copy.vulture_warning_seconds = _finite_clamp(vulture_warning_seconds, 1.0, 5.0, 2.5)
	copy.vulture_subwaves = clampi(vulture_subwaves, 1, MAX_SUBWAVES)
	copy.vulture_per_subwave = clampi(vulture_per_subwave, 1, MAX_PER_SUBWAVE)
	copy.vulture_subwave_interval = _finite_clamp(vulture_subwave_interval, 2.0, 20.0, 6.0)
	copy.vulture_wave_seconds = _finite_clamp(vulture_wave_seconds, 5.0, 90.0, 30.0)
	copy.vulture_max_alive = clampi(vulture_max_alive, 1, MAX_VULTURES_ALIVE)
	copy.vulture_income_scale = _finite_clamp(vulture_income_scale, 0.0, 1.0, 0.5)
	copy.vulture_enemy = vulture_enemy
	copy.late_grace_seconds = _finite_clamp(late_grace_seconds, 0.5, 60.0, 10.0)
	return copy


func elite_count() -> int:
	# The tracked cohort size: 2 or 3 guardians (MIN_ELITES..MAX_ELITES).
	return clampi(obelisk_elites.size(), 0, MAX_ELITES)


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
