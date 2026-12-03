class_name SpecialistAttackBudget
extends RefCounted

# ---------------------------------------------------------------------------
# SpecialistAttackBudget: the run-owned bound on SIMULTANEOUS committed
# specialist attacks (Carrion Vulture dives, Burrowing Scorpion ambushes).
#
# OWNERSHIP
# One instance per SpawnDirector, i.e. per Arena/run. The director hands it to
# every enemy that has bind_attack_budget() BEFORE the enemy enters the tree.
# It is plain bookkeeping: no node, no timer, no autoload, no global state.
# A specialist spawned without a budget (an isolated editor test) simply
# attacks without this bound.
#
# RULES
#   - try_reserve(holder, kind, kind_limit): at most `capacity` holders in
#     total and at most kind_limit holders of one kind (the enemy id).
#     Reserving again while holding is idempotent.
#   - release(holder) frees the slot; unknown holders are ignored.
# GUARANTEED RELEASE
# Specialists release on leaving their committed phases, on a real death
# (_on_death) and in _exit_tree (distance cleanup, cap replacement, area
# travel clean-up, scene teardown). As a safety net every query first prunes
# holders that were freed, left the tree or died, so a slot can never leak
# into a later fight. Results freeze the tree; Restart/Title free the run.
# ---------------------------------------------------------------------------

const DEFAULT_CAPACITY := 2
const HARD_MAX_CAPACITY := 6

var capacity: int = DEFAULT_CAPACITY:
	set(value):
		capacity = clampi(value, 1, HARD_MAX_CAPACITY)
# instance id -> {"node": WeakRef, "kind": StringName}
var _holders: Dictionary = {}

# Diagnostics (tests and the debug inspector; never read by gameplay).
var granted: int = 0
var refused: int = 0
var released: int = 0
var pruned: int = 0


func try_reserve(holder: Node, kind: StringName, kind_limit: int) -> bool:
	if holder == null or not is_instance_valid(holder) or not holder.is_inside_tree():
		refused += 1
		return false
	prune()
	var id := holder.get_instance_id()
	if _holders.has(id):
		return true
	if _holders.size() >= capacity or count_kind(kind) >= maxi(1, kind_limit):
		refused += 1
		return false
	_holders[id] = {"node": weakref(holder), "kind": kind}
	granted += 1
	return true


func release(holder: Object) -> bool:
	if holder == null:
		return false
	var id := holder.get_instance_id()
	if not _holders.has(id):
		return false
	_holders.erase(id)
	released += 1
	return true


func holds(holder: Object) -> bool:
	return holder != null and _holders.has(holder.get_instance_id())


func active_count() -> int:
	prune()
	return _holders.size()


func count_kind(kind: StringName) -> int:
	var count := 0
	for entry: Dictionary in _holders.values():
		if StringName(entry.get("kind", &"")) == kind:
			count += 1
	return count


func prune() -> int:
	# Drop holders that no longer exist, left the tree or died.
	var stale: Array = []
	for id: Variant in _holders.keys():
		var entry: Dictionary = _holders[id]
		var node := (entry["node"] as WeakRef).get_ref() as Node
		if node == null or not is_instance_valid(node) or not node.is_inside_tree() \
				or node.get("is_dead") == true:
			stale.append(id)
	for id: Variant in stale:
		_holders.erase(id)
	pruned += stale.size()
	return stale.size()


func snapshot() -> Dictionary:
	var kinds := {}
	for entry: Dictionary in _holders.values():
		var kind := String(entry.get("kind", ""))
		kinds[kind] = int(kinds.get(kind, 0)) + 1
	return {"capacity": capacity, "active": _holders.size(), "kinds": kinds, "granted": granted,
		"refused": refused, "released": released, "pruned": pruned}
