extends "res://scripts/oasis_reward_menu.gd"

# Reuse the paused-card input safety: held fire/accept must be released,
# arming delay, one submission, keyboard focus and the existing UI sounds.
# This view never grants XP or marks discoveries; Arena/model validate again.
func present_discovery(model: InsightDiscoveryModel, state: RunState,
		area: StringName, point: Vector3) -> void:
	heading.text = String(model.pending.get("title", "ECHO")).to_upper()
	info_label.text = String(model.pending.get("text", "")) + "\nThe run is paused."
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size.x = 500
	present(model.options(state, area, point), model.token)
