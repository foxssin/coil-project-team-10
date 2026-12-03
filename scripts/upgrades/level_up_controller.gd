class_name LevelUpController
extends RunModal

# ---------------------------------------------------------------------------
# LevelUpController: owner of the UPGRADE modal (RunFlow.State.UPGRADE).
#
# Endless character LEVELS: kills award XP at once (RunState) and every level
# gained grants one choice from up to OFFER_SIZE random upgrade cards.
#
# FROZEN OFFERS. current_offer holds the stable upgrade IDs shown for the
# level-up being resolved. It is generated ONCE when that level-up is
# presented and cleared only after a valid choice was accepted. Menu redraws,
# resizing, focus movement, language switches and rejected (invalid/stale)
# submissions reuse it as-is, so nothing can reroll the cards. The next
# queued level-up draws a fresh offer from the UPDATED ranks, without
# unpausing in between (present_next()).
#
# SIGNALS
#   upgrade_applied(id)  an accepted rank was applied to the player (feature
#                        owners react, e.g. the Insight rank follows Dune Sight)
#   resolved             one accepted choice (or an empty pool) finished; the
#                        Arena decides what follows (mutation, next level,
#                        PLAYING) through its single resume policy
#   changed              presentation data changed (HUD refresh)
# ---------------------------------------------------------------------------

signal upgrade_applied(id: StringName)
signal resolved
signal changed

const OFFER_SIZE := 3

var player: Node3D
var run_state: RunState
var menu: Control
var rng := RandomNumberGenerator.new()
var current_offer: Array[StringName] = []

# Diagnostics for validation: offers drawn, rejected submissions, accepted.
var offers_generated: int = 0
var rejected_choices: int = 0
var upgrades_claimed: int = 0


func setup(run_flow: RunFlow, actor: Node3D, state: RunState, upgrade_menu: Control, seed_value: int) -> void:
	flow = run_flow
	modal_state = RunFlow.State.UPGRADE
	player = actor
	run_state = state
	menu = upgrade_menu
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()
	menu.upgrade_chosen.connect(choose)


func open_modal() -> void:
	# The level-up cue: once per opening, not per queued level and not on
	# redraws. GameAudio processes Always, so it plays under the paused tree.
	GameAudio.play_sfx(&"upgrade_unlock")
	present_next()


func hide_modal() -> void:
	menu.hide()


func present_next() -> void:
	# Draw an offer only if none is stored for this level-up yet; every later
	# call shows the SAME stored IDs. The loop only repeats in the defensive
	# "empty offer" case, bounded by the number of pending level-ups.
	while current_offer.is_empty() and run_state.pending_level_ups > 0:
		current_offer = player.upgrades.generate_offers(rng, OFFER_SIZE)
		offers_generated += 1
		if current_offer.is_empty():
			# Unreachable with the shipped data (uncapped Mastery always has an
			# effect), but a broken pool must never soft-lock a paused run.
			push_warning("No eligible upgrade for this level-up; skipping it.")
			run_state.consume_level_up()
	if current_offer.is_empty():
		resolved.emit()
		return
	menu.present(player, current_offer, run_state.get_choice_level(), run_state.pending_level_ups - 1)


func choose(upgrade_id: StringName) -> void:
	# Only meaningful while UPGRADE; a late emission is ignored. The ID must
	# belong to the stored offer and Player/UpgradeState re-check pool, cap,
	# prerequisites and effect.
	if not is_modal_active():
		return
	if not current_offer.has(upgrade_id) or not player.apply_upgrade(upgrade_id):
		# Invalid/capped input cannot consume a level-up, reroll the cards or
		# lock the menu: re-present exactly the same stored offer.
		rejected_choices += 1
		menu.present(player, current_offer, run_state.get_choice_level(), run_state.pending_level_ups - 1)
		return
	current_offer.clear()
	upgrade_applied.emit(upgrade_id)
	run_state.consume_level_up()
	upgrades_claimed += 1
	# Confirm only accepted choices; a rejected/capped click stays silent.
	GameAudio.play_sfx(&"upgrade_choose")
	changed.emit()
	resolved.emit()


func snapshot() -> Dictionary:
	return {"offer": current_offer.duplicate(), "generated": offers_generated,
		"rejected": rejected_choices, "claimed": upgrades_claimed}
