class_name NullPlatformProvider
extends PlatformProvider

# ---------------------------------------------------------------------------
# NullPlatformProvider: the default backend for every build that has no
# storefront integration (itch.io, DRM-free, development, CI, debug runs).
# It never contacts a network, never loads a native library and never
# confirms anything. start() is refused, so the state stays UNAVAILABLE and
# local progression simply keeps its own records. This is not a mock of
# Steam and proves nothing about Steam behaviour.
# ---------------------------------------------------------------------------


func get_provider_id() -> StringName:
	return &"offline"


func start() -> bool:
	last_error = "No platform backend is configured for this build."
	return false
