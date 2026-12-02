class_name InsightVisibility
extends Node3D

# Reusable VISUAL-ONLY branch. Put meshes/labels under this node and bind
# it to the arena's run models. No polling, singleton or enemy special case.
# IMPORTANT: Node3D.visible never disables physics! Do not put an active
# enemy, hazard, trigger or reward here and assume hiding it makes it safe.
# Future encounters must revalidate can_access() at their gameplay boundary.
@export_range(0, 3) var required_rank: int = 1
@export_enum("any", "human", "mutated") var required_identity: String = "any"
# Optional stable ID: hide this visual after its discovery is recorded.
@export var hide_after_discovery: StringName = &""
var _insight: InsightState
var _mutations: MutationState


func _ready() -> void:
	refresh()


func _enter_tree() -> void:
	# A visual may leave/re-enter the tree during area editing or reparenting.
	# Reconnect idempotently; _ready() alone is not called on every re-entry.
	_connect_models()
	refresh()


func bind(insight: InsightState, mutations: MutationState = null) -> void:
	# Safe to rebind after restoring/replacing models. Disconnect old signals
	# so a previous run can neither update this node nor keep it alive.
	_disconnect_models()
	_insight = insight
	_mutations = mutations
	_connect_models()
	refresh()


func _connect_models() -> void:
	if _insight != null and not _insight.changed.is_connected(refresh):
		_insight.changed.connect(refresh)
	if _mutations != null and not _mutations.identity_changed.is_connected(refresh):
		_mutations.identity_changed.connect(refresh)


func refresh() -> void:
	# Unbound content stays hidden. Unknown identity values fail closed via
	# the model query. Local visibility still respects a hidden parent branch.
	visible = false
	if _insight == null:
		return
	var human := _mutations == null or _mutations.is_human()
	visible = _insight.can_access(required_rank, human, StringName(required_identity))
	if hide_after_discovery != &"" and _insight.has_discovered(hide_after_discovery):
		visible = false


func _disconnect_models() -> void:
	if _insight != null and _insight.changed.is_connected(refresh):
		_insight.changed.disconnect(refresh)
	if _mutations != null and _mutations.identity_changed.is_connected(refresh):
		_mutations.identity_changed.disconnect(refresh)


func _exit_tree() -> void:
	_disconnect_models()
