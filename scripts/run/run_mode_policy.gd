class_name RunModePolicy
extends RefCounted

# ---------------------------------------------------------------------------
# RunModePolicy: the ONE place that says what a run MODE switches on or off.
#
# The Arena builds one policy from RunSession.selected_mode in _ready() and
# hands plain flags to the owners (no controller compares mode ids or strings
# itself). Restart reloads the arena, so every restart rebuilds the policy
# from the persisted menu choice.
#
#   ENDLESS          everything as before: scheduled bosses, optional events
#                    (Cistern travel/trial, Oasis, Insight sites, the optional
#                    Saint summon, authored encounters such as the Forgotten
#                    Shelter) and every upgrade, at the real director clock.
#                    No authored Timed timeline, no secured finale.
#   SURVIVAL         "Timed Survival" (Survive 5 Min): its OWN authored
#                    timeline (TimedEventSchedule, scripts/timed/) and a real
#                    finale boss. Patch 2 superseded the former
#                    "normal-enemies-only, win at the timer" policy.
#     optional       OFF, exactly as before. No Endless producer starts: the
#     events         quicksand portal is never discovered (no Cistern
#                    travel/trial/reward), the OasisField never places a site,
#                    Insight sites are never built and cannot be interacted
#                    with, the optional Saint summon is refused and authored
#                    Endless encounters (Forgotten Shelter ...) are never bound.
#     timeline       ON (timed_events): 90 s Runner ring, 150 s optional Cursed
#                    Obelisk + guardian elites, 225 s Carrion Vulture wave,
#                    owned by TimedEventController (scripts/timed/).
#     finale         ON (scheduled_boss_events): the BossSchedule holds its
#                    single Survival event with finale_lead_seconds = 0, so the
#                    Dune Abomination's warning starts at survival_duration
#                    (300 s). The Endless slot table is NOT used (the schedule
#                    is in Survival mode: one event, retry if lost).
#     victory        the genuine finale kill, never the timer alone
#                    (BossSchedule.survival_requirement_met: time reached AND
#                    the finale slain). secured_finale: that kill enters the
#                    RunFlow SECURED phase (finale reward chest, explicit
#                    finish) instead of an immediate result.
#     upgrades       every upgrade whose stats contain an EXCLUDED STAT
#                    (insight_rank = Dune Sight) is never eligible: not in
#                    offers, not accepted at the apply() boundary, never part
#                    of the "is the build exhausted?" question.
#     pacing         the SpawnDirector's pacing clock runs at PACING x active
#                    time (2.0): the spawn STAGE, the points INCOME and the
#                    cost-weighted MIXTURE use pacing time, so 60 s of Survival
#                    spawns like 120 s of Endless. At t = 0 both clocks are 0,
#                    so the initial spawn rate is unchanged (accelerated
#                    progression, not a permanent 2x burst). Health, elite
#                    chance, XP, rescue health, the HUD difficulty number, the
#                    run/achievement clock and the survival timer keep the REAL
#                    active time. Caps, per-tick limits, the reserve bank and
#                    pause behaviour are untouched.
# ---------------------------------------------------------------------------

# Mirrors RunSession.Mode (ENDLESS 0, SURVIVAL 1). The autoload is not named
# here so this model also compiles in CLI test scripts before autoloads exist;
# tests/regression/timed_survival.gd asserts both values stay equal.
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
# Director pacing multiplier of Timed Survival (see pacing above).
const SURVIVAL_PACING_SCALE := 2.0
# Stat keys whose upgrades a mode may exclude. insight_rank is the only
# perception stat (Dune Sight).
const INSIGHT_STAT := "insight_rank"

var mode: int = 0
# Scheduled boss events (the Endless slots / the Survival finale).
var scheduled_boss_events := true
# Optional events: area travel (Cistern), Oasis, Insight sites, the optional
# summon and authored RunEncounters.
var optional_events := true
# Upgrades whose stats include an excluded stat are never eligible.
var excluded_upgrade_stats := PackedStringArray()
# SpawnDirector pacing clock multiplier (1.0 = real active time).
var director_pacing_scale := 1.0
# The authored Timed Survival timeline (TimedEventController).
var timed_events := false
# Seconds before survival_duration at which the Survival finale warning
# starts; < 0 keeps BossEventRules.survival_lead_seconds.
var finale_lead_seconds := -1.0
# The finale kill enters RunFlow SECURED (reward chest + explicit finish)
# instead of an immediate result.
var secured_finale := false


static func for_mode(selected_mode: int) -> RunModePolicy:
	var policy := RunModePolicy.new()
	policy.mode = selected_mode
	if selected_mode == MODE_SURVIVAL:
		policy.scheduled_boss_events = true
		policy.optional_events = false
		policy.excluded_upgrade_stats = PackedStringArray([INSIGHT_STAT])
		policy.director_pacing_scale = SURVIVAL_PACING_SCALE
		policy.timed_events = true
		policy.finale_lead_seconds = 0.0
		policy.secured_finale = true
	return policy


func is_survival() -> bool:
	return mode == MODE_SURVIVAL


func snapshot() -> Dictionary:
	return {"mode": mode, "scheduled_boss_events": scheduled_boss_events,
		"optional_events": optional_events, "excluded_upgrade_stats": excluded_upgrade_stats,
		"director_pacing_scale": director_pacing_scale, "timed_events": timed_events,
		"finale_lead_seconds": finale_lead_seconds, "secured_finale": secured_finale}
