class_name BossEventRules
extends Resource

# ---------------------------------------------------------------------------
# BossEventRules: WHEN boss events happen and how the rest of the run reacts
# while one is under way. Read-only tuning, like DirectorRules;
# BossSchedule (scripts/boss/boss_schedule.gd) works on a sanitized COPY.
#
# SCHEDULE (all times are ACTIVE play seconds; pause/upgrade/result freeze)
#   Endless   first event at first_event_seconds (300), then every
#             interval_seconds (300): slots 300, 600, 900 ... An "event" is
#             the arrival warning followed by the boss fight.
#   Survival  ONE event only, at max(1, survival_duration - lead) where lead
#             is survival_lead_seconds (60 -> 240 s) unless the run's
#             RunModePolicy.finale_lead_seconds overrides it. The shipped
#             Timed Survival passes 0 (BossSchedule FINALE LEAD): the finale
#             warning starts at 300 s, after its authored timeline
#             (scripts/timed/). Victory needs BOTH the full survival time AND
#             that boss defeated (see Arena); the timer alone never wins.
#             These shared rules are unchanged (Endless uses the same file).
#   Overlap   never: at most one event (warning or live boss) at a time, and
#             at most HARD_MAX_BOSSES boss alive.
#   No catch-up: when an Endless boss is finished at time t, the next event
#             is the first slot at or after t + min_gap_seconds. Slots that
#             passed during a long fight are SKIPPED, never queued, so two
#             bosses can never arrive back to back.
#   Survival safety: should the Survival boss ever leave the arena without
#             being killed (it is exempt from every cleanup, so only a bug or
#             a test could do this), a new warning starts survival_retry_seconds
#             later, because the run cannot be won without the kill.
#
# PRESSURE WHILE AN EVENT IS ACTIVE (warning or live boss)
#   The normal SpawnDirector keeps running, but:
#   - its income is multiplied by boss_income_scale (fewer adds);
#   - ordinary arrivals stop at min(max_enemies - rescue_reserved_slots,
#     boss_live_cap) live enemies (the boss counts), so the crowd stays
#     readable and the rescue carrier always finds a free slot;
#   - the reserve cap (DirectorRules.max_reserve_points) is unchanged, so the
#     end of the fight can never release a stored burst: at most the normal
#     12 banked points are waiting, exactly as after any full-cap phase.
# ---------------------------------------------------------------------------

@export_group("Schedule")
@export var first_event_seconds: float = 300.0
@export var interval_seconds: float = 300.0
@export var min_gap_seconds: float = 60.0
@export var survival_lead_seconds: float = 60.0
@export var survival_retry_seconds: float = 5.0

@export_group("Pressure during an event")
@export var boss_income_scale: float = 0.45
@export var boss_live_cap: int = 36
@export var rescue_reserved_slots: int = 1

# Absolute bounds.
const HARD_MAX_BOSSES := 1
const MIN_INTERVAL := 30.0


func sanitized() -> BossEventRules:
	var copy := BossEventRules.new()
	copy.first_event_seconds = _finite_clamp(first_event_seconds, 1.0, 1000000.0, 300.0)
	copy.interval_seconds = _finite_clamp(interval_seconds, MIN_INTERVAL, 1000000.0, 300.0)
	copy.min_gap_seconds = _finite_clamp(min_gap_seconds, 0.0, copy.interval_seconds, 60.0)
	copy.survival_lead_seconds = _finite_clamp(survival_lead_seconds, 0.0, 3600.0, 60.0)
	copy.survival_retry_seconds = _finite_clamp(survival_retry_seconds, 1.0, 120.0, 5.0)
	copy.boss_income_scale = _finite_clamp(boss_income_scale, 0.0, 1.0, 0.45)
	# The event cap only ever LOWERS the ordinary cap (SpawnDirector
	# get_ordinary_cap uses min(max_enemies - reserved, cap)); bound it by the
	# shipped cap so no data file names a value above it.
	copy.boss_live_cap = clampi(boss_live_cap, 1, DirectorRules.SHIPPED_MAX_LIVE_ENEMIES)
	copy.rescue_reserved_slots = clampi(rescue_reserved_slots, 0, 4)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
