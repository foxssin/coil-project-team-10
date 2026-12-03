class_name QuicksandRules
extends Resource

# ---------------------------------------------------------------------------
# QuicksandRules: tuning of area travel. Read-only like RunRules
# and OasisRules; AreaTravelModel (scripts/areas/area_travel_model.gd) and
# AreaController work on a sanitized COPY, the shared .tres is never changed.
#
# WHAT THE NUMBERS MEAN (all times are ACTIVE play seconds: they only move
# while the arena flow is PLAYING, so pause, upgrade/oasis modals, results
# and the travel fade itself freeze them)
#   first_discovery_seconds  the surface quicksand is discovered after this
#                            much active play on the surface (90 s). Nothing
#                            can be discovered earlier and the timer is never
#                            reset by travel.
#   forming_seconds          the swirl is VISIBLE but NOT usable for this
#                            long after it appears (3 s warning). Nobody can
#                            fall in by surprise: travel always needs a
#                            deliberate channel afterwards.
#   channel_seconds          continuous seconds the player's centre must stay
#                            inside the portal ring (1.5 s). Stepping out or
#                            an ACCEPTED hit resets the progress to zero.
#   reuse_cooldown_seconds   after EVERY completed (or failed) travel, in
#                            either direction, every portal of the run is
#                            dormant for this long (30 s). One global value,
#                            so bouncing between areas cannot be spammed.
#   portal_radius            the ring radius (metres); the marker == the rule.
#   min/max_spawn_distance   the surface portal appears this far from the
#                            player's CURRENT position (8-12 m): reachable,
#                            readable, never under the player.
#   arrival_distance         arrival point distance from the destination's
#                            portal (>= HARD_MIN_ARRIVAL_DISTANCE = 4 m), so
#                            the player never lands inside a portal.
#   arrival_protection_seconds  contact protection on arrival, applied as
#                            RunState.immunity_remaining = max(existing, 2 s).
#                            It never cures and never resets the infection.
#   fade_seconds             each half of the black travel fade (0.35 s out,
#                            0.35 s in). The tree is paused during the fade.
# ---------------------------------------------------------------------------

@export_group("Discovery")
@export var first_discovery_seconds: float = 90.0
@export var discovery_roll_seconds: float = 30.0
@export_range(0.0, 1.0) var discovery_base_chance: float = 0.1
@export_range(0.0, 1.0) var discovery_chance_step: float = 0.05
@export_range(0.0, 1.0) var discovery_max_chance: float = 0.4
@export var forming_seconds: float = 3.0
@export var min_spawn_distance: float = 8.0
@export var max_spawn_distance: float = 12.0

@export_group("Channel and cooldown")
@export var channel_seconds: float = 1.5
@export var reuse_cooldown_seconds: float = 30.0
@export var portal_radius: float = 1.8

@export_group("Arrival")
@export var arrival_distance: float = 5.0
@export var arrival_protection_seconds: float = 2.0
@export var fade_seconds: float = 0.35

const HARD_MIN_ARRIVAL_DISTANCE := 4.0
const HARD_MAX_ARRIVAL_PROTECTION := 5.0
const HARD_MIN_CHANNEL := 0.5
const HARD_MAX_CHANNEL := 5.0


func sanitized() -> QuicksandRules:
	# Finite, bounded copy. The forming warning can never be shorter than one
	# second and the channel never shorter than HARD_MIN_CHANNEL, so no data
	# file can turn the quicksand into an instant trap.
	var copy := QuicksandRules.new()
	copy.first_discovery_seconds = _finite_clamp(first_discovery_seconds, 0.0, 100000.0, 90.0)
	copy.discovery_roll_seconds = _finite_clamp(discovery_roll_seconds, 1.0, 300.0, 30.0)
	copy.discovery_base_chance = _finite_clamp(discovery_base_chance, 0.0, 1.0, 0.1)
	copy.discovery_chance_step = _finite_clamp(discovery_chance_step, 0.0, 1.0, 0.05)
	copy.discovery_max_chance = _finite_clamp(discovery_max_chance, copy.discovery_base_chance, 1.0, 0.4)
	copy.forming_seconds = _finite_clamp(forming_seconds, 1.0, 30.0, 3.0)
	copy.min_spawn_distance = _finite_clamp(min_spawn_distance, 4.0, 30.0, 8.0)
	copy.max_spawn_distance = _finite_clamp(max_spawn_distance, copy.min_spawn_distance, 40.0, 12.0)
	copy.channel_seconds = _finite_clamp(channel_seconds, HARD_MIN_CHANNEL, HARD_MAX_CHANNEL, 1.5)
	copy.reuse_cooldown_seconds = _finite_clamp(reuse_cooldown_seconds, 0.0, 3600.0, 30.0)
	copy.portal_radius = _finite_clamp(portal_radius, 0.8, 4.0, 1.8)
	copy.arrival_distance = _finite_clamp(arrival_distance, HARD_MIN_ARRIVAL_DISTANCE, 20.0, 5.0)
	copy.arrival_protection_seconds = _finite_clamp(arrival_protection_seconds, 0.0, HARD_MAX_ARRIVAL_PROTECTION, 2.0)
	copy.fade_seconds = _finite_clamp(fade_seconds, 0.0, 2.0, 0.35)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
