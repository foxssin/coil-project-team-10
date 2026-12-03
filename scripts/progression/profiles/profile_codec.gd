class_name ProfileCodec
extends RefCounted

# ---------------------------------------------------------------------------
# ProfileCodec: the versioned, validated JSON format of a ProfileData.
#
# FORMAT (schema version 1, UTF-8 JSON, keys sorted when written)
#   {
#     "format": "undead_dunes.profile",
#     "schema_version": 1,
#     "profile_id": "local",
#     "owner": {"kind": "local", "account": ""},
#     "revision": 4,
#     "grant_sequence": 2,
#     "counters": {"runs_completed": 3},
#     "bests": {"endless_best_seconds": 421},
#     "sets": {"survival_victory_characters": ["gunslinger"]},
#     "achievements": {"first_run_completed": 1},
#     "unlocks": {}
#   }
#
# DECODING NEVER TRUSTS THE FILE. Plain JSON only (no Resource, no script, no
# Variant object decoding). Every number must be a finite, non-negative
# integer inside ProfileData.MAX_VALUE; every key a stable id; every
# collection bounded. A wrong root type, a missing/unknown "format", a
# missing owner or a malformed header makes the whole file INVALID (the
# store then recovers a backup and keeps the unreadable file aside). Bad
# individual entries are dropped and counted in "rejected", so one damaged
# counter cannot cost the player every achievement.
#
# VERSIONING
#   schema_version > SCHEMA_VERSION   FUTURE_SCHEMA: written by a newer game.
#                                     It is never interpreted or overwritten.
#   schema_version < 1 or not an int  INVALID
#   older supported versions          upgraded step by step in _migrate()
#                                     (version 1 is the first format, so the
#                                     chain is empty today)
# A profile whose owner differs from the expected owner is FOREIGN_OWNER.
# Pure model: no autoload identifiers, no file access.
# ---------------------------------------------------------------------------

enum Status { OK, INVALID, FUTURE_SCHEMA, FOREIGN_OWNER }

const FORMAT := "undead_dunes.profile"
const SCHEMA_VERSION := 1


static func encode(profile: ProfileData) -> String:
	var sets_out := {}
	for key: Variant in profile.sets:
		sets_out[key] = Array(PackedStringArray(profile.sets[key]))
	var data := {
		"format": FORMAT,
		"schema_version": SCHEMA_VERSION,
		"profile_id": profile.profile_id,
		"owner": {"kind": profile.owner_kind, "account": profile.owner_account},
		"revision": profile.revision,
		"grant_sequence": profile.grant_sequence,
		"counters": profile.counters.duplicate(),
		"bests": profile.bests.duplicate(),
		"sets": sets_out,
		"achievements": profile.achievements.duplicate(),
		"unlocks": profile.unlocks.duplicate(),
	}
	return JSON.stringify(data, "\t", true) + "\n"


