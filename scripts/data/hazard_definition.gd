class_name HazardDefinition
extends Resource

# ---------------------------------------------------------------------------
# HazardDefinition: a temporary infectious area on the ground (package 2).
#
# WHO USES IT
# EnemyDefinition.death_hazard (the Bloated Zombie's death puddle) points at
# one of these. Any enemy (or a future boss attack module) asks for a hazard
# by emitting Enemy.hazard_requested(definition, position); the Arena checks
# its flow state and forwards the request to the HazardField node
# (scripts/hazards/hazard_field.gd), which owns every hazard in the world.
# There is no enemy-ID branch anywhere: a new hazard is a new .tres file.
#
# LIFE OF ONE HAZARD (all timers advance only while the run is PLAYING)
#   WARNING  warning_seconds: a pulsing outline ring shows the exact radius
#            and an inner disc grows towards it. It does NOT infect yet, so a
#            melee character standing on the corpse can step out.
#   ACTIVE   active_seconds: the full disc bubbles and infects. Contact is
#            judged by the Arena's normal contact poll, so the global hit
#            immunity, Sand Step protection and cures-before-contact order
#            all apply exactly as they do for zombie bites.
#   FADING   fade_seconds: harmless, fades out, then the node is freed.
#
# HARD BOUNDS (sanitized())
# Radius, lifetime and the field-wide cap are clamped so that no data file
# can carpet the arena: at most HARD_MAX_RADIUS metres for at most
# HARD_MAX_ACTIVE_SECONDS, and HazardField never holds more than
# HazardField.HARD_MAX_HAZARDS hazards (data cap max_concurrent below that).
# ---------------------------------------------------------------------------

@export var id: StringName = &"infectious_puddle"
# Radius of the visible, infecting disc (metres).
@export var radius: float = 1.5
# The player counts as inside when the horizontal distance between the
# player's centre and the hazard's centre is at most radius + contact_margin.
# The player capsule is 0.45 m wide, so 0.2 m means "a good part of the body
# is in the puddle", which matches what the eye sees from the tilted camera.
@export var contact_margin: float = 0.2
@export var warning_seconds: float = 0.6
@export var active_seconds: float = 6.0
@export var fade_seconds: float = 0.6
# Most hazards OF THIS KIND alive at once (warning + active + fading). When a
# new one is requested at the cap, the OLDEST one is evicted (see HazardField).
@export var max_concurrent: int = 6
@export var color: Color = Color(0.45, 0.85, 0.15)
# Package 3: when HazardField reaches its NODE cap it removes fading hazards
# first, then the oldest live hazard with the LOWEST cap_priority. Ordinary
# puddles keep 0 (exactly the package 2 "oldest first" rule); boss attack
# markers use 1, so a late puddle can never delete a telegraphed boss marker
# while the player is reading it.
@export_range(0, 9) var cap_priority: int = 0

@export_group("Audio")
# One cue when the hazard turns from WARNING to ACTIVE.
@export var activation_sound: StringName = &"puddle_hiss"
# An occasional ambient cue while any hazard of this kind is active near the
# player. HazardField plays at most one per bubble_interval for ALL hazards.
@export var ambient_sound: StringName = &"puddle_bubble"
@export var ambient_interval: float = 1.6

const HARD_MAX_RADIUS := 3.0
const HARD_MAX_ACTIVE_SECONDS := 20.0
const HARD_MIN_WARNING := 0.3


func sanitized() -> HazardDefinition:
	# A clamped COPY. HazardField sanitizes every request, so a puddle can
	# never be instant (no warning), huge or permanent.
	var copy := HazardDefinition.new()
	copy.id = id if id != &"" else &"hazard"
	copy.radius = _finite_clamp(radius, 0.3, HARD_MAX_RADIUS, 1.5)
	copy.contact_margin = _finite_clamp(contact_margin, 0.0, 0.5, 0.2)
	copy.warning_seconds = _finite_clamp(warning_seconds, HARD_MIN_WARNING, 3.0, 0.6)
	copy.active_seconds = _finite_clamp(active_seconds, 0.5, HARD_MAX_ACTIVE_SECONDS, 6.0)
	copy.fade_seconds = _finite_clamp(fade_seconds, 0.05, 3.0, 0.6)
	copy.max_concurrent = clampi(max_concurrent, 1, 12)
	copy.color = color
	copy.cap_priority = clampi(cap_priority, 0, 9)
	copy.activation_sound = activation_sound
	copy.ambient_sound = ambient_sound
	copy.ambient_interval = _finite_clamp(ambient_interval, 0.5, 10.0, 1.6)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
