class_name PlatformProvider
extends RefCounted

# ---------------------------------------------------------------------------
# PlatformProvider: the platform-neutral contract between local meta
# progression (the GameProgress autoload: profiles, achievements, unlocks) and
# a storefront backend (for example a future Steam adapter). The shipped game
# only ever creates the offline NullPlatformProvider; no storefront autoload
# exists and no SDK is linked. See docs/STEAM_INTEGRATION_PLAN.md for the
# adapter design and docs/META_PROGRESSION.md for the local side.
#
# RULES OF THE SEAM
#   - Gameplay never talks to a provider. GameProgress owns local profiles
#     and decides unlocks; it MIRRORS local achievement grants to a provider
#     only while it is READY. A provider failure can never erase local
#     progress or grant a local reward.
#   - Achievement and stat names passed here are the PLATFORM API names; the
#     mapping from stable local IDs lives in authored data
#     (AchievementDefinition.platform_api_name), not in code.
#   - Implementations must not block, must not throw, and must report every
#     request as accepted/refused synchronously; confirmations arrive later
#     through poll().
#   - Concrete SDK classes (for example a GodotSteam-backed provider) are
#     loaded by path only after an availability check, so this project still
#     parses and imports on machines without any native extension.
#
# READINESS STATE MACHINE (one owner: the provider itself)
#   UNAVAILABLE  no backend (default build, non-Steam distribution, missing
#                extension, debug run with platform sync disabled)
#   STARTING     initialization requested, waiting for the backend
#   READY        requests may be queued and flushed
#   FAILED       initialization or the backend failed; local play continues
#   SHUT_DOWN    terminal; nothing is accepted any more
#   UNAVAILABLE -> STARTING -> READY | FAILED;  any -> SHUT_DOWN
# ---------------------------------------------------------------------------

enum State { UNAVAILABLE, STARTING, READY, FAILED, SHUT_DOWN }

const TRANSITIONS := {
	State.UNAVAILABLE: [State.STARTING, State.SHUT_DOWN],
	State.STARTING: [State.READY, State.FAILED, State.SHUT_DOWN],
	State.READY: [State.FAILED, State.SHUT_DOWN],
	State.FAILED: [State.STARTING, State.SHUT_DOWN],
	State.SHUT_DOWN: [],
}

var state: State = State.UNAVAILABLE
# Rejected transitions (diagnostics; a stale callback cannot revive a
# shut-down provider).
var rejected_transitions: int = 0
# Human-readable reason of the last failure (developer data, English).
var last_error := ""


func get_provider_id() -> StringName:
	return &"none"


func is_ready() -> bool:
	return state == State.READY


# Backends override: request initialization. Must not block.
func start() -> bool:
	return false


# Backends override: pump callbacks. Called by the owner every frame,
# INCLUDING while the tree is paused (the owner processes Always).
func poll(_delta: float) -> void:
	pass


# Backends override: mark an achievement for upload. Returns false when the
# request cannot be accepted now (the caller keeps its local record).
func queue_achievement(_api_name: String) -> bool:
	return false


# Backends override: true only after the backend CONFIRMED the unlock.
func is_achievement_confirmed(_api_name: String) -> bool:
	return false


# Backends override: upload queued changes. Rate limited by the caller.
func flush() -> bool:
	return false


func shutdown() -> void:
	_set_state(State.SHUT_DOWN)


func _set_state(next: State) -> bool:
	if not (TRANSITIONS[state] as Array).has(next):
		rejected_transitions += 1
		return false
	state = next
	return true
