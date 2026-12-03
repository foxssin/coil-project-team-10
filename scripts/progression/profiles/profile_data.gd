class_name ProfileData
extends RefCounted

# ---------------------------------------------------------------------------
# ProfileData: the in-memory meta-progression profile of ONE owner.
#
# It holds aggregates only, never a ledger of individual runs or events:
#   counters      metric -> non-negative integer that only grows (sums)
#   bests         metric -> best value reached (maximum)
#   sets          metric -> distinct stable ids (for example the character
#                 ids that won a Survival run)
#   achievements  achievement id -> grant sequence number (earned once)
#   unlocks       unlock id -> grant sequence number (granted once)
# Every key is a stable lowercase id (see is_valid_key). Unknown ids that a
# later version of the game wrote, or content that was removed, are kept
# untouched so they survive a round trip.
#
# Every mutator is bounded (MAX_* constants) and idempotent where it records
# a grant. Nothing here touches files: ProfileCodec turns it into JSON and
# ProfileStore writes it. Pure model, no autoload identifiers.
# ---------------------------------------------------------------------------

const MAX_VALUE := 1000000000
const MAX_KEY_LENGTH := 64
const MAX_COUNTERS := 128
const MAX_BESTS := 64
const MAX_SETS := 32
const MAX_SET_ENTRIES := 64
const MAX_RECORDS := 256

var profile_id: String = ProfileOwner.LOCAL_PROFILE_ID
var owner_kind: String = ProfileOwner.KIND_LOCAL
var owner_account: String = ""
# Incremented by every save attempt (diagnostics and recovery:
# the newest valid copy on disk wins).
var revision: int = 0
# Monotonic counter handing out the order in which grants happened.
var grant_sequence: int = 0
var counters: Dictionary = {}
var bests: Dictionary = {}
var sets: Dictionary = {}
var achievements: Dictionary = {}
var unlocks: Dictionary = {}


static func create(owner: ProfileOwner) -> ProfileData:
	var result := ProfileData.new()
	result.profile_id = owner.profile_id
	result.owner_kind = owner.kind
	result.owner_account = owner.account
	return result


static func is_valid_key(key: String) -> bool:
	# Stable ids: a lowercase letter, then lowercase letters, digits, "_" or
	# "." (namespaces such as "character.gunslinger"). Max 64 characters.
	if key.is_empty() or key.length() > MAX_KEY_LENGTH:
		return false
	for index in range(key.length()):
		var code := key.unicode_at(index)
		var lower := code >= 97 and code <= 122
		if index == 0:
			if not lower:
				return false
			continue
		var digit := code >= 48 and code <= 57
		if not (lower or digit or code == 95 or code == 46):
			return false
	return true


func belongs_to(owner: ProfileOwner) -> bool:
	return owner != null and owner.profile_id == profile_id and owner.matches(owner_kind, owner_account)


# ----------------------------------------------------------------- counters --

func get_counter(key: StringName) -> int:
	return int(counters.get(String(key), 0))


func add_counter(key: StringName, amount: int) -> bool:
	var text := String(key)
	if amount <= 0 or not is_valid_key(text):
		return false
	if not counters.has(text) and counters.size() >= MAX_COUNTERS:
		return false
	var current := int(counters.get(text, 0))
	var next := mini(MAX_VALUE, current + mini(amount, MAX_VALUE))
	if next == current:
		return false
	counters[text] = next
	return true


func get_best(key: StringName) -> int:
	return int(bests.get(String(key), 0))


func raise_best(key: StringName, value: int) -> bool:
	var text := String(key)
	if value <= 0 or not is_valid_key(text):
		return false
	if not bests.has(text) and bests.size() >= MAX_BESTS:
		return false
	var clamped := mini(value, MAX_VALUE)
	if clamped <= int(bests.get(text, 0)):
		return false
	bests[text] = clamped
	return true


# --------------------------------------------------------------------- sets --

func get_set(key: StringName) -> PackedStringArray:
	var entries: Variant = sets.get(String(key), PackedStringArray())
	return (entries as PackedStringArray).duplicate() if entries is PackedStringArray else PackedStringArray()


func set_size(key: StringName) -> int:
	var entries: Variant = sets.get(String(key), null)
	return (entries as PackedStringArray).size() if entries is PackedStringArray else 0


func set_has(key: StringName, entry: StringName) -> bool:
	var entries: Variant = sets.get(String(key), null)
	return entries is PackedStringArray and (entries as PackedStringArray).has(String(entry))


func add_to_set(key: StringName, entry: StringName) -> bool:
	var text := String(key)
	var value := String(entry)
	if not is_valid_key(text) or not is_valid_key(value):
		return false
	if not sets.has(text) and sets.size() >= MAX_SETS:
		return false
	var entries: PackedStringArray = sets.get(text, PackedStringArray())
	if entries.has(value) or entries.size() >= MAX_SET_ENTRIES:
		return false
	entries.append(value)
	entries.sort()
	sets[text] = entries
	return true


# ------------------------------------------------------------------- grants --

func has_achievement(achievement_id: StringName) -> bool:
	return achievements.has(String(achievement_id))


func grant_achievement(achievement_id: StringName) -> bool:
	return _grant(achievements, String(achievement_id))


func has_unlock(unlock_id: StringName) -> bool:
	return unlocks.has(String(unlock_id))


func grant_unlock(unlock_id: StringName) -> bool:
	return _grant(unlocks, String(unlock_id))


func _grant(records: Dictionary, key: String) -> bool:
	# Idempotent: a recorded id is never granted twice and never re-ordered.
	if records.has(key) or not is_valid_key(key) or records.size() >= MAX_RECORDS:
		return false
	grant_sequence = mini(MAX_VALUE, grant_sequence + 1)
	records[key] = grant_sequence
	return true


# --------------------------------------------------------------- utilities --

func duplicate_profile() -> ProfileData:
	var copy := ProfileData.new()
	copy.profile_id = profile_id
	copy.owner_kind = owner_kind
	copy.owner_account = owner_account
	copy.revision = revision
	copy.grant_sequence = grant_sequence
	copy.counters = counters.duplicate(true)
	copy.bests = bests.duplicate(true)
	copy.sets = sets.duplicate(true)
	copy.achievements = achievements.duplicate(true)
	copy.unlocks = unlocks.duplicate(true)
	return copy


func equals(other: ProfileData) -> bool:
	# Value comparison used by round-trip tests (revision included).
	return other != null and other.profile_id == profile_id and other.owner_kind == owner_kind \
		and other.owner_account == owner_account and other.revision == revision \
		and other.grant_sequence == grant_sequence and other.counters == counters \
		and other.bests == bests and _sets_equal(other.sets) and other.achievements == achievements \
		and other.unlocks == unlocks


func _sets_equal(other_sets: Dictionary) -> bool:
	if other_sets.size() != sets.size():
		return false
	for key: Variant in sets:
		if not other_sets.has(key) or PackedStringArray(other_sets[key]) != PackedStringArray(sets[key]):
			return false
	return true


func is_empty_progress() -> bool:
	return counters.is_empty() and bests.is_empty() and sets.is_empty() \
		and achievements.is_empty() and unlocks.is_empty()