static func decode(text: String, expected: ProfileOwner) -> Dictionary:
	# Returns {"status": Status, "profile": ProfileData or null,
	#          "revision": int, "version": int, "rejected": int, "reason": String}
	# "reason" is English developer text (never shown to players).
	var result := {"status": Status.INVALID, "profile": null, "revision": -1, "version": 0,
		"rejected": 0, "reason": ""}
	if text.strip_edges().is_empty():
		result.reason = "empty file"
		return result
	var parser := JSON.new()
	if parser.parse(text) != OK:
		result.reason = "not valid JSON (truncated or damaged)"
		return result
	var root: Variant = parser.data
	if not root is Dictionary:
		result.reason = "root is not an object"
		return result
	var data: Dictionary = root
	var marker: Variant = data.get("format", null)
	if not marker is String or String(marker) != FORMAT:
		result.reason = "unknown format marker"
		return result
	var version := bounded_int(data.get("schema_version", null), 1000000)
	if version < 1:
		result.reason = "missing or invalid schema_version"
		return result
	result.version = version
	if version > SCHEMA_VERSION:
		result.status = Status.FUTURE_SCHEMA
		result.revision = maxi(-1, bounded_int(data.get("revision", null), ProfileData.MAX_VALUE))
		result.reason = "schema version %d is newer than %d" % [version, SCHEMA_VERSION]
		return result
	data = _migrate(data, version)
	var profile_id: Variant = data.get("profile_id", null)
	var owner: Variant = data.get("owner", null)
	if not profile_id is String or not ProfileOwner.is_valid_profile_id(String(profile_id)) or not owner is Dictionary:
		result.reason = "missing profile id or owner"
		return result
	var owner_data: Dictionary = owner
	var kind: Variant = owner_data.get("kind", null)
	var account: Variant = owner_data.get("account", null)
	if not kind is String or not account is String or String(kind).length() > 16 \
			or String(account).length() > ProfileOwner.MAX_ACCOUNT_LENGTH:
		result.reason = "malformed owner"
		return result
	var revision := bounded_int(data.get("revision", null), ProfileData.MAX_VALUE)
	if revision < 0:
		result.reason = "missing or invalid revision"
		return result
	result.revision = revision
	if expected != null and (String(profile_id) != expected.profile_id or not expected.matches(String(kind), String(account))):
		result.status = Status.FOREIGN_OWNER
		result.reason = "profile belongs to %s/%s" % [String(kind), String(profile_id)]
		return result
	var profile := ProfileData.new()
	profile.profile_id = String(profile_id)
	profile.owner_kind = String(kind)
	profile.owner_account = String(account)
	profile.revision = revision
	profile.grant_sequence = maxi(0, bounded_int(data.get("grant_sequence", 0), ProfileData.MAX_VALUE))
	var rejected := 0
	rejected += _read_int_map(data.get("counters", {}), profile.counters, ProfileData.MAX_COUNTERS, 0)
	rejected += _read_int_map(data.get("bests", {}), profile.bests, ProfileData.MAX_BESTS, 0)
	rejected += _read_int_map(data.get("achievements", {}), profile.achievements, ProfileData.MAX_RECORDS, 1)
	rejected += _read_int_map(data.get("unlocks", {}), profile.unlocks, ProfileData.MAX_RECORDS, 1)
	rejected += _read_sets(data.get("sets", {}), profile.sets)
	# The grant counter must stay ahead of every recorded grant, so a later
	# grant never reuses an order number (a damaged counter is repaired).
	for records: Dictionary in [profile.achievements, profile.unlocks]:
		for key: Variant in records:
			profile.grant_sequence = maxi(profile.grant_sequence, int(records[key]))
	result.status = Status.OK
	result.profile = profile
	result.rejected = rejected
	return result


static func bounded_int(value: Variant, maximum: int) -> int:
	# JSON numbers arrive as floats. Accept only finite, integral values in
	# 0..maximum; anything else (strings, bools, NaN, 1.5, -3) returns -1.
	if value is int:
		var whole := int(value)
		return whole if whole >= 0 and whole <= maximum else -1
	if not value is float:
		return -1
	var number := float(value)
	if not is_finite(number) or number != floorf(number) or number < 0.0 or number > float(maximum):
		return -1
	return int(number)


static func _read_int_map(source: Variant, target: Dictionary, limit: int, minimum: int) -> int:
	# Copies valid "key": integer entries (sorted for determinism) and
	# returns how many entries were rejected.
	if not source is Dictionary:
		return 1
	var entries: Dictionary = source
	var keys: Array = entries.keys()
	keys.sort()
	var rejected := 0
	for key: Variant in keys:
		if not key is String or not ProfileData.is_valid_key(String(key)) or target.size() >= limit:
			rejected += 1
			continue
		var amount := bounded_int(entries[key], ProfileData.MAX_VALUE)
		if amount < minimum:
			rejected += 1
			continue
		target[String(key)] = amount
	return rejected


static func _read_sets(source: Variant, target: Dictionary) -> int:
	if not source is Dictionary:
		return 1
	var entries: Dictionary = source
	var keys: Array = entries.keys()
	keys.sort()
	var rejected := 0
	for key: Variant in keys:
		var list: Variant = entries[key]
		if not key is String or not ProfileData.is_valid_key(String(key)) or not list is Array \
				or target.size() >= ProfileData.MAX_SETS:
			rejected += 1
			continue
		var values := PackedStringArray()
		for item: Variant in (list as Array):
			if not item is String or not ProfileData.is_valid_key(String(item)) or values.has(String(item)) \
					or values.size() >= ProfileData.MAX_SET_ENTRIES:
				rejected += 1
				continue
			values.append(String(item))
		values.sort()
		target[String(key)] = values
	return rejected


static func _migrate(data: Dictionary, from_version: int) -> Dictionary:
	# Upgrade an older supported schema to SCHEMA_VERSION one step at a time.
	# Version 1 is the first schema, so nothing needs converting yet. A future
	# version 2 adds a branch here, for example:
	#   if version == 1:
	#       data = _migrate_1_to_2(data)
	#       version = 2
	# Never drop earned achievements or unlocks during a migration.
	var version := from_version
	while version < SCHEMA_VERSION:
		version += 1
	return data
