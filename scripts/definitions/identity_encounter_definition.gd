class_name IdentityEncounterDefinition
extends Resource

# ---------------------------------------------------------------------------
# IdentityEncounterDefinition: data of ONE optional identity encounter (one
# place, one choice, two identity presentations), for example the Forgotten
# Shelter (data/encounters/forgotten_shelter.tres). Read by IdentityEncounter
# (scripts/challenges/identity_encounter.gd) through sanitized(); never
# written at runtime.
#
# IDENTITY
# The run's ACTUAL identity decides the presentation: MutationState.is_human()
# is true until a mutation is really chosen (a pending, undecided choice is
# still Human). Human sees human_* texts, a mutated survivor mutated_* texts.
# Both paths grant a comparable bounded temporary blessing; the shipped data
# uses the SAME numbers for both (equal power budget, distinct presentation).
# hint_rank > 0 adds the *_hint line when the Insight rank is at least that
# high (flavour only; the encounter never requires Insight).
#
# APPEARANCE (one seeded roll per run, see IdentityEncounter)
# appear_chance decides whether the place exists this run; the time is drawn
# from [appear_min_seconds, appear_max_seconds] of ACTIVE play. It is placed
# place_min_distance..place_max_distance from the player and at least
# keep_clear_radius from portals, boss markers, the oasis and Insight sites.
#
# TEXT
# Every player-facing field is an English SOURCE message in en/de/pl.po.
# ---------------------------------------------------------------------------

# Stable content id (debug, snapshots); never shown.
@export var id: StringName = &"identity_encounter"
@export var display_name: String = ""
# Progression milestone committed after a valid reward commit; must be listed
# in ProgressMetrics.MILESTONES with a subject ("human" / "mutated").
@export var milestone_id: StringName = &""

@export_group("Appearance")
@export_range(0.0, 1.0, 0.01) var appear_chance: float = 0.6
@export var appear_min_seconds: float = 70.0
@export var appear_max_seconds: float = 200.0
@export var place_min_distance: float = 11.0
@export var place_max_distance: float = 15.0
@export var keep_clear_radius: float = 7.0
@export var interact_radius: float = 3.0
@export_range(0, 3) var hint_rank: int = 1

@export_group("Human")
@export var human_text: String = ""
@export var human_hint: String = ""
@export var human_accept: String = ""
@export var human_blessing: BlessingDefinition

@export_group("Mutated")
@export var mutated_text: String = ""
@export var mutated_hint: String = ""
@export var mutated_accept: String = ""
@export var mutated_blessing: BlessingDefinition

@export_group("Shared texts")
@export var leave_title: String = ""
@export var leave_text: String = ""
@export var reveal_notice: String = ""

const HARD_MIN_APPEAR_SECONDS := 0.0
const HARD_MAX_APPEAR_SECONDS := 3600.0
const HARD_MAX_PLACE_DISTANCE := 30.0


func sanitized() -> IdentityEncounterDefinition:
	# A clamped COPY; the shared resource stays read-only. Blessings are
	# shared read-only definitions (BlessingState sanitizes them itself).
	var copy := IdentityEncounterDefinition.new()
	copy.id = id if id != &"" else &"identity_encounter"
	copy.display_name = display_name
	copy.milestone_id = milestone_id
	copy.appear_chance = clampf(appear_chance, 0.0, 1.0) if is_finite(appear_chance) else 0.0
	copy.appear_min_seconds = _finite_clamp(appear_min_seconds, HARD_MIN_APPEAR_SECONDS, HARD_MAX_APPEAR_SECONDS, 70.0)
	copy.appear_max_seconds = _finite_clamp(appear_max_seconds, copy.appear_min_seconds, HARD_MAX_APPEAR_SECONDS,
		copy.appear_min_seconds)
	copy.place_min_distance = _finite_clamp(place_min_distance, 4.0, HARD_MAX_PLACE_DISTANCE, 11.0)
	copy.place_max_distance = _finite_clamp(place_max_distance, copy.place_min_distance, HARD_MAX_PLACE_DISTANCE,
		copy.place_min_distance)
	copy.keep_clear_radius = _finite_clamp(keep_clear_radius, 0.0, 20.0, 7.0)
	copy.interact_radius = _finite_clamp(interact_radius, 1.0, 5.0, 3.0)
	copy.hint_rank = clampi(hint_rank, 0, 3)
	copy.human_text = human_text
	copy.human_hint = human_hint
	copy.human_accept = human_accept
	copy.human_blessing = human_blessing
	copy.mutated_text = mutated_text
	copy.mutated_hint = mutated_hint
	copy.mutated_accept = mutated_accept
	copy.mutated_blessing = mutated_blessing
	copy.leave_title = leave_title
	copy.leave_text = leave_text
	copy.reveal_notice = reveal_notice
	return copy


func is_valid() -> bool:
	# Both identities need a reward with a real effect; otherwise the
	# encounter refuses to offer anything (it never pays half a reward).
	return human_blessing != null and mutated_blessing != null \
		and human_blessing.bonus > 0.0 and mutated_blessing.bonus > 0.0


func blessing_for(identity: StringName) -> BlessingDefinition:
	return human_blessing if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_blessing


func text_for(identity: StringName) -> String:
	return human_text if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_text


func hint_for(identity: StringName) -> String:
	return human_hint if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_hint


func accept_for(identity: StringName) -> String:
	return human_accept if identity == ProgressMetrics.IDENTITY_HUMAN else mutated_accept


func player_texts() -> PackedStringArray:
	# Every player-facing source message (catalog coverage checks).
	var texts := PackedStringArray()
	for value in [display_name, human_text, human_hint, human_accept, mutated_text, mutated_hint,
			mutated_accept, leave_title, leave_text, reveal_notice]:
		if not String(value).is_empty():
			texts.append(String(value))
	return texts


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
