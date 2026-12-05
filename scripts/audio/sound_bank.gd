extends RefCounted

# ---------------------------------------------------------------------------
# SoundBank: every sound in the game, described as data and rendered by
# RetroSynth. All material is original and generated in code: no samples,
# no external packs, no copyrighted melodies.
#
# OWNERSHIP
# GameAudio (scripts/audio/audio_manager.gd) renders each SFX entry once at
# startup, caches the AudioStreamWAV and uses the playback fields below to
# decide whether a request may play. Gameplay scripts only ever pass an ID
# such as &"gun_shot"; WeaponDefinition/EnemyDefinition resources store
# these IDs, so new content can reuse sounds without code changes.
#
# PLAYBACK FIELDS (per SFX entry)
#   volume_db     mix level of this sound before the SFX bus volume
#   pitch_jitter  random +/- pitch_scale variation so repeats feel less robotic
#   group         sounds sharing a group share the limits below
#                 (all enemy deaths are one group, for example)
#   max_voices    simultaneous voices allowed for the group
#   min_interval  seconds that must pass between two starts in the group
#   steal         true: when the group is full, restart its oldest voice
#                 (weapon shots stay responsive); false: drop the request
#                 (crowd noises simply skip)
#   priority      0 enemy, 1 weapon, 2 UI and player-state cues (infection,
#                 cures), 3 stinger. When all 16 voices are busy, a request
#                 may only steal a voice of <= priority
#   gameplay      true for sounds that belong to a run; GameAudio stops them
#                 when a new arena or the title screen opens
#   layers        RetroSynth layer dictionaries (see retro_synth.gd)
#
# ADDING A SOUND
# Copy an entry, give it a new &"id", tweak its layers, and reference the ID
# from a definition resource or a play_sfx() call. It is cached automatically.
# ---------------------------------------------------------------------------

const Synth := preload("res://scripts/audio/retro_synth.gd")

# Peak level of every rendered one-shot. Volume differences come from
# volume_db, so the synthesis layers can be designed at a comfortable level.
const SFX_PEAK := 0.8
const MUSIC_PEAK := 0.6

const SFX := {
	# Insight cues use the existing bounded voice pool. Reveal is world audio;
	# open/claim remain audible while paused and have their own throttle groups
	# so a following upgrade jingle is not swallowed by the claim sound.
	&"insight_reveal": {
		"volume_db": -18.0, "group": &"insight_world", "max_voices": 1,
		"min_interval": 0.4, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 420.0, "f1": 620.0, "len": 0.25, "vol": 0.3, "attack": 0.04, "release": 0.12},
			{"wave": "pulse", "duty": 0.25, "note": 83, "at": 0.12, "len": 0.12, "vol": 0.12, "release": 0.08},
		],
	},
	&"insight_open": {
		"volume_db": -13.0, "group": &"insight_ui", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 64, "len": 0.22, "vol": 0.3, "release": 0.1},
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.08, "len": 0.18, "vol": 0.25, "release": 0.1},
		],
	},
	&"insight_claim": {
		"volume_db": -12.0, "group": &"insight_reward", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 72, "len": 0.15, "vol": 0.35},
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.1, "len": 0.15, "vol": 0.25},
			{"wave": "triangle", "note": 84, "at": 0.2, "len": 0.3, "vol": 0.35, "release": 0.18},
		],
	},
	# ---------------- UI (priority 2, processed while paused) ----------------
	&"ui_move": {
		"volume_db": -16.0, "group": &"ui_move", "max_voices": 1, "min_interval": 0.045,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 1180.0, "f1": 1240.0, "len": 0.035, "vol": 0.5, "release": 0.015},
		],
	},
	&"ui_select": {
		"volume_db": -11.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.0, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 83, "at": 0.045, "len": 0.08, "vol": 0.5, "release": 0.04},
		],
	},
	&"ui_confirm": {
		"volume_db": -10.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 72, "at": 0.0, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.05, "len": 0.05, "vol": 0.5},
			{"wave": "pulse", "duty": 0.25, "note": 84, "at": 0.1, "len": 0.12, "vol": 0.5, "decay": 8.0, "release": 0.05},
		],
	},
	&"ui_back": {
		"volume_db": -11.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 79, "at": 0.0, "len": 0.06, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 72, "at": 0.06, "len": 0.1, "vol": 0.45, "release": 0.05},
		],
	},
	&"ui_start": {
		"volume_db": -8.0, "group": &"ui", "max_voices": 2, "min_interval": 0.03,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 66, "at": 0.06, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.12, "len": 0.07, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.18, "len": 0.3, "vol": 0.5, "vib_rate": 6.0, "vib_depth": 0.01, "release": 0.12},
			{"wave": "triangle", "note": 50, "at": 0.0, "len": 0.45, "vol": 0.5, "release": 0.1},
		],
	},
	&"upgrade_unlock": {
		# Plays when the upgrade modal opens while the tree is paused.
		"volume_db": -8.0, "group": &"upgrade", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 74, "at": 0.0, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 78, "at": 0.07, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.14, "len": 0.1, "vol": 0.45},
			{"wave": "pulse", "duty": 0.125, "note": 86, "at": 0.21, "len": 0.3, "vol": 0.5, "vib_rate": 7.0, "vib_depth": 0.01, "release": 0.15},
			{"wave": "pulse", "duty": 0.5, "note": 86, "at": 0.245, "len": 0.25, "vol": 0.12, "release": 0.15},
			{"wave": "triangle", "f0": 300.0, "f1": 900.0, "at": 0.0, "len": 0.3, "vol": 0.25},
		],
	},
	&"upgrade_choose": {
		"volume_db": -8.0, "group": &"upgrade", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 420.0, "f1": 1700.0, "at": 0.0, "len": 0.16, "vol": 0.45, "release": 0.03},
			{"wave": "pulse", "duty": 0.5, "note": 86, "at": 0.14, "len": 0.22, "vol": 0.4, "decay": 6.0, "release": 0.1},
			{"wave": "triangle", "note": 74, "at": 0.14, "len": 0.22, "vol": 0.4, "release": 0.1},
		],
	},

	# ---------------- Weapons (priority 1, one per attack trigger) ----------
	&"gun_shot": {
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"gun", "max_voices": 3,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 1100.0, "f1": 180.0, "len": 0.09, "vol": 0.6, "decay": 22.0, "attack": 0.001},
			{"wave": "noise", "f0": 12000.0, "len": 0.05, "vol": 0.5, "decay": 60.0, "attack": 0.001},
		],
	},
	&"saber_swing": {
		# Filtered noise whose cutoff rises: an airy "whoosh", not a gunshot.
		"volume_db": -9.0, "pitch_jitter": 0.08, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 4200.0, "len": 0.17, "vol": 0.9, "attack": 0.04, "release": 0.09},
			{"wave": "triangle", "f0": 260.0, "f1": 140.0, "len": 0.12, "vol": 0.2, "attack": 0.01},
		],
	},
	&"scythe_swing": {
		# (Desert Reaper's scythe): a slower, lower sweep than the
		# old saber whoosh, plus a short metallic ring from the long blade.
		# Same melee voice group and limits, so Whirlwind still replaces it.
		"volume_db": -9.0, "pitch_jitter": 0.06, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 350.0, "lp1": 3000.0, "len": 0.24, "vol": 0.9, "attack": 0.06, "release": 0.12},
			{"wave": "triangle", "f0": 190.0, "f1": 95.0, "len": 0.2, "vol": 0.22, "attack": 0.02},
			{"wave": "pulse", "duty": 0.125, "note": 91, "at": 0.08, "len": 0.16, "vol": 0.12, "decay": 14.0, "release": 0.06},
		],
	},
	&"shotgun_blast": {
		# ONE blast per trigger: player.gd plays it outside the pellet loop.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.26, "vol": 0.8, "decay": 13.0, "attack": 0.001, "release": 0.05},
			{"wave": "pulse", "duty": 0.5, "f0": 160.0, "f1": 45.0, "len": 0.17, "vol": 0.7, "decay": 15.0, "attack": 0.001},
			{"wave": "noise", "f0": 3000.0, "len": 0.08, "vol": 0.3, "decay": 40.0, "attack": 0.001, "seed": 0x1234},
		],
	},
	&"shotgun_pump": {
		# Two mechanical clicks ("chk-chak") about 110 ms apart. Player
		# schedules it at 45% of the current cooldown after each blast.
		"volume_db": -10.0, "pitch_jitter": 0.03, "group": &"pump", "max_voices": 1,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 15000.0, "at": 0.0, "len": 0.025, "vol": 0.7, "decay": 110.0, "attack": 0.001, "release": 0.005},
			{"wave": "pulse", "duty": 0.5, "f0": 1300.0, "f1": 800.0, "at": 0.0, "len": 0.018, "vol": 0.3, "attack": 0.001, "release": 0.005},
			{"wave": "noise", "f0": 7000.0, "at": 0.11, "len": 0.045, "vol": 0.85, "decay": 60.0, "attack": 0.001, "release": 0.01, "seed": 0x2D11},
			{"wave": "pulse", "duty": 0.5, "f0": 520.0, "f1": 300.0, "at": 0.11, "len": 0.035, "vol": 0.45, "attack": 0.001, "release": 0.01},
			{"wave": "triangle", "f0": 180.0, "f1": 120.0, "at": 0.11, "len": 0.05, "vol": 0.3, "attack": 0.001},
		],
	},

	# ---------------- Enemies (priority 0, heavily throttled) --------------
	&"enemy_hit": {
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 6000.0, "len": 0.05, "vol": 0.6, "decay": 55.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 520.0, "f1": 260.0, "len": 0.05, "vol": 0.45, "attack": 0.001, "release": 0.01},
		],
	},
	&"walker_groan": {
		"volume_db": -18.0, "pitch_jitter": 0.1, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 150.0, "f1": 118.0, "len": 0.45, "vol": 0.5, "vib_rate": 6.0, "vib_depth": 0.04, "attack": 0.05, "release": 0.15},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 300.0, "len": 0.45, "vol": 0.25, "attack": 0.05, "release": 0.15},
		],
	},
	&"runner_shriek": {
		"volume_db": -19.0, "pitch_jitter": 0.1, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 430.0, "f1": 720.0, "len": 0.22, "vol": 0.45, "vib_rate": 13.0, "vib_depth": 0.03, "attack": 0.02, "release": 0.08},
			{"wave": "noise", "short": true, "f0": 8000.0, "len": 0.1, "vol": 0.08, "attack": 0.02},
		],
	},
	&"tank_roar": {
		"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 92.0, "f1": 68.0, "len": 0.6, "vol": 0.55, "vib_rate": 4.0, "vib_depth": 0.05, "attack": 0.08, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 380.0, "lp1": 200.0, "len": 0.6, "vol": 0.4, "attack": 0.08, "release": 0.2},
			{"wave": "triangle", "f0": 70.0, "f1": 55.0, "len": 0.6, "vol": 0.4, "attack": 0.08, "release": 0.2},
		],
	},
	&"walker_death": {
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 5000.0, "len": 0.2, "vol": 0.6, "decay": 15.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 320.0, "f1": 80.0, "len": 0.2, "vol": 0.5, "release": 0.05},
		],
	},
	&"runner_death": {
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "len": 0.14, "vol": 0.5, "decay": 25.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 620.0, "f1": 150.0, "len": 0.14, "vol": 0.45, "release": 0.04},
		],
	},
	&"tank_death": {
		"volume_db": -12.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 3500.0, "len": 0.45, "vol": 0.7, "decay": 7.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.5, "f0": 200.0, "f1": 40.0, "len": 0.4, "vol": 0.6, "release": 0.1},
			{"wave": "triangle", "f0": 110.0, "f1": 40.0, "len": 0.45, "vol": 0.5, "release": 0.1},
		],
	},

	# ---------------- Result stingers (priority 3) ------------------------
	&"victory": {
		"volume_db": -7.0, "group": &"stinger", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 62, "at": 0.0, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 66, "at": 0.15, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.3, "len": 0.14, "vol": 0.45},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.45, "len": 0.8, "vol": 0.5, "vib_rate": 5.5, "vib_depth": 0.008, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 66, "at": 0.45, "len": 0.8, "vol": 0.25, "release": 0.3},
			{"wave": "triangle", "note": 50, "at": 0.0, "len": 0.45, "vol": 0.35},
			{"wave": "triangle", "note": 38, "at": 0.45, "len": 0.8, "vol": 0.5, "release": 0.3},
			{"wave": "noise", "f0": 9000.0, "at": 0.45, "len": 0.2, "vol": 0.25, "decay": 15.0, "attack": 0.001},
		],
	},
	&"defeat": {
		"volume_db": -7.0, "group": &"stinger", "max_voices": 1, "min_interval": 0.0,
		"steal": true, "priority": 3, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "note": 69, "at": 0.0, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 65, "at": 0.24, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 62, "at": 0.48, "len": 0.22, "vol": 0.45},
			{"wave": "pulse", "duty": 0.5, "note": 61, "note_to": 56, "at": 0.72, "len": 0.9, "vol": 0.45, "vib_rate": 5.0, "vib_depth": 0.015, "release": 0.4},
			{"wave": "triangle", "note": 38, "note_to": 33, "at": 0.72, "len": 0.9, "vol": 0.5, "release": 0.4},
			{"wave": "noise", "f0": 22050.0, "lp0": 800.0, "lp1": 150.0, "at": 0.72, "len": 0.7, "vol": 0.2, "attack": 0.05, "release": 0.3},
		],
	},

	# ---------------- Upgrade abilities -----------------------
	# All are "gameplay" sounds (cut on Restart/Title) and throttled per
	# group, so procs that can fire many times per second (crits, ricochets,
	# bleed ticks) collapse into an occasional cue instead of a buzz.
	&"sand_step": {
		# Sand Step dash: a falling filtered-noise "fwoosh" of kicked sand
		# with a soft low thump, clearly unlike the rising saber whoosh.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"dash", "max_voices": 1,
		"min_interval": 0.05, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3500.0, "lp1": 500.0, "len": 0.24, "vol": 0.9, "attack": 0.008, "release": 0.1},
			{"wave": "noise", "short": true, "f0": 6000.0, "len": 0.12, "vol": 0.15, "decay": 20.0, "attack": 0.002},
			{"wave": "triangle", "f0": 240.0, "f1": 90.0, "len": 0.14, "vol": 0.35, "attack": 0.004},
		],
	},
	&"sand_step_ready": {
		# Very quiet two-note blip when the dash cooldown completes.
		"volume_db": -19.0, "group": &"dash_ready", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 81, "at": 0.0, "len": 0.05, "vol": 0.4, "release": 0.02},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.05, "len": 0.08, "vol": 0.4, "decay": 12.0, "release": 0.03},
		],
	},
	&"whirlwind": {
		# Replaces saber_swing on the radial swing (still ONE sound per
		# attack): the cutoff sweeps up and back down like a full turn, with
		# a warbling triangle underneath. Shares the melee voice group.
		"volume_db": -8.0, "pitch_jitter": 0.05, "group": &"melee", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 400.0, "lp1": 5200.0, "at": 0.0, "len": 0.18, "vol": 0.85, "attack": 0.03, "release": 0.04},
			{"wave": "noise", "f0": 22050.0, "lp0": 5200.0, "lp1": 600.0, "at": 0.16, "len": 0.2, "vol": 0.75, "attack": 0.02, "release": 0.1, "seed": 0x4B1D},
			{"wave": "triangle", "f0": 180.0, "f1": 420.0, "len": 0.36, "vol": 0.22, "vib_rate": 18.0, "vib_depth": 0.08, "attack": 0.02, "release": 0.08},
		],
	},
	&"crit_hit": {
		# Bright metallic "tink" above the pistol's 1.1 kHz chirp. One per
		# critical projectile at most, and the group allows one start per 60 ms.
		"volume_db": -14.0, "pitch_jitter": 0.04, "group": &"crit", "max_voices": 1,
		"min_interval": 0.06, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 93, "at": 0.0, "len": 0.12, "vol": 0.5, "decay": 18.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "note": 100, "at": 0.015, "len": 0.08, "vol": 0.3, "decay": 25.0, "attack": 0.001},
			{"wave": "noise", "f0": 15000.0, "len": 0.03, "vol": 0.35, "decay": 90.0, "attack": 0.001},
		],
	},
	&"ricochet": {
		# Classic falling "pt-wiing" with a fast wobble. Drops (no stealing)
		# when two are already ringing.
		"volume_db": -16.0, "pitch_jitter": 0.08, "group": &"ricochet", "max_voices": 2,
		"min_interval": 0.05, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 2600.0, "f1": 1100.0, "len": 0.16, "vol": 0.4, "vib_rate": 32.0, "vib_depth": 0.03, "attack": 0.001, "release": 0.05},
			{"wave": "noise", "short": true, "f0": 12000.0, "len": 0.025, "vol": 0.3, "decay": 100.0, "attack": 0.001},
		],
	},
	&"bleed_tick": {
		# Dull wet tick for bleed damage. Enemy priority, one voice, at most
		# about five per second for the WHOLE crowd.
		"volume_db": -21.0, "pitch_jitter": 0.12, "group": &"bleed", "max_voices": 1,
		"min_interval": 0.18, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 300.0, "len": 0.09, "vol": 0.7, "attack": 0.004, "release": 0.04},
			{"wave": "pulse", "duty": 0.5, "f0": 240.0, "f1": 140.0, "len": 0.07, "vol": 0.3, "attack": 0.002, "release": 0.02},
		],
	},
	&"double_blast": {
		# The follow-up volley: a shorter, lighter cousin of shotgun_blast in
		# the same voice group, so the two never pile up beyond two voices.
		"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"shotgun", "max_voices": 2,
		"min_interval": 0.0, "steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 7000.0, "len": 0.2, "vol": 0.75, "decay": 16.0, "attack": 0.001, "release": 0.04, "seed": 0x6A5D},
			{"wave": "pulse", "duty": 0.5, "f0": 130.0, "f1": 50.0, "len": 0.13, "vol": 0.6, "decay": 18.0, "attack": 0.001},
		],
	},

	# ---------------- Infection and cures --------------------------------
	# All are gameplay sounds: Restart/Title cut them with the other run
	# sounds, and none can play over a later run. The arena plays at most one
	# of these per accepted hit, per collected cure or per warning beat;
	# hit immunity (2 s) and the warning cadence bound how often that is.
	&"infection_hit": {
		# An accepted zombie hit: a wet bite (low-passed noise snap), a sour
		# falling minor-second pulse pair and a low body thud. The arena plays
		# it at pitch 1.0 for a new infection and lower for a worsening hit.
		# Priority 2 so a crowd of enemy sounds can never steal it.
		"volume_db": -7.0, "pitch_jitter": 0.03, "group": &"player_hit", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 700.0, "len": 0.16, "vol": 0.85, "attack": 0.002, "release": 0.06},
			{"wave": "pulse", "duty": 0.25, "note": 70, "note_to": 58, "at": 0.02, "len": 0.32, "vol": 0.4, "vib_rate": 11.0, "vib_depth": 0.03, "release": 0.12},
			{"wave": "pulse", "duty": 0.5, "note": 71, "note_to": 59, "at": 0.02, "len": 0.32, "vol": 0.25, "release": 0.12},
			{"wave": "triangle", "f0": 150.0, "f1": 55.0, "len": 0.2, "vol": 0.6, "attack": 0.002, "release": 0.05},
		],
	},
	&"cure_pickup": {
		# A cure stored in the inventory: a short, clean two-note chime (a
		# rising fifth) with a soft triangle under it. Deliberately smaller
		# than cure_heal, which marks the moment an infection is removed.
		"volume_db": -10.0, "group": &"cure", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 79, "at": 0.0, "len": 0.07, "vol": 0.45, "release": 0.02},
			{"wave": "pulse", "duty": 0.25, "note": 86, "at": 0.065, "len": 0.16, "vol": 0.45, "decay": 7.0, "release": 0.06},
			{"wave": "triangle", "note": 67, "at": 0.0, "len": 0.22, "vol": 0.35, "release": 0.06},
		],
	},
	&"shard_pickup": {
		# A Mutation Shard collected: a tiny, glassy two-step tick, quieter and
		# shorter than cure_pickup. Crowds are coalesced twice: the shard
		# controller requests at most one per collecting frame, and this group
		# keeps one voice with a minimum interval and drops extra requests.
		"volume_db": -19.0, "pitch_jitter": 0.04, "group": &"shard_pickup", "max_voices": 1,
		"min_interval": 0.06, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 91, "at": 0.0, "len": 0.03, "vol": 0.4, "release": 0.015},
			{"wave": "triangle", "note": 98, "at": 0.025, "len": 0.06, "vol": 0.35, "decay": 9.0, "release": 0.03},
		],
	},
	&"cure_heal": {
		# The infection is gone (a cure picked up while infected, or a carried
		# cure used up by a hit): a bright major arpeggio climbing an octave,
		# a sustained top note with gentle vibrato and a faint airy shimmer.
		"volume_db": -8.0, "group": &"cure", "max_voices": 1, "min_interval": 0.05,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "note": 72, "at": 0.0, "len": 0.08, "vol": 0.4},
			{"wave": "pulse", "duty": 0.125, "note": 76, "at": 0.06, "len": 0.08, "vol": 0.4},
			{"wave": "pulse", "duty": 0.125, "note": 79, "at": 0.12, "len": 0.08, "vol": 0.4},
			{"wave": "pulse", "duty": 0.25, "note": 84, "at": 0.18, "len": 0.36, "vol": 0.45, "vib_rate": 6.5, "vib_depth": 0.008, "release": 0.18},
			{"wave": "triangle", "note": 60, "at": 0.0, "len": 0.5, "vol": 0.35, "release": 0.15},
			{"wave": "noise", "f0": 22050.0, "lp0": 2500.0, "lp1": 9000.0, "at": 0.15, "len": 0.3, "vol": 0.08, "attack": 0.05, "release": 0.15},
		],
	},
	&"infection_warning": {
		# Urgent "time is running out" beat: a heartbeat double thump plus a
		# thin high tick. The arena repeats it once per second below 10 s and
		# twice per second below 5 s of ACTIVE play (so it stops under pause
		# menus and upgrade modals); min_interval is a second safety net.
		"volume_db": -11.0, "group": &"infection_warning", "max_voices": 1, "min_interval": 0.3,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 95.0, "f1": 48.0, "at": 0.0, "len": 0.1, "vol": 0.8, "attack": 0.002, "release": 0.03},
			{"wave": "triangle", "f0": 85.0, "f1": 45.0, "at": 0.13, "len": 0.11, "vol": 0.65, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.0, "len": 0.035, "vol": 0.18, "release": 0.015},
		],
	},

	# ---------------- Infected Jackal and Bloated Zombie ------------------
	# Original synth sounds, all gameplay sounds (cut on Pause/Restart/Title)
	# and throttled per group. Spawn voices, hits and deaths join the SHARED
	# enemy_voice / enemy_hit / enemy_death groups, so a crowd of the new
	# enemies is limited exactly like Walkers. Attack and hazard cues have
	# their own small groups: one cue per EVENT (a telegraph, a sprint, a
	# puddle activation), never a per-frame loop.
	&"jackal_bark": {
		# Spawn voice: a short double bark, two quick falling pulse yaps with
		# breathy noise, higher and choppier than any zombie groan.
		"volume_db": -16.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 640.0, "f1": 360.0, "at": 0.0, "len": 0.09, "vol": 0.5, "attack": 0.004, "release": 0.03},
			{"wave": "noise", "f0": 22050.0, "lp0": 2600.0, "lp1": 900.0, "at": 0.0, "len": 0.08, "vol": 0.35, "attack": 0.003, "release": 0.03},
			{"wave": "pulse", "duty": 0.25, "f0": 720.0, "f1": 400.0, "at": 0.15, "len": 0.1, "vol": 0.5, "attack": 0.004, "release": 0.04},
			{"wave": "noise", "f0": 22050.0, "lp0": 2800.0, "lp1": 800.0, "at": 0.15, "len": 0.09, "vol": 0.35, "attack": 0.003, "release": 0.04, "seed": 0x3A71},
		],
	},
	&"jackal_growl": {
		# TELEGRAPH cue (one per telegraph): a rattling low growl that rises in
		# pitch plus a thin whine in its second half, so the ear hears the
		# sprint coming. About 0.6 s, matching the 0.7 s reaction window.
		# Weapon priority: a crowd of enemy noises can never drop a warning.
		"volume_db": -11.0, "pitch_jitter": 0.04, "group": &"jackal_tell", "max_voices": 2,
		"min_interval": 0.12, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 105.0, "f1": 150.0, "len": 0.62, "vol": 0.5, "vib_rate": 24.0, "vib_depth": 0.09, "attack": 0.03, "release": 0.08},
			{"wave": "noise", "f0": 22050.0, "lp0": 450.0, "lp1": 900.0, "len": 0.62, "vol": 0.35, "attack": 0.04, "release": 0.08, "seed": 0x1F3D},
			{"wave": "pulse", "duty": 0.125, "f0": 380.0, "f1": 760.0, "at": 0.3, "len": 0.32, "vol": 0.18, "attack": 0.05, "release": 0.05},
		],
	},
	&"jackal_lunge": {
		# CHARGE start (one per sprint): a snapping snarl and a rising
		# filtered-noise rush, distinct from the falling Sand Step whoosh.
		"volume_db": -12.0, "pitch_jitter": 0.06, "group": &"jackal_lunge", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 900.0, "f1": 280.0, "len": 0.07, "vol": 0.5, "attack": 0.002, "release": 0.02},
			{"wave": "noise", "f0": 22050.0, "lp0": 700.0, "lp1": 4500.0, "at": 0.02, "len": 0.22, "vol": 0.7, "attack": 0.02, "release": 0.1},
			{"wave": "triangle", "f0": 180.0, "f1": 90.0, "len": 0.12, "vol": 0.3, "attack": 0.002},
		],
	},
	&"jackal_yelp": {
		# Non-lethal hit (Jackals have 2 health): a quick up-down yelp. Shares
		# the enemy_hit group limits with the generic hit sound.
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 850.0, "f1": 1450.0, "len": 0.06, "vol": 0.45, "attack": 0.002, "release": 0.01},
			{"wave": "pulse", "duty": 0.25, "f0": 1450.0, "f1": 900.0, "at": 0.06, "len": 0.06, "vol": 0.4, "release": 0.03},
			{"wave": "noise", "f0": 6000.0, "len": 0.04, "vol": 0.35, "decay": 60.0, "attack": 0.001},
		],
	},
	&"jackal_death": {
		# A falling, wavering whimper over a short noise hit and a soft thud.
		"volume_db": -14.0, "pitch_jitter": 0.08, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 1100.0, "f1": 260.0, "len": 0.3, "vol": 0.45, "vib_rate": 14.0, "vib_depth": 0.04, "attack": 0.003, "release": 0.08},
			{"wave": "noise", "f0": 5000.0, "len": 0.16, "vol": 0.5, "decay": 18.0, "attack": 0.001},
			{"wave": "triangle", "f0": 160.0, "f1": 60.0, "at": 0.05, "len": 0.18, "vol": 0.4, "attack": 0.002},
		],
	},
	&"bloated_groan": {
		# Spawn voice: a slow, very low groan with a gurgling triangle (fast,
		# deep vibrato) and murky noise; lower and wetter than the Tank roar.
		"volume_db": -15.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 88.0, "f1": 66.0, "len": 0.7, "vol": 0.5, "vib_rate": 5.0, "vib_depth": 0.06, "attack": 0.1, "release": 0.2},
			{"wave": "triangle", "f0": 140.0, "f1": 110.0, "len": 0.7, "vol": 0.35, "vib_rate": 17.0, "vib_depth": 0.18, "attack": 0.1, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 320.0, "lp1": 180.0, "len": 0.7, "vol": 0.4, "attack": 0.1, "release": 0.2, "seed": 0x2B6E},
		],
	},
	&"bloated_hit": {
		# Non-lethal hit: a wet squelch (closing low-pass sweep) and a soft
		# thump, clearly duller than the generic enemy_hit click.
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1900.0, "lp1": 280.0, "len": 0.13, "vol": 0.8, "attack": 0.002, "release": 0.05},
			{"wave": "triangle", "f0": 210.0, "f1": 85.0, "len": 0.11, "vol": 0.45, "attack": 0.002, "release": 0.03},
		],
	},
	&"bloated_death": {
		# The burst: a sharp noise pop, a long wet splash (low-pass closing
		# from 2.4 kHz), a deep thump, then two small drips. It is also the
		# audible start of the puddle's 0.6 s warning.
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.12, "vol": 0.7, "decay": 22.0, "attack": 0.001},
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 200.0, "at": 0.02, "len": 0.45, "vol": 0.75, "attack": 0.005, "release": 0.15, "seed": 0x5C21},
			{"wave": "triangle", "f0": 130.0, "f1": 38.0, "len": 0.35, "vol": 0.6, "attack": 0.002, "release": 0.08},
			{"wave": "pulse", "duty": 0.125, "f0": 900.0, "f1": 520.0, "at": 0.3, "len": 0.04, "vol": 0.18, "release": 0.015},
			{"wave": "pulse", "duty": 0.125, "f0": 760.0, "f1": 430.0, "at": 0.43, "len": 0.04, "vol": 0.14, "release": 0.015},
		],
	},
	# ---------------- Carrion Vulture and Burrowing Scorpion ----------------
	# Original synth sounds (Combat and Identity). Spawn voices, hits and
	# deaths join the SHARED enemy_voice / enemy_hit / enemy_death groups, so
	# a crowd of specialists is limited exactly like Walkers. Telegraphs share
	# one small specialist_tell group (weapon priority, so a crowd can never
	# drop a warning) and attacks one specialist_attack group: one cue per
	# EVENT (a warning, a dive, a landing, a burrow), never a per-frame loop.
	&"vulture_screech": {
		# Spawn voice: a hoarse, falling squawk with breathy noise.
		"volume_db": -17.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1500.0, "f1": 700.0, "len": 0.32, "vol": 0.4, "vib_rate": 26.0, "vib_depth": 0.05, "attack": 0.01, "release": 0.08},
			{"wave": "noise", "f0": 22050.0, "lp0": 4200.0, "lp1": 1500.0, "len": 0.3, "vol": 0.35, "attack": 0.01, "release": 0.08, "seed": 0x6B12},
		],
	},
	&"vulture_warning": {
		# DIVE WARNING (one per warning): a rising, rattling shriek that ends
		# near the dive, about the length of the 1.1 s reaction window.
		"volume_db": -11.0, "pitch_jitter": 0.03, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 620.0, "f1": 1350.0, "len": 0.9, "vol": 0.35, "vib_rate": 18.0, "vib_depth": 0.05, "attack": 0.05, "release": 0.12},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 3200.0, "len": 0.9, "vol": 0.22, "attack": 0.2, "release": 0.12, "seed": 0x2D47},
			{"wave": "triangle", "f0": 200.0, "f1": 260.0, "len": 0.9, "vol": 0.2, "attack": 0.1, "release": 0.1},
		],
	},
	&"vulture_dive": {
		# Dive start: a falling wind rush, distinct from the rising Jackal lunge.
		"volume_db": -12.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 5200.0, "lp1": 700.0, "len": 0.45, "vol": 0.7, "attack": 0.02, "release": 0.12, "seed": 0x41C3},
			{"wave": "triangle", "f0": 520.0, "f1": 180.0, "len": 0.35, "vol": 0.25, "attack": 0.01, "release": 0.08},
		],
	},
	&"vulture_impact": {
		# Landing: a heavy sandy thud and a short wing flap burst.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 150.0, "f1": 45.0, "len": 0.25, "vol": 0.7, "attack": 0.002, "release": 0.06},
			{"wave": "noise", "f0": 22050.0, "lp0": 2400.0, "lp1": 300.0, "len": 0.3, "vol": 0.6, "attack": 0.002, "release": 0.12, "seed": 0x1E5A},
			{"wave": "noise", "f0": 9000.0, "at": 0.08, "len": 0.06, "vol": 0.25, "decay": 30.0, "attack": 0.001},
		],
	},
	&"vulture_hit": {
		# Non-lethal hit: a clipped squawk with a feather puff.
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 1100.0, "f1": 1600.0, "len": 0.07, "vol": 0.4, "attack": 0.002, "release": 0.02},
			{"wave": "noise", "f0": 7000.0, "len": 0.06, "vol": 0.3, "decay": 50.0, "attack": 0.001},
		],
	},
	&"vulture_death": {
		# A long falling croak over a dull thump and a last flutter.
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.125, "f0": 900.0, "f1": 240.0, "len": 0.4, "vol": 0.4, "vib_rate": 12.0, "vib_depth": 0.05, "attack": 0.005, "release": 0.1},
			{"wave": "triangle", "f0": 140.0, "f1": 55.0, "at": 0.05, "len": 0.2, "vol": 0.45, "attack": 0.002},
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 800.0, "at": 0.2, "len": 0.18, "vol": 0.25, "attack": 0.01, "release": 0.06, "seed": 0x7A21},
		],
	},
	&"scorpion_click": {
		# Spawn voice: three dry chitin clicks.
		"volume_db": -17.0, "pitch_jitter": 0.08, "group": &"enemy_voice", "max_voices": 2,
		"min_interval": 0.6, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.03, "vol": 0.5, "decay": 90.0, "attack": 0.001},
			{"wave": "noise", "f0": 8000.0, "at": 0.08, "len": 0.03, "vol": 0.45, "decay": 90.0, "attack": 0.001},
			{"wave": "noise", "f0": 10000.0, "at": 0.15, "len": 0.03, "vol": 0.5, "decay": 90.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.125, "f0": 2400.0, "f1": 1800.0, "at": 0.15, "len": 0.03, "vol": 0.15, "release": 0.01},
		],
	},
	&"scorpion_burrow": {
		# Digging in: a scraping, falling sand slide.
		"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3600.0, "lp1": 400.0, "len": 0.5, "vol": 0.7, "vib_rate": 22.0, "vib_depth": 0.1, "attack": 0.02, "release": 0.15, "seed": 0x5D19},
			{"wave": "triangle", "f0": 180.0, "f1": 70.0, "len": 0.45, "vol": 0.3, "attack": 0.02, "release": 0.1},
		],
	},
	&"scorpion_warning": {
		# EMERGE WARNING (one per ambush): a low tremor that rises and ends in
		# a dry rattle, matching the 1.0 s waiting time under the marked circle.
		"volume_db": -11.0, "pitch_jitter": 0.03, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 55.0, "f1": 90.0, "len": 0.85, "vol": 0.45, "vib_rate": 14.0, "vib_depth": 0.12, "attack": 0.1, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 1400.0, "len": 0.85, "vol": 0.35, "attack": 0.15, "release": 0.1, "seed": 0x3B77},
			{"wave": "noise", "f0": 9000.0, "at": 0.7, "len": 0.04, "vol": 0.3, "decay": 70.0, "attack": 0.001},
		],
	},
	&"scorpion_emerge": {
		# Breaking the surface: a sand burst with a rising scrape.
		"volume_db": -12.0, "pitch_jitter": 0.04, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.1, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 3800.0, "len": 0.35, "vol": 0.7, "attack": 0.01, "release": 0.12, "seed": 0x6E03},
			{"wave": "triangle", "f0": 90.0, "f1": 210.0, "len": 0.3, "vol": 0.3, "attack": 0.01, "release": 0.08},
		],
	},
	&"scorpion_rattle": {
		# Tail cocked: a quick chitin rattle (one per windup).
		"volume_db": -13.0, "pitch_jitter": 0.05, "group": &"specialist_tell", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 11000.0, "len": 0.4, "vol": 0.4, "vib_rate": 34.0, "vib_depth": 0.6, "attack": 0.01, "release": 0.08},
			{"wave": "pulse", "duty": 0.125, "f0": 1800.0, "f1": 2300.0, "len": 0.4, "vol": 0.12, "vib_rate": 34.0, "vib_depth": 0.08, "attack": 0.01, "release": 0.08},
		],
	},
	&"scorpion_sting": {
		# The strike: a sharp snap and a short venomous hiss.
		"volume_db": -10.0, "pitch_jitter": 0.05, "group": &"specialist_attack", "max_voices": 2,
		"min_interval": 0.08, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 1600.0, "f1": 500.0, "len": 0.06, "vol": 0.5, "attack": 0.001, "release": 0.02},
			{"wave": "noise", "f0": 22050.0, "lp0": 6000.0, "lp1": 1800.0, "at": 0.03, "len": 0.25, "vol": 0.45, "attack": 0.005, "release": 0.1, "seed": 0x2F68},
			{"wave": "triangle", "f0": 210.0, "f1": 80.0, "len": 0.12, "vol": 0.35, "attack": 0.002},
		],
	},
	&"scorpion_hit": {
		# Non-lethal hit: a hard carapace tick.
		"volume_db": -15.0, "pitch_jitter": 0.1, "group": &"enemy_hit", "max_voices": 2,
		"min_interval": 0.04, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 12000.0, "len": 0.04, "vol": 0.5, "decay": 70.0, "attack": 0.001},
			{"wave": "pulse", "duty": 0.25, "f0": 900.0, "f1": 700.0, "len": 0.05, "vol": 0.3, "attack": 0.001, "release": 0.02},
		],
	},
	&"scorpion_death": {
		# A crunching shell crack and a fading leg scrabble.
		"volume_db": -13.0, "pitch_jitter": 0.06, "group": &"enemy_death", "max_voices": 3,
		"min_interval": 0.03, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 10000.0, "len": 0.14, "vol": 0.6, "decay": 20.0, "attack": 0.001},
			{"wave": "triangle", "f0": 170.0, "f1": 50.0, "len": 0.22, "vol": 0.45, "attack": 0.002, "release": 0.05},
			{"wave": "noise", "f0": 9000.0, "at": 0.15, "len": 0.25, "vol": 0.2, "vib_rate": 28.0, "vib_depth": 0.5, "attack": 0.01, "release": 0.08},
		],
	},
	# The Forgotten Shelter: a soft reveal in the world, a quiet paused open
	# cue and a warm reward chord. Own small groups, like the Insight cues.
	&"shelter_reveal": {
		"volume_db": -17.0, "group": &"encounter_world", "max_voices": 1,
		"min_interval": 0.5, "steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 62, "len": 0.35, "vol": 0.3, "attack": 0.04, "release": 0.15},
			{"wave": "triangle", "note": 69, "at": 0.18, "len": 0.4, "vol": 0.25, "attack": 0.04, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 1600.0, "len": 0.6, "vol": 0.08, "attack": 0.2, "release": 0.25, "seed": 0x48D1},
		],
	},
	&"shelter_open": {
		"volume_db": -13.0, "group": &"encounter_ui", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 57, "len": 0.25, "vol": 0.3, "release": 0.12},
			{"wave": "pulse", "duty": 0.25, "note": 64, "at": 0.1, "len": 0.25, "vol": 0.18, "release": 0.12},
		],
	},
	&"shelter_claim": {
		"volume_db": -11.0, "group": &"encounter_reward", "max_voices": 1,
		"min_interval": 0.1, "steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 62, "len": 0.2, "vol": 0.3},
			{"wave": "triangle", "note": 66, "at": 0.1, "len": 0.2, "vol": 0.28},
			{"wave": "triangle", "note": 69, "at": 0.2, "len": 0.45, "vol": 0.32, "release": 0.25},
			{"wave": "pulse", "duty": 0.25, "note": 74, "at": 0.3, "len": 0.35, "vol": 0.12, "release": 0.2},
		],
	},
	&"puddle_hiss": {
		# Puddle turns ACTIVE (one per puddle): an acid hiss opening up from a
		# low to a high cutoff with three small rising bubble pops.
		"volume_db": -14.0, "pitch_jitter": 0.06, "group": &"hazard", "max_voices": 2,
		"min_interval": 0.15, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1200.0, "lp1": 6000.0, "len": 0.4, "vol": 0.6, "attack": 0.05, "release": 0.15},
			{"wave": "pulse", "duty": 0.25, "f0": 300.0, "f1": 620.0, "at": 0.05, "len": 0.05, "vol": 0.25, "release": 0.015},
			{"wave": "pulse", "duty": 0.25, "f0": 360.0, "f1": 760.0, "at": 0.17, "len": 0.05, "vol": 0.22, "release": 0.015},
			{"wave": "pulse", "duty": 0.25, "f0": 280.0, "f1": 580.0, "at": 0.29, "len": 0.05, "vol": 0.2, "release": 0.015},
		],
	},
	&"puddle_bubble": {
		# Quiet ambient "bloop-bloop". HazardField plays at most one per
		# ambient_interval (1.6 s) for ALL puddles together, only while one is
		# active near the player; one voice, 0.8 s throttle as a safety net.
		"volume_db": -21.0, "pitch_jitter": 0.12, "group": &"hazard_ambient", "max_voices": 1,
		"min_interval": 0.8, "steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 210.0, "f1": 470.0, "at": 0.0, "len": 0.07, "vol": 0.6, "attack": 0.004, "release": 0.02},
			{"wave": "triangle", "f0": 260.0, "f1": 560.0, "at": 0.16, "len": 0.06, "vol": 0.5, "attack": 0.004, "release": 0.02},
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 300.0, "len": 0.25, "vol": 0.15, "attack": 0.03, "release": 0.08, "seed": 0x6E19},
		],
	},

	# ---------------- Boss and oasis --------------------------------------
	# Original synth sounds; all gameplay sounds (cut on Pause/Restart/Title).
	# One cue per EVENT (a warning, a windup, an attack, an emergence, a
	# drink), never per frame. Boss telegraph/attack cues use weapon priority
	# (1) so a crowd of enemy noises can never drop a warning; the arrival
	# warning, the death payoff and the oasis chimes use priority 2 like the
	# other player-state cues. Hits on the boss have their own one-voice group
	# with a 90 ms throttle, so a pistol stream or a shotgun blast of eleven
	# pellets produces one dull thud, not a buzz.
	&"boss_warning": {
		# Arrival warning (one per warning): a slow detuned low horn swelling
		# over a sand rumble, with a sour minor-second whine (B/C) on top.
		"volume_db": -8.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 58.0, "f1": 62.0, "len": 1.7, "vol": 0.5, "vib_rate": 3.5, "vib_depth": 0.03, "attack": 0.35, "release": 0.5},
			{"wave": "pulse", "duty": 0.25, "f0": 87.0, "f1": 92.0, "len": 1.7, "vol": 0.25, "vib_rate": 3.1, "vib_depth": 0.025, "attack": 0.4, "release": 0.5},
			{"wave": "triangle", "f0": 41.0, "f1": 46.0, "len": 1.8, "vol": 0.55, "attack": 0.3, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 250.0, "lp1": 700.0, "len": 1.8, "vol": 0.35, "attack": 0.4, "release": 0.6, "seed": 0x7A11},
			{"wave": "pulse", "duty": 0.125, "note": 71, "at": 0.6, "len": 1.0, "vol": 0.1, "vib_rate": 7.0, "vib_depth": 0.01, "attack": 0.2, "release": 0.3},
			{"wave": "pulse", "duty": 0.125, "note": 72, "at": 0.6, "len": 1.0, "vol": 0.08, "attack": 0.2, "release": 0.3},
		],
	},
	&"boss_emerge": {
		# The boss rises: a sand eruption opening up and settling, a low roar
		# glide with a heavy growl vibrato and a deep thump.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 3500.0, "len": 0.6, "vol": 0.7, "attack": 0.02, "release": 0.3},
			{"wave": "noise", "f0": 22050.0, "lp0": 3500.0, "lp1": 250.0, "at": 0.5, "len": 0.8, "vol": 0.5, "attack": 0.05, "release": 0.4, "seed": 0x1C5A},
			{"wave": "pulse", "duty": 0.5, "f0": 70.0, "f1": 110.0, "at": 0.15, "len": 1.0, "vol": 0.45, "vib_rate": 18.0, "vib_depth": 0.08, "attack": 0.1, "release": 0.35},
			{"wave": "triangle", "f0": 120.0, "f1": 38.0, "len": 0.5, "vol": 0.6, "attack": 0.003, "release": 0.1},
		],
	},
	&"boss_burrow": {
		# The boss sinks away to relocate: a falling sand slide.
		"volume_db": -11.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2500.0, "lp1": 200.0, "len": 0.8, "vol": 0.8, "attack": 0.05, "release": 0.3},
			{"wave": "triangle", "f0": 110.0, "f1": 45.0, "len": 0.7, "vol": 0.4, "attack": 0.02, "release": 0.2},
		],
	},
	&"boss_roar": {
		# CHARGE telegraph (one per windup): a guttural roar rising over 0.9 s
		# (the reaction window is 1.0 s) with a thin whine in its second half,
		# so the ear hears the sprint coming. Lower and longer than the
		# Jackal's growl.
		"volume_db": -8.0, "pitch_jitter": 0.03, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 65.0, "f1": 120.0, "len": 0.9, "vol": 0.55, "vib_rate": 22.0, "vib_depth": 0.1, "attack": 0.05, "release": 0.12},
			{"wave": "noise", "f0": 22050.0, "lp0": 350.0, "lp1": 1400.0, "len": 0.9, "vol": 0.45, "attack": 0.05, "release": 0.12, "seed": 0x2F17},
			{"wave": "pulse", "duty": 0.125, "f0": 300.0, "f1": 900.0, "at": 0.45, "len": 0.45, "vol": 0.16, "attack": 0.05, "release": 0.06},
		],
	},
	&"boss_slam_windup": {
		# SLAM telegraph (one per windup): a straining groan rising for 1 s
		# under a metallic rattle that thickens towards the impact.
		"volume_db": -9.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "f0": 90.0, "f1": 160.0, "len": 1.0, "vol": 0.45, "vib_rate": 9.0, "vib_depth": 0.06, "attack": 0.08, "release": 0.1},
			{"wave": "triangle", "f0": 55.0, "f1": 80.0, "len": 1.0, "vol": 0.45, "attack": 0.1, "release": 0.1},
			{"wave": "noise", "short": true, "f0": 9000.0, "f1": 14000.0, "at": 0.3, "len": 0.7, "vol": 0.1, "attack": 0.2, "release": 0.1},
		],
	},
	&"boss_charge": {
		# The sprint starts: a heavy stomp and a rising rush of sand.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 140.0, "f1": 45.0, "len": 0.2, "vol": 0.7, "attack": 0.002, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 5000.0, "at": 0.03, "len": 0.55, "vol": 0.7, "attack": 0.04, "release": 0.25, "seed": 0x5E3B},
			{"wave": "pulse", "duty": 0.5, "f0": 95.0, "f1": 70.0, "len": 0.4, "vol": 0.3, "vib_rate": 25.0, "vib_depth": 0.1, "attack": 0.01, "release": 0.12},
		],
	},
	&"boss_slam": {
		# The slam impact as the centre disc fires: a noise crack, a falling
		# sub drop, a buzzing body and a settling cloud of sand.
		"volume_db": -7.0, "pitch_jitter": 0.03, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 9000.0, "len": 0.5, "vol": 0.8, "decay": 9.0, "attack": 0.001, "release": 0.1},
			{"wave": "triangle", "f0": 120.0, "f1": 30.0, "len": 0.6, "vol": 0.8, "attack": 0.001, "release": 0.15},
			{"wave": "pulse", "duty": 0.5, "f0": 85.0, "f1": 35.0, "len": 0.45, "vol": 0.45, "decay": 4.0, "attack": 0.001, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 1800.0, "lp1": 200.0, "at": 0.08, "len": 0.8, "vol": 0.4, "attack": 0.02, "release": 0.3, "seed": 0x33C1},
		],
	},
	&"boss_pulse": {
		# The ring discs fire (HazardField requests one per disc on activation;
		# this group's single voice and 0.15 s throttle merge the six
		# simultaneous discs into ONE thud).
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 150.0, "f1": 50.0, "len": 0.22, "vol": 0.7, "attack": 0.002, "release": 0.05},
			{"wave": "noise", "f0": 22050.0, "lp0": 1600.0, "lp1": 300.0, "len": 0.3, "vol": 0.5, "attack": 0.004, "release": 0.12, "seed": 0x4D2A},
			{"wave": "pulse", "duty": 0.25, "f0": 420.0, "f1": 160.0, "len": 0.12, "vol": 0.2, "attack": 0.002, "release": 0.03},
		],
	},
	&"boss_hit": {
		# Non-lethal hit on the boss: a dull, meaty thud (see header note).
		"volume_db": -13.0, "pitch_jitter": 0.1, "group": &"boss_hit", "max_voices": 1, "min_interval": 0.09,
		"steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 1300.0, "lp1": 260.0, "len": 0.1, "vol": 0.8, "attack": 0.002, "release": 0.04},
			{"wave": "triangle", "f0": 170.0, "f1": 90.0, "len": 0.09, "vol": 0.5, "attack": 0.002, "release": 0.03},
		],
	},
	&"boss_death": {
		# The collapse: a long falling roar, a crashing sand avalanche and a
		# final sub thump. Priority 2 so nothing can drop the payoff.
		"volume_db": -6.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.5, "f0": 130.0, "f1": 38.0, "len": 1.5, "vol": 0.5, "vib_rate": 14.0, "vib_depth": 0.08, "attack": 0.02, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 4000.0, "lp1": 180.0, "len": 1.8, "vol": 0.6, "attack": 0.01, "release": 0.7, "seed": 0x6B5D},
			{"wave": "triangle", "f0": 90.0, "f1": 28.0, "at": 0.9, "len": 0.9, "vol": 0.7, "attack": 0.005, "release": 0.4},
			{"wave": "noise", "f0": 6000.0, "len": 0.3, "vol": 0.5, "decay": 10.0, "attack": 0.001},
		],
	},
	# ---------------- Optional boss: the Thirsting Saint --------------
	# Same mixing rules as the Dune Abomination above: one cue per event,
	# shared boss groups (boss_alert / boss_body / boss_tell / boss_attack /
	# boss_pulse / boss_hit / boss_death) so the two bosses can never stack
	# voices, glassy "water and mirror" timbres so the optional boss reads
	# differently from the brute. All original, generated in code.
	&"saint_warning": {
		# Arrival warning: a slow falling glass chime (A5 E5 C#5 A4) over a low
		# hollow drone and a faint water rush, ending on a sour high whine.
		"volume_db": -9.0, "group": &"boss_alert", "max_voices": 1, "min_interval": 1.0,
		"steal": false, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 81, "len": 0.5, "vol": 0.35, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 76, "at": 0.35, "len": 0.5, "vol": 0.35, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 73, "at": 0.7, "len": 0.6, "vol": 0.35, "decay": 2.5, "release": 0.25},
			{"wave": "triangle", "note": 69, "at": 1.05, "len": 0.8, "vol": 0.4, "decay": 2.0, "release": 0.35},
			{"wave": "pulse", "duty": 0.5, "f0": 55.0, "f1": 52.0, "len": 1.9, "vol": 0.35, "vib_rate": 2.5, "vib_depth": 0.02, "attack": 0.4, "release": 0.5},
			{"wave": "noise", "f0": 22050.0, "lp0": 500.0, "lp1": 1600.0, "len": 1.8, "vol": 0.18, "attack": 0.6, "release": 0.6, "seed": 0x51A7},
			{"wave": "pulse", "duty": 0.125, "note": 92, "note_to": 91, "at": 1.1, "len": 0.7, "vol": 0.06, "vib_rate": 6.0, "vib_depth": 0.01, "attack": 0.2, "release": 0.25},
		],
	},
	&"saint_emerge": {
		# Rising from the mirror: a bubbling upward water sweep and a soft
		# choir-like pulse swelling into a bell.
		"volume_db": -9.0, "pitch_jitter": 0.03, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 300.0, "lp1": 2600.0, "len": 1.0, "vol": 0.5, "attack": 0.05, "release": 0.3, "seed": 0x2B61},
			{"wave": "pulse", "duty": 0.25, "note": 57, "note_to": 64, "len": 1.1, "vol": 0.3, "vib_rate": 5.0, "vib_depth": 0.015, "attack": 0.2, "release": 0.3},
			{"wave": "triangle", "note": 76, "at": 0.9, "len": 0.6, "vol": 0.4, "decay": 3.5, "release": 0.2},
		],
	},
	&"saint_burrow": {
		# Sinking away: a draining gurgle falling into the sand.
		"volume_db": -11.0, "group": &"boss_body", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 250.0, "len": 0.8, "vol": 0.7, "attack": 0.05, "release": 0.3, "seed": 0x3C29},
			{"wave": "triangle", "note": 64, "note_to": 45, "len": 0.7, "vol": 0.35, "attack": 0.02, "release": 0.2},
		],
	},
	&"saint_reflection": {
		# The EARLY tell (one per reflection stage): a bright mirrored
		# shimmer, an upward and a downward glass glide crossing each other.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 79, "note_to": 88, "len": 0.45, "vol": 0.35, "attack": 0.02, "release": 0.12},
			{"wave": "triangle", "note": 88, "note_to": 79, "len": 0.45, "vol": 0.3, "attack": 0.02, "release": 0.12},
			{"wave": "noise", "short": true, "f0": 12000.0, "len": 0.4, "vol": 0.06, "attack": 0.1, "release": 0.15},
		],
	},
	&"saint_lunge_tell": {
		# LUNGE telegraph: a rising thirsty wail with a tight vibrato over a
		# low string-like pulse, about the length of the 0.9 s reaction window.
		"volume_db": -9.0, "pitch_jitter": 0.02, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "pulse", "duty": 0.25, "note": 64, "note_to": 76, "len": 0.85, "vol": 0.35, "vib_rate": 11.0, "vib_depth": 0.03, "attack": 0.05, "release": 0.1},
			{"wave": "pulse", "duty": 0.5, "note": 40, "len": 0.85, "vol": 0.3, "attack": 0.05, "release": 0.1},
			{"wave": "noise", "f0": 22050.0, "lp0": 600.0, "lp1": 2400.0, "len": 0.85, "vol": 0.2, "attack": 0.3, "release": 0.1, "seed": 0x1D3F},
		],
	},
	&"saint_lunge": {
		# The lunge starts: a sharp splash and a hissing rush of water.
		"volume_db": -9.0, "pitch_jitter": 0.04, "group": &"boss_attack", "max_voices": 2, "min_interval": 0.1,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 4000.0, "lp1": 700.0, "len": 0.5, "vol": 0.7, "attack": 0.005, "release": 0.25, "seed": 0x6A1D},
			{"wave": "triangle", "f0": 180.0, "f1": 60.0, "len": 0.2, "vol": 0.6, "attack": 0.002, "release": 0.05},
		],
	},
	&"saint_pools_tell": {
		# POOLS telegraph: three falling drops (one per pool) over a slow
		# minor-second pulse, so the ear counts the circles.
		"volume_db": -10.0, "group": &"boss_tell", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 84, "note_to": 72, "len": 0.12, "vol": 0.4, "attack": 0.002, "release": 0.04},
			{"wave": "triangle", "note": 83, "note_to": 71, "at": 0.3, "len": 0.12, "vol": 0.4, "attack": 0.002, "release": 0.04},
			{"wave": "triangle", "note": 82, "note_to": 70, "at": 0.6, "len": 0.12, "vol": 0.4, "attack": 0.002, "release": 0.04},
			{"wave": "pulse", "duty": 0.5, "note": 52, "len": 1.1, "vol": 0.18, "attack": 0.1, "release": 0.2},
			{"wave": "pulse", "duty": 0.5, "note": 53, "len": 1.1, "vol": 0.12, "attack": 0.1, "release": 0.2},
		],
	},
	&"saint_pool_burst": {
		# The pools turn harmful (HazardField plays it once per disc; this
		# group's single voice and 0.15 s throttle merge the discs to ONE).
		"volume_db": -11.0, "pitch_jitter": 0.05, "group": &"boss_pulse", "max_voices": 1, "min_interval": 0.15,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 500.0, "len": 0.35, "vol": 0.6, "attack": 0.003, "release": 0.15, "seed": 0x4E11},
			{"wave": "triangle", "f0": 220.0, "f1": 90.0, "len": 0.2, "vol": 0.5, "attack": 0.002, "release": 0.05},
		],
	},
	&"saint_hit": {
		# Non-lethal hit on the Saint: a short cracked-glass tick (throttled
		# like boss_hit, sharing its group so both bosses stay quiet).
		"volume_db": -14.0, "pitch_jitter": 0.1, "group": &"boss_hit", "max_voices": 1, "min_interval": 0.09,
		"steal": false, "priority": 0, "gameplay": true,
		"layers": [
			{"wave": "noise", "short": true, "f0": 9000.0, "len": 0.06, "vol": 0.5, "decay": 40.0, "attack": 0.001},
			{"wave": "triangle", "f0": 600.0, "f1": 380.0, "len": 0.08, "vol": 0.4, "attack": 0.002, "release": 0.03},
		],
	},
	&"saint_death": {
		# The Saint falls: a mirror shattering (bright noise burst + scattered
		# glass pings) and a long descending sigh resolving on a low A.
		"volume_db": -7.0, "group": &"boss_death", "max_voices": 1, "min_interval": 0.5,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "len": 0.4, "vol": 0.6, "decay": 7.0, "attack": 0.001, "release": 0.1, "seed": 0x7F03},
			{"wave": "triangle", "note": 93, "at": 0.05, "len": 0.2, "vol": 0.25, "decay": 12.0},
			{"wave": "triangle", "note": 88, "at": 0.15, "len": 0.2, "vol": 0.25, "decay": 12.0},
			{"wave": "triangle", "note": 91, "at": 0.27, "len": 0.2, "vol": 0.2, "decay": 12.0},
			{"wave": "pulse", "duty": 0.25, "note": 69, "note_to": 57, "at": 0.3, "len": 1.4, "vol": 0.3, "vib_rate": 5.0, "vib_depth": 0.02, "attack": 0.1, "release": 0.5},
			{"wave": "triangle", "note": 45, "at": 1.0, "len": 1.0, "vol": 0.5, "attack": 0.05, "release": 0.5},
		],
	},
	&"oasis_appear": {
		# An oasis appeared: a cool, watery rising E major arpeggio on soft
		# triangles with a faint glassy overtone and a trickle of filtered
		# noise. Rounder and more "organic" than the bright pulse cure chimes.
		"volume_db": -10.0, "group": &"oasis", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 64, "at": 0.0, "len": 0.5, "vol": 0.45, "attack": 0.01, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 68, "at": 0.11, "len": 0.5, "vol": 0.42, "attack": 0.01, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 71, "at": 0.22, "len": 0.5, "vol": 0.4, "attack": 0.01, "decay": 3.0, "release": 0.2},
			{"wave": "triangle", "note": 76, "at": 0.33, "len": 0.7, "vol": 0.4, "attack": 0.01, "decay": 2.5, "release": 0.3, "vib_rate": 5.0, "vib_depth": 0.006},
			{"wave": "pulse", "duty": 0.125, "note": 88, "at": 0.33, "len": 0.5, "vol": 0.06, "decay": 4.0, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 5000.0, "lp1": 2000.0, "len": 1.0, "vol": 0.08, "attack": 0.2, "release": 0.4, "seed": 0x0A51},
		],
	},
	&"oasis_channel": {
		# Drinking starts (once per channel start, throttled): a soft lapping
		# "blub-blub" of two rising triangle blips over water noise.
		"volume_db": -14.0, "pitch_jitter": 0.06, "group": &"oasis_channel", "max_voices": 1, "min_interval": 0.5,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 320.0, "f1": 620.0, "len": 0.09, "vol": 0.5, "attack": 0.004, "release": 0.03},
			{"wave": "triangle", "f0": 380.0, "f1": 700.0, "at": 0.13, "len": 0.08, "vol": 0.4, "attack": 0.004, "release": 0.03},
			{"wave": "noise", "f0": 22050.0, "lp0": 1400.0, "lp1": 700.0, "len": 0.3, "vol": 0.2, "attack": 0.02, "release": 0.12, "seed": 0x2C44},
		],
	},
	&"oasis_heal": {
		# The drink is complete (cleansed, or a cure stored): a water splash
		# opening into a warm triangle E major-seventh arpeggio, a sustained
		# top note with gentle vibrato and a low, breathing root underneath.
		"volume_db": -8.0, "group": &"oasis", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3000.0, "lp1": 600.0, "len": 0.35, "vol": 0.35, "attack": 0.005, "release": 0.15, "seed": 0x5A0E},
			{"wave": "triangle", "note": 64, "at": 0.04, "len": 0.25, "vol": 0.45, "release": 0.1},
			{"wave": "triangle", "note": 68, "at": 0.12, "len": 0.25, "vol": 0.45, "release": 0.1},
			{"wave": "triangle", "note": 71, "at": 0.2, "len": 0.25, "vol": 0.45, "release": 0.1},
			{"wave": "triangle", "note": 75, "at": 0.28, "len": 0.8, "vol": 0.45, "vib_rate": 5.0, "vib_depth": 0.008, "release": 0.35},
			{"wave": "pulse", "duty": 0.125, "note": 87, "at": 0.28, "len": 0.6, "vol": 0.07, "decay": 3.0, "release": 0.25},
			{"wave": "triangle", "note": 52, "at": 0.0, "len": 0.9, "vol": 0.3, "attack": 0.08, "release": 0.35},
		],
	},
	&"oasis_dry": {
		# An untouched oasis dries up: a falling sand hiss and a sagging tone.
		"volume_db": -12.0, "group": &"oasis", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 180.0, "len": 0.9, "vol": 0.6, "attack": 0.05, "release": 0.4, "seed": 0x6D07},
			{"wave": "triangle", "note": 71, "note_to": 59, "len": 0.7, "vol": 0.3, "attack": 0.02, "release": 0.3},
		],
	},

	# ---------------- Oasis rewards ---------------------------------------
	# Two original chimes. oasis_reward_open plays ONCE when the paused gift
	# modal opens (like upgrade_unlock, a UI cue: it is not cut by
	# stop_gameplay_sfx and shares nothing with the upgrade group, so the two
	# jingles never steal each other when Supplies leads straight into a
	# level-up). blessing_gain confirms a chosen Desert Blessing. The Drink
	# gift reuses oasis_heal and Supplies reuses ui_confirm.
	&"oasis_reward_open": {
		# A shimmering "treasure found" figure: a quick rising B major
		# arpeggio on soft triangles under a thin, high 12.5% pulse sparkle.
		"volume_db": -9.0, "group": &"oasis_reward", "max_voices": 1, "min_interval": 0.15,
		"steal": true, "priority": 2,
		"layers": [
			{"wave": "triangle", "note": 71, "at": 0.0, "len": 0.14, "vol": 0.45, "release": 0.05},
			{"wave": "triangle", "note": 75, "at": 0.07, "len": 0.14, "vol": 0.45, "release": 0.05},
			{"wave": "triangle", "note": 78, "at": 0.14, "len": 0.14, "vol": 0.45, "release": 0.05},
			{"wave": "triangle", "note": 83, "at": 0.21, "len": 0.45, "vol": 0.45, "vib_rate": 6.0, "vib_depth": 0.008, "release": 0.25},
			{"wave": "pulse", "duty": 0.125, "note": 95, "at": 0.21, "len": 0.35, "vol": 0.06, "decay": 5.0, "release": 0.2},
			{"wave": "noise", "f0": 22050.0, "lp0": 6000.0, "lp1": 2500.0, "len": 0.5, "vol": 0.05, "attack": 0.05, "release": 0.25, "seed": 0x0A5E},
		],
	},
	&"blessing_gain": {
		# A warm, swelling two-note "power" call: a low fifth rising into a
		# sustained octave with gentle vibrato over a short upward sweep.
		"volume_db": -9.0, "group": &"oasis_reward", "max_voices": 1, "min_interval": 0.1,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "f0": 220.0, "f1": 660.0, "len": 0.18, "vol": 0.3, "release": 0.05},
			{"wave": "pulse", "duty": 0.25, "note": 69, "at": 0.08, "len": 0.14, "vol": 0.4, "release": 0.04},
			{"wave": "pulse", "duty": 0.25, "note": 76, "at": 0.2, "len": 0.5, "vol": 0.42, "vib_rate": 7.0, "vib_depth": 0.01, "release": 0.25},
			{"wave": "triangle", "note": 57, "at": 0.08, "len": 0.6, "vol": 0.35, "attack": 0.03, "release": 0.25},
		],
	},

	# ---------------- Quicksand and areas ---------------------------------
	# Four original cues. quicksand_form plays ONCE when the surface quicksand
	# appears (its 3 s forming warning starts), portal_channel once per channel
	# start (throttled like the oasis drink), quicksand_sink when a travel is
	# committed and area_arrival when the new area fades in. All are gameplay
	# sounds with their own groups, so they never steal the oasis, upgrade or
	# weapon groups.
	&"quicksand_form": {
		# A low churning rumble: a rising filtered-noise swell over a slowly
		# climbing triangle, with a soft pulse "gurgle" on top.
		"volume_db": -8.0, "group": &"quicksand", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 250.0, "lp1": 1400.0, "len": 1.2, "vol": 0.55, "attack": 0.25, "release": 0.4, "seed": 0x5A4D},
			{"wave": "triangle", "f0": 55.0, "f1": 95.0, "len": 1.1, "vol": 0.6, "attack": 0.1, "release": 0.4},
			{"wave": "pulse", "duty": 0.25, "f0": 180.0, "f1": 120.0, "at": 0.35, "len": 0.12, "vol": 0.15, "release": 0.05},
			{"wave": "pulse", "duty": 0.25, "f0": 200.0, "f1": 130.0, "at": 0.62, "len": 0.12, "vol": 0.13, "release": 0.05},
		],
	},
	&"portal_channel": {
		# Sinking starts: a short sand trickle and a falling soft blip.
		"volume_db": -13.0, "pitch_jitter": 0.05, "group": &"portal_channel", "max_voices": 1, "min_interval": 0.4,
		"steal": false, "priority": 1, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 2200.0, "lp1": 800.0, "len": 0.4, "vol": 0.4, "attack": 0.03, "release": 0.15, "seed": 0x3B71},
			{"wave": "triangle", "f0": 330.0, "f1": 190.0, "len": 0.16, "vol": 0.45, "attack": 0.004, "release": 0.05},
		],
	},
	&"quicksand_sink": {
		# The travel commits: a long downward swoosh of sand closing overhead
		# (noise low-pass sweeping down) with a falling pulse and a dull thud.
		"volume_db": -7.0, "group": &"quicksand_sink", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "noise", "f0": 22050.0, "lp0": 3200.0, "lp1": 180.0, "len": 0.9, "vol": 0.6, "attack": 0.02, "release": 0.35, "seed": 0x6E19},
			{"wave": "pulse", "duty": 0.5, "f0": 420.0, "f1": 70.0, "len": 0.7, "vol": 0.22, "attack": 0.01, "release": 0.25},
			{"wave": "triangle", "f0": 110.0, "f1": 40.0, "at": 0.6, "len": 0.3, "vol": 0.6, "attack": 0.003, "release": 0.12},
		],
	},
	&"area_arrival": {
		# Arrival: two cool echoing water-drop chimes (a fifth apart, each
		# repeated quieter like an echo in a vault) over a low breath.
		"volume_db": -9.0, "group": &"area_arrival", "max_voices": 1, "min_interval": 0.3,
		"steal": true, "priority": 2, "gameplay": true,
		"layers": [
			{"wave": "triangle", "note": 81, "note_to": 76, "len": 0.12, "vol": 0.45, "attack": 0.002, "release": 0.06},
			{"wave": "triangle", "note": 81, "note_to": 76, "at": 0.22, "len": 0.12, "vol": 0.18, "attack": 0.002, "release": 0.06},
			{"wave": "triangle", "note": 74, "note_to": 69, "at": 0.3, "len": 0.14, "vol": 0.42, "attack": 0.002, "release": 0.07},
			{"wave": "triangle", "note": 74, "note_to": 69, "at": 0.55, "len": 0.14, "vol": 0.16, "attack": 0.002, "release": 0.07},
			{"wave": "triangle", "note": 50, "len": 0.9, "vol": 0.3, "attack": 0.15, "release": 0.4},
			{"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 400.0, "len": 0.9, "vol": 0.1, "attack": 0.2, "release": 0.4, "seed": 0x1D2E},
		],
	},
}

# ---------------------------------------------------------------------------
# TITLE THEME "Restless Sands" (original composition for this project)
# 8 bars of 4/4 at 120 BPM = exactly 16.0 s, looped seamlessly.
# Key: D Phrygian dominant (D Eb F# G A Bb C), a common "desert" color.
# Chords per bar: D | Eb | D | Cm | Gm | Eb | D | Eb (the final Eb leans back
# into the D of bar 1, so the loop point feels like a resolution).
# Voices: pulse lead (25% duty) + quiet echo, thin 12.5% pulse arpeggio,
# triangle bass, and triangle-kick / noise snare / short-noise hi-hat drums.
# Timing unit: one "step" = a sixteenth note = 0.125 s.
# ---------------------------------------------------------------------------
const TITLE_BPM := 120.0
const TITLE_BARS := 8
# [start step, length in steps, MIDI note]
const TITLE_LEAD := [
	[0, 4, 69], [4, 2, 66], [6, 2, 67], [8, 2, 69], [10, 2, 70], [12, 4, 69],
	[16, 6, 67], [22, 2, 66], [24, 4, 63], [28, 4, 62],
	[32, 2, 74], [34, 2, 72], [36, 2, 70], [38, 2, 69], [40, 2, 67], [42, 2, 69], [44, 4, 66],
	[48, 4, 67], [52, 2, 63], [54, 2, 67], [56, 8, 72],
	[64, 4, 70], [68, 2, 69], [70, 2, 67], [72, 4, 74], [76, 4, 70],
	[80, 2, 72], [82, 2, 70], [84, 4, 67], [88, 4, 75], [92, 4, 74],
	[96, 4, 69], [100, 2, 66], [102, 2, 69], [104, 6, 74], [110, 2, 72],
	[112, 2, 70], [114, 2, 69], [116, 2, 67], [118, 2, 66], [120, 4, 63],
]
# One chord (four MIDI notes) per bar for the arpeggio voice.
const TITLE_CHORDS := [
	[50, 54, 57, 62], [51, 55, 58, 63], [50, 54, 57, 62], [48, 51, 55, 60],
	[55, 58, 62, 67], [51, 55, 58, 63], [50, 54, 57, 62], [51, 55, 58, 63],
]
# Chord-tone index for each eighth note of a bar.
const ARP_PATTERN := [0, 1, 2, 3, 2, 1, 2, 3]
# Bass root per bar (octave 2) and its eighth-note offsets: root, fifth, octave.
const TITLE_BASS := [38, 39, 38, 36, 43, 39, 38, 39]
const BASS_PATTERN := [0, 0, 7, 0, 0, 7, 12, 7]

# ---------------------------------------------------------------------------
# ARENA THEME "Revenant Dunes" (original composition for this project)
# 36 bars of 4/4 at 150 BPM = exactly 57.6 s, looped seamlessly.
# One step (a sixteenth note) lasts 0.1 s = exactly 2205 samples at 22.05 kHz,
# so every note starts on a whole sample and the loop is 1,270,080 samples.
#
# KEY AND COLOR
# E Phrygian (E F G A B C D, the white keys from E): the half step E -> F is
# the "ominous desert" color. Turnarounds borrow the E MAJOR chord (G#) from
# E Phrygian dominant, the same family as the title's D Phrygian dominant.
# The title is slow (120 BPM) and moody; this cue is faster, has a minor
# tonic and a galloping bass, so it drives a fight without copying the title.
#
# FORM (bar numbers inside the loop; chords one per bar)
#   0-3    INTRO     Em F Em F            gallop bass, kick + hats, low riff
#   4-11   THEME     Em F Em Dm C F Em E  main hook (rising Em -> F sequence)
#   12-19  THEME II  same chords          hook + new answer, counter-line,
#                                         sixteenth-note arpeggios
#   20-27  MIRAGE    Am G F E Am G F E    descending "Andalusian" cadence,
#                                         half-time drums, then a snare build
#   28-35  SURGE     Em F G F Em F Dm F   climax: sequenced hook in diatonic
#                                         thirds, sixteenth hats, extra bass
# The loop ends on F (the flat second) and wraps to the intro's Em: an
# F -> Em "Phrygian cadence" resolves across the loop point.
#
# ROOM FOR SOUND EFFECTS
# The pistol is a bright 1.1 kHz downward chirp with a noise crack, the
# shotgun a noise burst over a 160 -> 45 Hz thump, the sabre a rising
# filtered-noise whoosh. The music therefore keeps its lead between B3 and
# D6 at a moderate level, has no sustained bright noise (hats are 30 ms
# ticks), keeps its kick short (80 ms), and is normalized to COMBAT_PEAK,
# a little below the title's MUSIC_PEAK, because combat SFX play on top.
#
# DATA FORMAT
# Melody phrases use [start step, length in steps, MIDI note] like the title;
# steps count from the first bar of their SECTION (16 steps per bar).
# ---------------------------------------------------------------------------
const COMBAT_CUE := &"desert_combat"
const COMBAT_BPM := 150.0
const COMBAT_BARS := 36
const COMBAT_STEP_FRAMES := 2205
const COMBAT_STEP_SECONDS := 0.1
const COMBAT_PEAK := 0.55

# Chord name -> [bass root (octave 2), four arpeggio tones (octaves 3-4)].
const COMBAT_CHORDS := {
	&"Em": [40, [52, 55, 59, 64]],
	&"E": [40, [52, 56, 59, 64]],
	&"F": [41, [53, 57, 60, 65]],
	&"G": [43, [55, 59, 62, 67]],
	&"Am": [45, [57, 60, 64, 69]],
	&"C": [36, [52, 55, 60, 64]],
	&"Dm": [38, [53, 57, 62, 65]],
}

# INTRO riff: low, square (50% duty) and syncopated; the rest on step 2 of
# each bar gives the "da . da-DA" kick. Bar 4 climbs F A C, F E D into the
# THEME's opening E5.
const COMBAT_INTRO_RIFF := [
	[0, 2, 64], [3, 1, 64], [4, 2, 67], [6, 2, 64], [8, 2, 65], [10, 2, 64], [12, 4, 59],
	[16, 2, 65], [19, 1, 65], [20, 2, 69], [22, 2, 65], [24, 2, 67], [26, 2, 65], [28, 4, 60],
	[32, 2, 64], [35, 1, 64], [36, 2, 67], [38, 2, 64], [40, 2, 65], [42, 2, 64], [44, 4, 59],
	[48, 2, 65], [50, 2, 69], [52, 2, 72], [54, 2, 69], [56, 4, 77], [60, 2, 76], [62, 2, 74],
]
# THEME hook (bars 1-4 of THEME and THEME II): E B E-F G, then the same
# figure a step higher over F, a falling answer and a held D over Dm.
const COMBAT_HOOK := [
	[0, 2, 76], [2, 2, 71], [4, 1, 76], [5, 1, 77], [6, 4, 79], [10, 2, 77], [12, 4, 76],
	[16, 2, 77], [18, 2, 72], [20, 1, 77], [21, 1, 79], [22, 4, 81], [26, 2, 79], [28, 4, 77],
	[32, 3, 79], [35, 3, 76], [38, 2, 71], [40, 2, 72], [42, 2, 71], [44, 4, 67],
	[48, 2, 69], [50, 2, 74], [52, 2, 77], [54, 2, 76], [56, 6, 74], [62, 2, 72],
]
# Answer for the first THEME pass (bars 5-8): low and settling, ends on E5
# over the borrowed E major chord.
const COMBAT_ANSWER_LOW := [
	[64, 2, 76], [66, 2, 72], [68, 1, 76], [69, 1, 77], [70, 4, 79], [74, 2, 76], [76, 4, 72],
	[80, 2, 77], [82, 2, 81], [84, 2, 84], [86, 2, 81], [88, 4, 77], [92, 2, 76], [94, 2, 77],
	[96, 4, 79], [100, 2, 77], [102, 2, 76], [104, 6, 71], [110, 2, 72],
	[112, 2, 71], [114, 2, 68], [116, 2, 71], [118, 2, 74], [120, 8, 76],
]
# Answer for THEME II (bars 5-8): climbs to C6, then F over E major (the
# Phrygian-dominant flat ninth) falls to E: tension before the MIRAGE.
const COMBAT_ANSWER_HIGH := [
	[64, 2, 79], [66, 2, 76], [68, 1, 79], [69, 1, 81], [70, 4, 84], [74, 2, 83], [76, 4, 79],
	[80, 3, 81], [83, 3, 77], [86, 2, 72], [88, 2, 77], [90, 2, 79], [92, 4, 81],
	[96, 2, 83], [98, 2, 79], [100, 2, 76], [102, 2, 79], [104, 4, 76], [108, 4, 71],
	[112, 4, 68], [116, 2, 71], [118, 2, 74], [120, 4, 77], [124, 4, 76],
]
# MIRAGE: long notes walking down the cadence, then a faster restatement an
# octave higher. The final F5 leans into the SURGE's opening E5.
const COMBAT_MIRAGE := [
	[0, 6, 76], [6, 2, 74], [8, 4, 72], [12, 4, 69],
	[16, 6, 74], [22, 2, 72], [24, 4, 71], [28, 4, 67],
	[32, 6, 72], [38, 2, 71], [40, 4, 69], [44, 2, 65], [46, 2, 69],
	[48, 6, 68], [54, 2, 69], [56, 8, 71],
	[64, 2, 81], [66, 2, 79], [68, 2, 77], [70, 2, 76], [72, 8, 76],
	[80, 2, 79], [82, 2, 77], [84, 2, 76], [86, 2, 74], [88, 8, 74],
	[96, 2, 77], [98, 2, 76], [100, 2, 74], [102, 2, 72], [104, 4, 72], [108, 2, 69], [110, 2, 72],
	[112, 4, 71], [116, 4, 68], [120, 2, 71], [122, 2, 74], [124, 4, 77],
]
# SURGE: one rising figure sequenced over Em, F and G (E G B, F A C, G B D),
# then a breathless descent. Ends holding F5 (flat second) into the loop.
const COMBAT_SURGE := [
	[0, 3, 76], [3, 3, 79], [6, 2, 83], [8, 2, 81], [10, 2, 79], [12, 4, 76],
	[16, 3, 77], [19, 3, 81], [22, 2, 84], [24, 2, 83], [26, 2, 81], [28, 4, 77],
	[32, 3, 79], [35, 3, 83], [38, 2, 86], [40, 2, 84], [42, 2, 83], [44, 4, 79],
	[48, 2, 81], [50, 2, 77], [52, 2, 72], [54, 2, 77], [56, 4, 81], [60, 2, 79], [62, 2, 77],
	[64, 2, 76], [66, 2, 79], [68, 2, 76], [70, 2, 71], [72, 4, 76], [76, 2, 79], [78, 2, 81],
	[80, 4, 84], [84, 2, 83], [86, 2, 81], [88, 4, 77], [92, 4, 72],
	[96, 2, 74], [98, 2, 77], [100, 2, 81], [102, 2, 77], [104, 4, 74], [108, 4, 69],
	[112, 2, 72], [114, 2, 77], [116, 2, 81], [118, 2, 77], [120, 8, 77],
]

# Bass patterns, one bar each: [step, length in steps, semitones above root].
# GALLOP (eighth + two sixteenths) is the engine of the cue; octave jumps on
# beats 2 and 4 and a fifth before the bar line keep it from droning.
const COMBAT_BASS_GALLOP := [
	[0, 2, 0], [2, 1, 0], [3, 1, 0], [4, 2, 12], [6, 1, 0], [7, 1, 0],
	[8, 2, 0], [10, 1, 0], [11, 1, 0], [12, 2, 12], [14, 1, 7], [15, 1, 0],
]
# OCTAVES: straight eighths bouncing root/octave, used under the MIRAGE so
# the half-time drums still feel fast.
const COMBAT_BASS_OCTAVES := [
	[0, 2, 0], [2, 2, 12], [4, 2, 0], [6, 2, 12], [8, 2, 0], [10, 2, 12], [12, 2, 7], [14, 2, 12],
]
# Chord-tone index for each arpeggio note (eighths use the first 8 entries).
const COMBAT_ARP := [0, 1, 2, 3, 2, 1, 3, 2]
# E Phrygian pitch classes (the white keys), for the SURGE's diatonic thirds.
const COMBAT_SCALE := [0, 2, 4, 5, 7, 9, 11]

# One dictionary per section, in loop order. Keys:
#   chords     chord names, one per bar (the section length in bars)
#   lead       melody phrases concatenated; lead_duty / lead_vol their tone
#   echo       dotted-eighth echo level relative to the lead (0 = none)
#   harmony    true: a quiet 12.5% pulse a diatonic third below the lead
#   counter    true: sustained half-note counter-line from the chord tones
#   arp        0 none, 8 eighths, 16 sixteenths; arp_shift transposes it
#   bass       "gallop" or "octaves"; bass_grit adds a buzzing pulse octave
#   drums      "intro", "drive", "halftime" or "surge" (see _add_combat_drums)
#   crash      true: noise crash on the section's first beat
const COMBAT_SECTIONS := [
	{
		"name": "INTRO", "chords": [&"Em", &"F", &"Em", &"F"],
		"lead": [COMBAT_INTRO_RIFF], "lead_duty": 0.5, "lead_vol": 0.13, "echo": 0.0,
		"harmony": false, "counter": false, "arp": 0, "arp_shift": 0,
		"bass": "gallop", "bass_grit": false, "drums": "intro", "crash": false,
	},
	{
		"name": "THEME", "chords": [&"Em", &"F", &"Em", &"Dm", &"C", &"F", &"Em", &"E"],
		"lead": [COMBAT_HOOK, COMBAT_ANSWER_LOW], "lead_duty": 0.25, "lead_vol": 0.17, "echo": 0.3,
		"harmony": false, "counter": false, "arp": 8, "arp_shift": 0,
		"bass": "gallop", "bass_grit": false, "drums": "drive", "crash": true,
	},
	{
		"name": "THEME II", "chords": [&"Em", &"F", &"Em", &"Dm", &"C", &"F", &"Em", &"E"],
		"lead": [COMBAT_HOOK, COMBAT_ANSWER_HIGH], "lead_duty": 0.25, "lead_vol": 0.17, "echo": 0.3,
		"harmony": false, "counter": true, "arp": 16, "arp_shift": 0,
		"bass": "gallop", "bass_grit": false, "drums": "drive", "crash": true,
	},
	{
		"name": "MIRAGE", "chords": [&"Am", &"G", &"F", &"E", &"Am", &"G", &"F", &"E"],
		"lead": [COMBAT_MIRAGE], "lead_duty": 0.125, "lead_vol": 0.16, "echo": 0.45,
		"harmony": false, "counter": false, "arp": 8, "arp_shift": 12,
		"bass": "octaves", "bass_grit": false, "drums": "halftime", "crash": true,
	},
	{
		"name": "SURGE", "chords": [&"Em", &"F", &"G", &"F", &"Em", &"F", &"Dm", &"F"],
		"lead": [COMBAT_SURGE], "lead_duty": 0.25, "lead_vol": 0.17, "echo": 0.3,
		"harmony": true, "counter": false, "arp": 16, "arp_shift": 0,
		"bass": "gallop", "bass_grit": true, "drums": "surge", "crash": true,
	},
]

# ---------------------------------------------------------------------------
# GAME OVER THEME "Bleached Bones" (original composition for this project)
# 8 bars of 4/4 at 90 BPM = 21.33 s, looped seamlessly behind the defeat
# screen. One step (a sixteenth note) lasts 60 / 90 / 4 = 1/6 s = exactly
# 3675 samples at 22.05 kHz, so every note starts on a whole sample and the
# loop is 470,400 samples (8 bars * 16 steps * 3675).
#
# ROLE AND HANDOVER
# The existing 1.6 s "defeat" stinger (A F D C#->G#, a falling diminished
# line) still plays first. arena.gd asks GameAudio to start this cue 1.35 s
# later with a 1.6 s fade-in, so the loop rises out of the stinger's last
# held note instead of cutting it. Victory never starts this cue.
#
# KEY AND COLOR ("retro desert horror")
# A minor with the Phrygian flat second (Bb) and the E major dominant (G#):
# the same Phrygian family as the title (D Phrygian dominant) and combat
# (E Phrygian) cues, but slower, sparser and darker. Over the Bb chord the
# lead passes through E, a tritone away (the "devil's interval"), and the
# high bells always answer each bar's root with its tritone.
#
# FORM (one chord per bar)
#   Am  Bb  Am  Gm | F  Dm  E  E7
# The bass climbs E -> G# in the last bar, a leading tone back into the
# A of bar 1, so the loop point resolves instead of restarting abruptly.
#
# VOICES (all RetroSynth; no samples, no quoted melodies)
#   lament lead   25% pulse, slow wide vibrato, dotted-eighth echo
#   organ pad     soft 50% pulse chord tones with slow swells
#   bass          triangle half notes
#   heartbeat     triangle "lub-dub" thumps, quickening in the last two bars
#   bells         thin 12.5% pulse pings: root, then its tritone
#   toll          deep triangle + pulse overtone on bars 1 and 5
#   wind          long low-passed noise swells sweeping up and down
# Mono 22.05 kHz like every other cue; normalized to GAME_OVER_PEAK.
# ---------------------------------------------------------------------------
const GAME_OVER_CUE := &"game_over"
const GAME_OVER_BPM := 90.0
const GAME_OVER_BARS := 8
const GAME_OVER_STEP_FRAMES := 3675
const GAME_OVER_STEP_SECONDS := 60.0 / 90.0 / 4.0
const GAME_OVER_PEAK := 0.5

# Chord name -> [bass root (octave 2), pad tones (octave 3-4)].
const GAME_OVER_CHORDS := {
	&"Am": [45, [57, 60, 64]],
	&"Bb": [46, [58, 62, 65]],
	&"Gm": [43, [55, 58, 62]],
	&"F": [41, [57, 60, 65]],
	&"Dm": [38, [57, 62, 65]],
	&"E": [40, [56, 59, 64]],
	&"E7": [40, [56, 62, 64]],
}
const GAME_OVER_PROGRESSION := [&"Am", &"Bb", &"Am", &"Gm", &"F", &"Dm", &"E", &"E7"]

# Lament lead, [start step, length in steps, MIDI note], steps from bar 1.
# Long notes on the downbeats, falling phrases; the last bar climbs
# G# B D F so the flat-ninth F resolves onto the E of bar 1 across the loop.
const GAME_OVER_LEAD := [
	[0, 8, 76], [8, 4, 74], [12, 4, 72],
	[16, 6, 74], [22, 2, 77], [24, 4, 76], [28, 4, 74],
	[32, 8, 72], [40, 4, 71], [44, 4, 69],
	[48, 8, 70], [56, 4, 69], [60, 4, 67],
	[64, 4, 69], [68, 4, 72], [72, 8, 77],
	[80, 4, 76], [84, 4, 74], [88, 4, 72], [92, 4, 69],
	[96, 8, 68], [104, 4, 69], [108, 4, 71],
	[112, 4, 68], [116, 4, 71], [120, 4, 74], [124, 4, 77],
]

# ---------------------------------------------------------------------------
# BOSS THEME "Colossus of the Dunes" (original composition)
# 28 bars of 4/4 at 175 BPM = exactly 38.4 s, looped seamlessly while a boss
# lives. One step (a sixteenth note) lasts 60 / 175 / 4 s = exactly 1890
# samples at 22.05 kHz (22050 x 60 / 700), so every note starts on a whole
# sample and the loop is 846,720 samples (28 bars x 16 steps x 1890).
#
# KEY AND COLOR
# B Phrygian dominant (B C D# E F# G A): the "snake charmer" flavour with the
# flat second (C) and the major third (D#). It is a different tonic and mode
# from every other cue (title D Phrygian dominant at 120 BPM, combat
# E Phrygian at 150 BPM, game over A minor at 90 BPM) and clearly faster and
# heavier: a relentless sixteenth-note bass ostinato, war-drum toms and a
# nasal 12.5% pulse lead with ornamental trills.
#
# FORM (bar numbers inside the loop; one chord per bar)
#   0-3    WAR DRUMS  B C B C        toms + ostinato, a wailing siren glide
#   4-11   RIFF A     B C B Am Em C B B   the snake-charmer hook (B C D# E)
#   12-19  RIFF B     Em C Am B Em C Am B hook a fourth higher, diatonic
#                                         thirds, sixteenth hats and arps
#   20-23  BREAK      B C B C        half-time slams, long wailing lead,
#                                    held pad, snare roll into the surge
#   24-27  SURGE      Am Em C C      sixteenth-note scale runs over a
#                                    double-time kick; ends on C
# The loop ends on C (the flat second) and wraps to the B of the intro: the
# Phrygian C -> B cadence resolves across the loop point, like the combat
# cue's F -> E.
#
# ROOM FOR SOUND EFFECTS
# Like the combat cue, the lead stays between A4 and C6, the kick is short,
# hats are 30 ms ticks and the mix is normalized to BOSS_PEAK (0.55), below
# the title's MUSIC_PEAK, because boss roars, slams and weapons play on top.
#
# DATA FORMAT
# Lead phrases use [start step, length in steps, MIDI note] like the other
# cues, optionally with a 4th entry: the note to glide to (siren wails).
# Steps count from the first bar of their SECTION (16 steps per bar).
# ---------------------------------------------------------------------------
const BOSS_CUE := &"boss_battle"
const BOSS_BPM := 175.0
const BOSS_BARS := 28
const BOSS_STEP_FRAMES := 1890
const BOSS_STEP_SECONDS := 1890.0 / 22050.0
const BOSS_PEAK := 0.55

# Chord name -> [bass root (octave 1-2), four arpeggio tones (octaves 3-4)].
const BOSS_CHORDS := {
	&"B": [35, [59, 63, 66, 71]],
	&"C": [36, [60, 64, 67, 72]],
	&"Am": [33, [57, 60, 64, 69]],
	&"Em": [40, [52, 55, 59, 64]],
}
# B Phrygian dominant pitch classes (B C D# E F# G A), for diatonic thirds.
const BOSS_SCALE := [11, 0, 3, 4, 6, 7, 9]

# WAR DRUMS: a siren that wails up and down a semitone, then climbs into
# RIFF A's opening B4.
const BOSS_INTRO_LEAD := [
	[0, 12, 71, 72], [12, 4, 71], [16, 12, 72, 71], [28, 4, 67],
	[32, 12, 71, 72], [44, 4, 75], [48, 6, 76], [54, 2, 75], [56, 4, 72], [60, 4, 75],
]
# RIFF A: the hook B C D# E D# C B, answered over C, then a falling Am / Em
# answer and a trilled B (B-C-B-C) to close the phrase.
const BOSS_RIFF_A := [
	[0, 2, 71], [2, 1, 72], [3, 1, 75], [4, 2, 76], [6, 2, 75], [8, 1, 72], [9, 1, 75], [10, 2, 72], [12, 4, 71],
	[16, 2, 72], [18, 1, 75], [19, 1, 76], [20, 2, 79], [22, 2, 78], [24, 1, 76], [25, 1, 78], [26, 2, 76], [28, 4, 75],
	[32, 2, 71], [34, 1, 72], [35, 1, 75], [36, 2, 76], [38, 2, 78], [40, 2, 79], [42, 2, 78], [44, 4, 76],
	[48, 2, 76], [50, 2, 72], [52, 2, 69], [54, 2, 72], [56, 6, 76], [62, 2, 75],
	[64, 2, 79], [66, 2, 76], [68, 1, 79], [69, 1, 81], [70, 4, 83], [74, 2, 81], [76, 4, 79],
	[80, 2, 79], [82, 2, 76], [84, 2, 72], [86, 2, 76], [88, 4, 79], [92, 2, 78], [94, 2, 76],
	[96, 3, 75], [99, 3, 76], [102, 2, 75], [104, 2, 72], [106, 2, 75], [108, 4, 71],
	[112, 1, 71], [113, 1, 72], [114, 1, 71], [115, 1, 72], [116, 4, 75], [120, 8, 71],
]
# RIFF B: the hook a fourth higher (from E5), peaking on C6, then a stepwise
# descent G F# E D# that leads into the BREAK.
const BOSS_RIFF_B := [
	[0, 2, 76], [2, 2, 79], [4, 1, 83], [5, 1, 84], [6, 4, 83], [10, 2, 79], [12, 4, 76],
	[16, 2, 76], [18, 2, 79], [20, 1, 84], [21, 1, 83], [22, 4, 84], [26, 2, 79], [28, 4, 76],
	[32, 3, 81], [35, 3, 79], [38, 2, 76], [40, 2, 72], [42, 2, 76], [44, 4, 81],
	[48, 2, 83], [50, 2, 78], [52, 2, 75], [54, 2, 78], [56, 6, 83], [62, 2, 84],
	[64, 2, 83], [66, 1, 84], [67, 1, 83], [68, 2, 79], [70, 2, 76], [72, 4, 79], [76, 4, 83],
	[80, 2, 84], [82, 2, 83], [84, 2, 79], [86, 2, 76], [88, 4, 72], [92, 4, 76],
	[96, 2, 76], [98, 2, 79], [100, 2, 81], [102, 2, 84], [104, 4, 83], [108, 4, 81],
	[112, 4, 79], [116, 4, 78], [120, 4, 76], [124, 4, 75],
]
# BREAK: long wailing notes between B5 and C6 over half-time slams.
const BOSS_BREAK_LEAD := [
	[0, 6, 83], [6, 2, 84], [8, 8, 83], [16, 6, 84], [22, 2, 83], [24, 8, 79],
	[32, 6, 83], [38, 2, 84], [40, 8, 84, 83], [48, 4, 83], [52, 4, 79], [56, 4, 78], [60, 4, 76],
]
# SURGE: two bars of sixteenth-note runs up and down the scale, then a
# falling answer that ends on C5 (the flat second) over the C chord.
const BOSS_SURGE := [
	[0, 1, 69], [1, 1, 71], [2, 1, 72], [3, 1, 75], [4, 1, 76], [5, 1, 78], [6, 1, 79], [7, 1, 81],
	[8, 1, 79], [9, 1, 78], [10, 1, 76], [11, 1, 75], [12, 1, 72], [13, 1, 71], [14, 1, 69], [15, 1, 71],
	[16, 1, 76], [17, 1, 78], [18, 1, 79], [19, 1, 81], [20, 1, 83], [21, 1, 84], [22, 1, 83], [23, 1, 81],
	[24, 1, 79], [25, 1, 78], [26, 1, 76], [27, 1, 75], [28, 1, 76], [29, 1, 78], [30, 1, 79], [31, 1, 81],
	[32, 4, 84], [36, 4, 83], [40, 4, 79], [44, 4, 76],
	[48, 2, 72], [50, 2, 75], [52, 2, 76], [54, 2, 79], [56, 8, 72],
]
# Sixteenth-note bass ostinato, semitones above the bar's root: the root
# hammers, jumps an octave, and keeps touching the flat second (+1) and the
# fifth (+7), which is what makes it sound menacing rather than heroic.
const BOSS_OSTINATO := [0, 0, 12, 0, 0, 1, 0, 0, 0, 0, 12, 0, 7, 0, 1, 0]

# One dictionary per section, in loop order. Keys like COMBAT_SECTIONS:
#   chords / lead / lead_duty / lead_vol / echo / harmony / arp
#   bass   "ostinato" (sixteenths) or "pedal" (two held notes per bar)
#   grit   adds a faint buzzing pulse an octave above the bass
#   drums  "war", "drive", "drive16", "slam" or "surge" (see _add_boss_drums)
#   pad    sustained quiet chord tones (BREAK only)
const BOSS_SECTIONS := [
	{
		"name": "WAR DRUMS", "chords": [&"B", &"C", &"B", &"C"],
		"lead": [BOSS_INTRO_LEAD], "lead_duty": 0.5, "lead_vol": 0.11, "echo": 0.35,
		"harmony": false, "arp": 0, "bass": "ostinato", "grit": false, "drums": "war",
		"pad": false, "crash": false,
	},
	{
		"name": "RIFF A", "chords": [&"B", &"C", &"B", &"Am", &"Em", &"C", &"B", &"B"],
		"lead": [BOSS_RIFF_A], "lead_duty": 0.125, "lead_vol": 0.16, "echo": 0.25,
		"harmony": false, "arp": 8, "bass": "ostinato", "grit": false, "drums": "drive",
		"pad": false, "crash": true,
	},
	{
		"name": "RIFF B", "chords": [&"Em", &"C", &"Am", &"B", &"Em", &"C", &"Am", &"B"],
		"lead": [BOSS_RIFF_B], "lead_duty": 0.25, "lead_vol": 0.16, "echo": 0.25,
		"harmony": true, "arp": 16, "bass": "ostinato", "grit": true, "drums": "drive16",
		"pad": false, "crash": true,
	},
	{
		"name": "BREAK", "chords": [&"B", &"C", &"B", &"C"],
		"lead": [BOSS_BREAK_LEAD], "lead_duty": 0.5, "lead_vol": 0.13, "echo": 0.45,
		"harmony": false, "arp": 0, "bass": "pedal", "grit": true, "drums": "slam",
		"pad": true, "crash": true,
	},
	{
		"name": "SURGE", "chords": [&"Am", &"Em", &"C", &"C"],
		"lead": [BOSS_SURGE], "lead_duty": 0.25, "lead_vol": 0.15, "echo": 0.0,
		"harmony": true, "arp": 16, "bass": "ostinato", "grit": true, "drums": "surge",
		"pad": false, "crash": true,
	},
]

# Background prefetch order: GameAudio renders these one after another at
# startup, so the title (needed on the very first screen) gets the CPU first
# and the arena loop is usually cached long before a run starts. The boss
# loop comes next: the first boss arrives after four or five
# minutes of play, long after it is cached. The short game-over loop comes
# last: it is only needed after a defeat, and if a run ends before it is
# cached, play_music() simply starts it when ready.
# The optional boss loop (&"thirsting_saint") is APPENDED last, so the
# prefetch order of every older cue is unchanged; it is only needed after a
# deliberate rank-3 summon, long after the background renders finished.
const MUSIC_CUES := [&"title", COMBAT_CUE, BOSS_CUE, GAME_OVER_CUE, &"cistern_depths", &"thirsting_saint"]

# ---------------------------------------------------------------------------
# CISTERN THEME "Cistern Depths" (original composition)
# 16 bars of 4/4. One step (a sixteenth) = 2940 samples = 0.1333 s at
# 22.05 kHz (112.5 BPM), so the loop is exactly 16 x 16 x 2940 = 752,640
# samples = 34.13 s and every note starts on a whole sample.
#
# MOOD
# Underground, damp and tense rather than driving: D natural minor with a
# borrowed A MAJOR dominant (C#) at the phrase ends. Held triangle bass, a quiet
# 50% pulse pad, thin dripping 12.5% arpeggios with a dotted echo, a sparse
# pulse lead with a long echo ("the vault answers"), high "water drop"
# glides, a soft two-beat kick, a rim tick and a slow filtered-noise wash.
# It is slower and darker than the desert loop and the boss loop, so the
# area change is audible at once, and it leaves room for weapon SFX (lead
# between F4 and F5, short percussion, peak CISTERN_PEAK).
#
# FORM (chords one per bar)
#   0-7    Dm Dm Bb C | Dm Am Bb A     the descending lead
#   8-15   Dm F C Gm  | Bb C A A        the higher answer; A -> Dm resolves
#                                       across the loop point
# Added to MUSIC_CUES LAST, so the background prefetch order of the title,
# desert, boss and game-over loops is unchanged; the first quicksand opens
# after 90 s, long after every render finished on normal machines, and a
# play_music() request for a cue still rendering starts it when ready.
# ---------------------------------------------------------------------------
const CISTERN_CUE := &"cistern_depths"
const CISTERN_BARS := 16
const CISTERN_STEP_FRAMES := 2940
const CISTERN_STEP_SECONDS := 2940.0 / 22050.0
const CISTERN_PEAK := 0.5
const CISTERN_CHORDS := {
	&"Dm": [38, [50, 53, 57, 62]],
	&"Bb": [34, [46, 50, 53, 58]],
	&"C": [36, [48, 52, 55, 60]],
	&"Am": [33, [45, 48, 52, 57]],
	&"A": [33, [45, 49, 52, 57]],
	&"F": [41, [53, 57, 60, 65]],
	&"Gm": [43, [55, 58, 62, 67]],
}
const CISTERN_PROGRESSION := [&"Dm", &"Dm", &"Bb", &"C", &"Dm", &"Am", &"Bb", &"A",
	&"Dm", &"F", &"C", &"Gm", &"Bb", &"C", &"A", &"A"]
# [start step, length in steps, MIDI note]; steps count from bar 0 / bar 8.
const CISTERN_LEAD_A := [
	[0, 6, 69], [6, 2, 72], [8, 8, 74], [16, 6, 72], [22, 2, 70], [24, 8, 69],
	[32, 4, 65], [36, 4, 67], [40, 8, 70], [48, 6, 72], [54, 2, 74], [56, 8, 76],
	[64, 6, 74], [70, 2, 72], [72, 8, 69], [80, 4, 72], [84, 4, 69], [88, 8, 64],
	[96, 6, 70], [102, 2, 69], [104, 8, 65], [112, 4, 64], [116, 4, 67], [120, 8, 73],
]
const CISTERN_LEAD_B := [
	[0, 4, 74], [4, 4, 72], [8, 8, 69], [16, 4, 72], [20, 4, 69], [24, 8, 65],
	[32, 8, 67], [40, 4, 64], [44, 4, 67], [48, 8, 70], [56, 8, 67],
	[64, 4, 70], [68, 4, 74], [72, 8, 77], [80, 8, 76], [88, 8, 72],
	[96, 4, 73], [100, 4, 76], [104, 8, 73], [112, 8, 71], [120, 8, 69],
]
# Steps (inside the 256-step loop) of the high water-drop glides.
const CISTERN_DROPS := [6, 27, 45, 70, 93, 118, 141, 166, 187, 205, 230, 251]
const CISTERN_DROP_NOTES := [93, 88, 96, 91, 89, 95, 92, 88, 94, 90, 96, 89]

# ---------------------------------------------------------------------------
# OPTIONAL BOSS THEME "Mirage Litany" (original composition)
# Plays only while the Thirsting Saint (the optional Insight boss) is alive;
# the BossDirector requests it at the spawn and restores the area cue after
# the fight through the same single music player as every other cue.
# 16 bars of 4/4. One step (a sixteenth) = 2520 samples = 0.1143 s at
# 22.05 kHz (131.25 BPM), so the loop is exactly 16 x 16 x 2520 = 645,120
# samples = 29.26 s (about 1.3 MB cached) and every note starts on a whole
# sample.
#
# MOOD
# A processional chant rather than a war march: F# harmonic minor (the E#
# leading tone gives the C# MAJOR dominant its pull), a hollow organ pad of
# two slightly detuned 50% pulses, a chanted lead doubled an octave lower by
# a triangle with a short "reflected" echo, a thin bell arpeggio that goes UP
# the chord in the first half of every bar and mirrors it back DOWN in the
# second (the "reflection" motif), a triangle bass on the strong beats, low
# tom strokes, a rim tick and a slow water wash every four bars. Slower and
# more spacious than the Abomination's B Phrygian-dominant theme, so the two
# bosses are instantly distinguishable.
#
# FORM (one chord per bar)
#   0-3   F#m D  E   C#      phrase A, the chant
#   4-7   F#m Bm C#  C#      phrase A', rising to G#5
#   8-11  D   E  F#m C#      phrase B, the answer up to A5
#   12-15 Bm  D  C#  C#      phrase B', ending on G#5 so the C# dominant
#                            resolves to F# minor across the loop point
# ROOM FOR SOUND EFFECTS: lead between G#4 and A5, short percussion, peak
# SAINT_PEAK (0.5), like the cistern loop.
# DATA FORMAT: lead entries are [start step, length in steps, MIDI note];
# steps count from the first bar of the PHRASE (64 steps per phrase).
# ---------------------------------------------------------------------------
const SAINT_CUE := &"thirsting_saint"
const SAINT_BARS := 16
const SAINT_STEP_FRAMES := 2520
const SAINT_STEP_SECONDS := 2520.0 / 22050.0
const SAINT_PEAK := 0.5
const SAINT_CHORDS := {
	&"F#m": [42, [54, 57, 61, 66]],
	&"D": [38, [50, 54, 57, 62]],
	&"E": [40, [52, 56, 59, 64]],
	&"C#": [37, [49, 53, 56, 61]],
	&"Bm": [35, [47, 50, 54, 59]],
}
const SAINT_PROGRESSION := [&"F#m", &"D", &"E", &"C#", &"F#m", &"Bm", &"C#", &"C#",
	&"D", &"E", &"F#m", &"C#", &"Bm", &"D", &"C#", &"C#"]
const SAINT_PHRASES := [
	# A
	[[0, 6, 73], [6, 2, 74], [8, 8, 73], [16, 4, 69], [20, 4, 71], [24, 8, 74],
		[32, 6, 76], [38, 2, 74], [40, 8, 73], [48, 4, 71], [52, 4, 69], [56, 8, 68]],
	# A'
	[[0, 6, 73], [6, 2, 74], [8, 8, 78], [16, 4, 74], [20, 4, 73], [24, 8, 71],
		[32, 4, 73], [36, 4, 77], [40, 8, 80], [48, 8, 77], [56, 8, 73]],
	# B
	[[0, 4, 78], [4, 4, 76], [8, 8, 74], [16, 4, 76], [20, 4, 78], [24, 8, 80],
		[32, 8, 81], [40, 4, 80], [44, 4, 78], [48, 8, 77], [56, 8, 73]],
	# B'
	[[0, 6, 74], [6, 2, 73], [8, 8, 71], [16, 4, 74], [20, 4, 78], [24, 8, 81],
		[32, 4, 80], [36, 4, 77], [40, 8, 73], [48, 8, 77], [56, 8, 80]],
]
# Up the chord, then mirrored back down (indices into the chord's tones).
const SAINT_MIRROR_ARP := [0, 1, 2, 3, 3, 2, 1, 0]


static func has_sfx(id: StringName) -> bool:
	return SFX.has(id)


static func get_sfx_spec(id: StringName) -> Dictionary:
	return SFX.get(id, {})


static func render_sfx(id: StringName) -> PackedFloat32Array:
	# Mix all layers of one effect into a buffer just long enough for the
	# latest-ending layer, then normalize and fade the edges.
	var spec: Dictionary = SFX[id]
	var layers: Array = spec["layers"]
	var length := 0.0
	for layer in layers:
		length = maxf(length, Synth.layer_end_time(layer))
	var buffer := Synth.new_buffer(length + 0.01)
	for layer in layers:
		buffer = Synth.add_layer(buffer, layer, false)
	buffer = Synth.normalize(buffer, SFX_PEAK)
	return Synth.fade_edges(buffer, 0.002)


static func has_music(cue: StringName) -> bool:
	return MUSIC_CUES.has(cue)


static func render_music(cue: StringName) -> PackedFloat32Array:
	# Runs on a WorkerThreadPool thread: pure computation only.
	if cue == &"title":
		return _render_title_theme()
	if cue == COMBAT_CUE:
		var buffer := mix_layers(build_combat_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(buffer, COMBAT_PEAK)
	if cue == GAME_OVER_CUE:
		var game_over := mix_layers(build_game_over_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(game_over, GAME_OVER_PEAK)
	if cue == BOSS_CUE:
		var boss := mix_layers(build_boss_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(boss, BOSS_PEAK)
	if cue == CISTERN_CUE:
		var cistern := mix_layers(build_cistern_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(cistern, CISTERN_PEAK)
	if cue == SAINT_CUE:
		var saint := mix_layers(build_saint_layers(), get_music_loop_frames(cue), true)
		return Synth.normalize(saint, SAINT_PEAK)
	return PackedFloat32Array()


static func get_music_loop_frames(cue: StringName) -> int:
	# Exact loop length in sample frames (0 for unknown cues). The arena loop
	# is counted in whole steps instead of seconds: 57.6 s is not exact in
	# binary floating point, and ceil(57.6 * 22050) could add a stray sample
	# that would shift the beat by one sample on every repeat.
	if cue == &"title":
		return roundi(TITLE_BARS * 16 * (60.0 / TITLE_BPM / 4.0) * Synth.SAMPLE_RATE)
	if cue == COMBAT_CUE:
		return COMBAT_BARS * 16 * COMBAT_STEP_FRAMES
	if cue == GAME_OVER_CUE:
		return GAME_OVER_BARS * 16 * GAME_OVER_STEP_FRAMES
	if cue == BOSS_CUE:
		return BOSS_BARS * 16 * BOSS_STEP_FRAMES
	if cue == CISTERN_CUE:
		return CISTERN_BARS * 16 * CISTERN_STEP_FRAMES
	if cue == SAINT_CUE:
		return SAINT_BARS * 16 * SAINT_STEP_FRAMES
	return 0


static func mix_layers(layers: Array, frames: int, wrap_around: bool) -> PackedFloat32Array:
	# Sum layer dictionaries into a zeroed buffer of exactly `frames` samples.
	# wrap_around = true folds tails past the end back onto the start, which
	# makes a seamless loop (see retro_synth.gd). The validation scripts also
	# call this with wrap_around = false to build an "unrolled" reference.
	var buffer := PackedFloat32Array()
	buffer.resize(maxi(1, frames))
	buffer.fill(0.0)
	for layer in layers:
		buffer = Synth.add_layer(buffer, layer, wrap_around)
	return buffer


static func combat_step_time(step: float) -> float:
	# Seconds at which a step starts. add_layer() truncates at * rate to an
	# integer sample, and 0.1 s is not exact in binary, so 3 * 0.1 * 22050
	# might come out as 6614.9999 and land one sample early. A quarter-sample
	# bias makes the truncation always hit the intended sample exactly.
	return (step * COMBAT_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_combat_layers() -> Array:
	# Converts the section data above into RetroSynth layer dictionaries
	# (roughly two thousand short notes). Kept separate from rendering so validation
	# can inspect the event list and rebuild the loop without wrap-around.
	var layers: Array = []
	var bar := 0
	for section in COMBAT_SECTIONS:
		var chords: Array = section["chords"]
		_add_combat_lead(layers, section, bar * 16)
		for index in range(chords.size()):
			var chord: Array = COMBAT_CHORDS[chords[index]]
			var bar_step := (bar + index) * 16
			_add_combat_bass(layers, section, chord, bar_step)
			_add_combat_arp(layers, section, chord, bar_step)
			if bool(section["counter"]):
				_add_combat_counter(layers, chord, bar_step)
			_add_combat_drums(layers, section, index, chords.size(), bar_step)
		bar += chords.size()
	return layers


static func _add_combat_lead(layers: Array, section: Dictionary, first_step: int) -> void:
	var duty: float = section["lead_duty"]
	var volume: float = section["lead_vol"]
	var echo_level: float = section["echo"]
	for phrase in section["lead"]:
		for note in phrase:
			var start: int = first_step + int(note[0])
			var steps: int = int(note[1])
			# 90% gate: a short gap between notes keeps fast runs articulate.
			var lead := {
				"wave": "pulse", "duty": duty, "note": note[2], "at": combat_step_time(start),
				"len": steps * COMBAT_STEP_SECONDS * 0.9, "vol": volume, "attack": 0.004, "release": 0.04,
			}
			if steps >= 4:
				# Vibrato only on held notes, slightly faster than the title's.
				lead["vib_rate"] = 6.0
				lead["vib_depth"] = 0.007
			layers.append(lead)
			if echo_level > 0.0:
				# Dotted-eighth echo (3 steps), hollow 50% duty like the title.
				var echo := lead.duplicate()
				echo["at"] = combat_step_time(start + 3)
				echo["vol"] = volume * echo_level
				echo["duty"] = 0.5
				layers.append(echo)
			if bool(section["harmony"]):
				# Parallel diatonic thirds: thin and quiet so the lead stays on top.
				var third := lead.duplicate()
				third["note"] = _diatonic_below(int(note[2]), 2)
				third["duty"] = 0.125
				third["vol"] = volume * 0.45
				layers.append(third)


static func _diatonic_below(note: int, scale_steps: int) -> int:
	# Walk down the E Phrygian scale: two scale steps below E is C, below
	# F is D, and so on. Chromatic notes (G#) simply take the next lower
	# white keys, which still gives a consonant third.
	var result := note
	var moved := 0
	while moved < scale_steps:
		result -= 1
		if COMBAT_SCALE.has(posmod(result, 12)):
			moved += 1
	return result


static func _add_combat_bass(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var root: int = chord[0]
	var pattern: Array = COMBAT_BASS_GALLOP if section["bass"] == "gallop" else COMBAT_BASS_OCTAVES
	for hit in pattern:
		var note: int = root + int(hit[2])
		var at := combat_step_time(bar_step + int(hit[0]))
		var length: float = int(hit[1]) * COMBAT_STEP_SECONDS * 0.85
		# Triangle bass, detached (85% gate) so the gallop rhythm is audible.
		layers.append({
			"wave": "triangle", "note": note, "at": at, "len": length,
			"vol": 0.3, "attack": 0.003, "release": 0.02,
		})
		if bool(section["bass_grit"]):
			# SURGE only: a faint 50% pulse an octave up adds buzz without
			# adding low-end weight that would mask the shotgun's thump.
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": note + 12, "at": at, "len": length,
				"vol": 0.04, "attack": 0.003, "release": 0.02,
			})


static func _add_combat_arp(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var rate: int = section["arp"]
	if rate <= 0:
		return
	var tones: Array = chord[1]
	var shift: int = section["arp_shift"]
	# Steps between notes: 2 for eighths, 1 for sixteenths.
	var spacing: int = int(16.0 / float(rate))
	for index in range(rate):
		# Thin 12.5% pulse blips that decay quickly: rhythm and harmony
		# without covering the lead's register.
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": int(tones[COMBAT_ARP[index % 8]]) + shift,
			"at": combat_step_time(bar_step + index * spacing),
			"len": spacing * COMBAT_STEP_SECONDS * 0.85, "vol": 0.06, "decay": 6.0, "release": 0.03,
		})


static func _add_combat_counter(layers: Array, chord: Array, bar_step: int) -> void:
	# THEME II only: two soft half notes per bar from the chord's third and
	# fifth, an octave up (for example G4 then B4 over Em).
	var tones: Array = chord[1]
	for half in range(2):
		layers.append({
			"wave": "pulse", "duty": 0.5, "note": int(tones[1 + half]) + 12,
			"at": combat_step_time(bar_step + half * 8), "len": 8 * COMBAT_STEP_SECONDS * 0.95,
			"vol": 0.05, "attack": 0.03, "release": 0.08, "vib_rate": 5.0, "vib_depth": 0.006,
		})


static func _add_combat_drums(layers: Array, section: Dictionary, bar_index: int, bar_count: int, bar_step: int) -> void:
	# Default "drive" groove: kick on 1, the "and" of 2 and 3; snare on 2 and
	# 4; closed hats on every eighth, accented on the off-beats.
	var kicks: Array = [0, 6, 8]
	var snares: Array = [4, 12]
	var hats: Array = [0, 2, 4, 6, 8, 10, 12, 14]
	match section["drums"]:
		"intro":
			# Sparse start: no snare for the first two bars of the loop.
			kicks = [0, 8]
			hats = [2, 6, 10, 14]
			if bar_index < 2:
				snares = []
		"halftime":
			# First half of the MIRAGE: snare on beat 3 only feels half as
			# fast while the octave bass keeps the eighths moving.
			if bar_index < 4:
				kicks = [0, 10]
				snares = [8]
		"surge":
			kicks = [0, 6, 8, 10]
			hats = range(16)

	# Section fills: the last bar adds rising sixteenth snares. The MIRAGE
	# ends with a full two-beat roll that launches the SURGE.
	var fill: Array = []
	if bar_index == bar_count - 1:
		fill = [13, 14, 15]
		if section["drums"] == "halftime":
			fill = [8, 9, 10, 11, 12, 13, 14, 15]

	for kick in kicks:
		# Short triangle "thump": 80 ms, so it never smears the shotgun.
		layers.append({
			"wave": "triangle", "f0": 170.0, "f1": 48.0, "at": combat_step_time(bar_step + int(kick)),
			"len": 0.08, "vol": 0.45, "decay": 20.0, "attack": 0.001, "release": 0.015,
		})
	for snare in snares:
		if fill.has(snare):
			continue
		_add_combat_snare(layers, bar_step + int(snare), 1.0)
	for position in range(fill.size()):
		# Fill volume climbs from 40% to 100% of a normal snare.
		var gain := lerpf(0.4, 1.0, float(position + 1) / float(fill.size()))
		_add_combat_snare(layers, bar_step + int(fill[position]), gain)
	for hat in hats:
		var off_beat: bool = int(hat) % 4 == 2
		var level := 0.055 if off_beat else (0.035 if int(hat) % 2 == 0 else 0.025)
		layers.append({
			"wave": "noise", "short": true, "f0": 14000.0, "at": combat_step_time(bar_step + int(hat)),
			"len": 0.03, "vol": level, "decay": 80.0, "attack": 0.001,
		})
	if bar_index == 0 and bool(section["crash"]):
		# Soft long-noise crash marks each new section.
		layers.append({
			"wave": "noise", "f0": 11000.0, "at": combat_step_time(bar_step), "len": 0.6,
			"vol": 0.07, "decay": 5.0, "attack": 0.002, "release": 0.2, "seed": 0x3C21,
		})


static func _add_combat_snare(layers: Array, step: int, gain: float) -> void:
	# Noise burst plus a short triangle "body", like the title's snare.
	var at := combat_step_time(step)
	layers.append({
		"wave": "noise", "f0": 9000.0, "at": at, "len": 0.12, "vol": 0.18 * gain,
		"decay": 24.0, "attack": 0.001,
	})
	layers.append({
		"wave": "triangle", "f0": 230.0, "f1": 160.0, "at": at, "len": 0.05,
		"vol": 0.14 * gain, "attack": 0.001,
	})


static func _render_title_theme() -> PackedFloat32Array:
	var step := 60.0 / TITLE_BPM / 4.0
	var buffer := Synth.new_buffer(TITLE_BARS * 16 * step)

	# Lead melody plus a quiet dotted-eighth echo (3 steps later). wrap_around
	# lets the echo of the last notes continue at the start of the loop.
	for note in TITLE_LEAD:
		var start: float = float(note[0]) * step
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": note[2], "at": start,
			"len": steps * step * 0.92, "vol": 0.2, "attack": 0.004, "release": 0.05,
		}
		if steps >= 4:
			# Gentle vibrato only on held notes, like a hand-tuned chip track.
			lead["vib_rate"] = 5.5
			lead["vib_depth"] = 0.006
		buffer = Synth.add_layer(buffer, lead, true)
		var echo := lead.duplicate()
		echo["at"] = start + 3.0 * step
		echo["vol"] = 0.06
		echo["duty"] = 0.5
		buffer = Synth.add_layer(buffer, echo, true)

	for bar in range(TITLE_BARS):
		var bar_start := float(bar * 16) * step
		var chord: Array = TITLE_CHORDS[bar]
		var root: int = TITLE_BASS[bar]
		for eighth in range(8):
			var at := bar_start + float(eighth * 2) * step
			# Arpeggio: thin pulse, short decaying blips.
			buffer = Synth.add_layer(buffer, {
				"wave": "pulse", "duty": 0.125, "note": chord[ARP_PATTERN[eighth]], "at": at,
				"len": 0.18, "vol": 0.07, "decay": 5.0, "release": 0.04,
			}, true)
			# Bass: triangle eighth notes, slightly detached.
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "note": root + int(BASS_PATTERN[eighth]), "at": at,
				"len": 0.22, "vol": 0.34, "attack": 0.005, "release": 0.03,
			}, true)

		# Drums. Kick on beats 1 and 3 (plus a pickup in bars 4 and 8),
		# snare on 2 and 4, closed hats on the off-beats.
		var kicks := [0, 8]
		if bar == 3 or bar == 7:
			kicks = [0, 6, 8]
		for kick in kicks:
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "f0": 160.0, "f1": 50.0, "at": bar_start + float(kick) * step,
				"len": 0.1, "vol": 0.5, "decay": 18.0, "attack": 0.001, "release": 0.02,
			}, true)
		for snare in [4, 12]:
			var snare_at := bar_start + float(snare) * step
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "f0": 9000.0, "at": snare_at, "len": 0.13, "vol": 0.22,
				"decay": 22.0, "attack": 0.001,
			}, true)
			buffer = Synth.add_layer(buffer, {
				"wave": "triangle", "f0": 240.0, "f1": 170.0, "at": snare_at, "len": 0.05,
				"vol": 0.18, "attack": 0.001,
			}, true)
		for hat in [2, 6, 10, 14]:
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "short": true, "f0": 14000.0, "at": bar_start + float(hat) * step,
				"len": 0.035, "vol": 0.07, "decay": 70.0, "attack": 0.001,
			}, true)
		if bar >= 4:
			# Second half: an extra open hat on the last off-beat adds drive.
			buffer = Synth.add_layer(buffer, {
				"wave": "noise", "f0": 12000.0, "at": bar_start + 15.0 * step, "len": 0.1,
				"vol": 0.05, "decay": 20.0, "attack": 0.001,
			}, true)

	return Synth.normalize(buffer, MUSIC_PEAK)


static func game_over_step_time(step: float) -> float:
	# Seconds at which a game-over step starts, with the same quarter-sample
	# bias as combat_step_time() so truncation lands exactly on the grid.
	return (step * GAME_OVER_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_game_over_layers() -> Array:
	# Converts the GAME OVER data above into RetroSynth layers (about 170
	# notes). Kept separate from rendering, like build_combat_layers(), so the
	# validation script can inspect the events and build an unrolled render.
	var layers: Array = []
	var step_seconds := GAME_OVER_STEP_SECONDS

	# Lament lead plus a hollow dotted-eighth echo. Slow, wide vibrato on every
	# held note makes the pulse "waver" like a voice failing in the heat.
	for note in GAME_OVER_LEAD:
		var start: int = int(note[0])
		var steps: int = int(note[1])
		var lead := {
			"wave": "pulse", "duty": 0.25, "note": note[2], "at": game_over_step_time(start),
			"len": steps * step_seconds * 0.92, "vol": 0.16, "attack": 0.02, "release": 0.12,
		}
		if steps >= 4:
			lead["vib_rate"] = 4.5
			lead["vib_depth"] = 0.012
		layers.append(lead)
		var echo := lead.duplicate()
		echo["at"] = game_over_step_time(start + 3)
		echo["vol"] = 0.16 * 0.35
		echo["duty"] = 0.5
		layers.append(echo)

	for bar in range(GAME_OVER_BARS):
		var chord: Array = GAME_OVER_CHORDS[GAME_OVER_PROGRESSION[bar]]
		var root: int = chord[0]
		var bar_step := bar * 16

		# Bass: two triangle half notes. The final bar walks E -> G#, the
		# leading tone into bar 1's A.
		for half in range(2):
			var bass_note := root
			if bar == GAME_OVER_BARS - 1 and half == 1:
				bass_note = root + 4
			layers.append({
				"wave": "triangle", "note": bass_note, "at": game_over_step_time(bar_step + half * 8),
				"len": 8 * step_seconds * 0.9, "vol": 0.32, "attack": 0.01, "release": 0.1,
			})

		# Organ pad: each chord tone swells in and out across the bar.
		for tone in chord[1]:
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": int(tone), "at": game_over_step_time(bar_step),
				"len": 16 * step_seconds * 0.98, "vol": 0.032, "attack": 0.4, "release": 0.6,
				"vib_rate": 3.2, "vib_depth": 0.004,
			})

		# Heartbeat: "lub-dub" twice per bar, quickening to four in the last
		# two bars as the dread builds towards the loop point.
		var beats: Array = [0, 2, 8, 10]
		if bar >= GAME_OVER_BARS - 2:
			beats = [0, 2, 4, 6, 8, 10, 12, 14]
		for index in range(beats.size()):
			var lub: bool = index % 2 == 0
			layers.append({
				"wave": "triangle", "f0": 120.0 if lub else 100.0, "f1": 42.0,
				"at": game_over_step_time(bar_step + int(beats[index])), "len": 0.13,
				"vol": 0.42 if lub else 0.28, "decay": 16.0, "attack": 0.002, "release": 0.03,
			})

		# Bells: a thin high ping on the root, answered by its tritone.
		for bell in [[4, 36], [12, 42]]:
			layers.append({
				"wave": "pulse", "duty": 0.125, "note": root + int(bell[1]),
				"at": game_over_step_time(bar_step + int(bell[0])), "len": 1.0,
				"vol": 0.045, "decay": 3.5, "attack": 0.002, "release": 0.2,
			})

	# Funeral toll on bars 1 and 5: a deep triangle with a faint pulse
	# overtone, both decaying slowly.
	for bar in [0, 4]:
		var toll_root: int = int(GAME_OVER_CHORDS[GAME_OVER_PROGRESSION[bar]][0]) - 12
		var toll_at := game_over_step_time(bar * 16)
		layers.append({
			"wave": "triangle", "note": toll_root, "at": toll_at, "len": 2.4,
			"vol": 0.3, "decay": 1.2, "attack": 0.004, "release": 0.3,
		})
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": toll_root + 24, "at": toll_at, "len": 2.4,
			"vol": 0.08, "decay": 1.6, "attack": 0.004, "release": 0.3,
		})

	# Desert wind: four overlapping low-passed noise swells (6 s each, every
	# 5.33 s). The cutoff alternately rises and falls, so the bed breathes.
	# wrap_around folds the last swell's tail onto the loop start.
	for index in range(4):
		var rising: bool = index % 2 == 0
		layers.append({
			"wave": "noise", "f0": 22050.0, "lp0": 350.0 if rising else 1500.0, "lp1": 1500.0 if rising else 350.0,
			"at": game_over_step_time(index * 32), "len": 36 * step_seconds, "vol": 0.09,
			"attack": 1.6, "release": 2.2, "seed": 0x1F00 + index * 0x0123,
		})
	return layers


# ------------------------------------------------------------ boss theme --

static func boss_step_time(step: float) -> float:
	# Seconds at which a boss-theme step starts, with the same quarter-sample
	# bias as combat_step_time() so truncation lands exactly on the grid.
	return (step * BOSS_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_boss_layers() -> Array:
	# Converts the BOSS THEME data above into RetroSynth layer dictionaries
	# (about two thousand short notes). Kept separate from rendering, like
	# build_combat_layers(), so validation can inspect the event list and
	# build an unrolled (non-wrapped) reference render of the loop.
	var layers: Array = []
	var bar := 0
	for section in BOSS_SECTIONS:
		var chords: Array = section["chords"]
		_add_boss_lead(layers, section, bar * 16)
		for index in range(chords.size()):
			var chord: Array = BOSS_CHORDS[chords[index]]
			var bar_step := (bar + index) * 16
			_add_boss_bass(layers, section, chord, bar_step)
			_add_boss_arp(layers, section, chord, bar_step)
			if bool(section["pad"]):
				_add_boss_pad(layers, chord, bar_step)
			_add_boss_drums(layers, section, index, chords.size(), bar_step)
		bar += chords.size()
	return layers


static func _add_boss_lead(layers: Array, section: Dictionary, first_step: int) -> void:
	var duty: float = section["lead_duty"]
	var volume: float = section["lead_vol"]
	var echo_level: float = section["echo"]
	for phrase in section["lead"]:
		for note in phrase:
			var start: int = first_step + int(note[0])
			var steps: int = int(note[1])
			# 88% gate: the fast ornaments stay articulate at 175 BPM.
			var lead := {
				"wave": "pulse", "duty": duty, "note": note[2], "at": boss_step_time(start),
				"len": steps * BOSS_STEP_SECONDS * 0.88, "vol": volume, "attack": 0.003, "release": 0.03,
			}
			if note.size() > 3:
				# Siren wail: glide to the 4th entry over the whole note.
				lead["note_to"] = note[3]
			if steps >= 4:
				# A fast, slightly wide vibrato on held notes: a nervous wail.
				lead["vib_rate"] = 7.5
				lead["vib_depth"] = 0.01
			layers.append(lead)
			if echo_level > 0.0:
				# Dotted-eighth echo (3 steps), hollow 50% duty.
				var echo := lead.duplicate()
				echo["at"] = boss_step_time(start + 3)
				echo["vol"] = volume * echo_level
				echo["duty"] = 0.5
				layers.append(echo)
			if bool(section["harmony"]):
				# Diatonic third below in B Phrygian dominant, thin and quiet.
				var third := lead.duplicate()
				third["note"] = _boss_diatonic_below(int(note[2]), 2)
				if note.size() > 3:
					third["note_to"] = _boss_diatonic_below(int(note[3]), 2)
				third["duty"] = 0.125
				third["vol"] = volume * 0.45
				layers.append(third)


static func _boss_diatonic_below(note: int, scale_steps: int) -> int:
	# Walk down the B Phrygian dominant scale (see BOSS_SCALE). Bounded: the
	# scale has a member in every three semitones, so at most 6 steps per
	# scale step are needed.
	var result := note
	var moved := 0
	var guard := 0
	while moved < scale_steps and guard < 24:
		guard += 1
		result -= 1
		if BOSS_SCALE.has(posmod(result, 12)):
			moved += 1
	return result


static func _add_boss_bass(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var root: int = chord[0]
	var grit: bool = section["grit"]
	if section["bass"] == "pedal":
		# BREAK: two held notes per bar under the half-time slams.
		for half in range(2):
			var at := boss_step_time(bar_step + half * 8)
			var length := 8 * BOSS_STEP_SECONDS * 0.92
			layers.append({
				"wave": "triangle", "note": root, "at": at, "len": length,
				"vol": 0.34, "attack": 0.004, "release": 0.06,
			})
			if grit:
				layers.append({
					"wave": "pulse", "duty": 0.5, "note": root + 12, "at": at, "len": length,
					"vol": 0.035, "attack": 0.004, "release": 0.06, "vib_rate": 5.0, "vib_depth": 0.01,
				})
		return
	for step in range(16):
		var note: int = root + int(BOSS_OSTINATO[step])
		var at := boss_step_time(bar_step + step)
		# Detached sixteenths (80% gate) so the hammering is audible.
		layers.append({
			"wave": "triangle", "note": note, "at": at, "len": BOSS_STEP_SECONDS * 0.8,
			"vol": 0.28, "attack": 0.002, "release": 0.012,
		})
		if grit and step % 2 == 0:
			# A faint buzzing octave on the eighths adds bite without weight.
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": note + 12, "at": at, "len": BOSS_STEP_SECONDS * 0.8,
				"vol": 0.035, "attack": 0.002, "release": 0.012,
			})


static func _add_boss_arp(layers: Array, section: Dictionary, chord: Array, bar_step: int) -> void:
	var rate: int = section["arp"]
	if rate <= 0:
		return
	var tones: Array = chord[1]
	var spacing: int = int(16.0 / float(rate))
	for index in range(rate):
		# Thin 12.5% blips an octave above the chord tones, quick decay.
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": int(tones[COMBAT_ARP[index % 8]]) + 12,
			"at": boss_step_time(bar_step + index * spacing),
			"len": spacing * BOSS_STEP_SECONDS * 0.85, "vol": 0.045, "decay": 7.0, "release": 0.02,
		})


static func _add_boss_pad(layers: Array, chord: Array, bar_step: int) -> void:
	# BREAK only: three soft 50% pulse chord tones held for the whole bar.
	var tones: Array = chord[1]
	for index in range(3):
		layers.append({
			"wave": "pulse", "duty": 0.5, "note": int(tones[index]), "at": boss_step_time(bar_step),
			"len": 16 * BOSS_STEP_SECONDS * 0.97, "vol": 0.03, "attack": 0.15, "release": 0.3,
			"vib_rate": 4.0, "vib_depth": 0.005,
		})


static func _add_boss_drums(layers: Array, section: Dictionary, bar_index: int, bar_count: int, bar_step: int) -> void:
	# Grooves per section (steps within the bar, 16 per bar):
	#   war      kick 1 and 3, a low-tom war pattern and two high-tom answers
	#   drive    galloping kick (1, a, 3, a), snare 2 and 4, eighth hats
	#   drive16  drive + sixteenth hats + a metallic "anvil" tick
	#   slam     half-time: kick + low tom + crash on 1 and 3 only
	#   surge    double-time eighth kicks, snare 2 and 4, sixteenth hats
	var kicks: Array = [0, 3, 8, 11]
	var snares: Array = [4, 12]
	var hats: Array = [0, 2, 4, 6, 8, 10, 12, 14]
	var low_toms: Array = []
	var high_toms: Array = []
	var anvils: Array = []
	var slams: Array = []
	match section["drums"]:
		"war":
			kicks = [0, 8]
			snares = []
			low_toms = [0, 3, 6, 11, 14]
			high_toms = [10, 13]
			hats = [] if bar_index < 2 else [2, 6, 10, 14]
		"drive16":
			hats = range(16)
			anvils = [6, 14]
		"slam":
			kicks = []
			snares = []
			hats = [4, 12]
			slams = [0, 8]
		"surge":
			kicks = [0, 2, 4, 6, 8, 10, 12, 14]
			hats = range(16)
	# Fills: the last bar of each section adds rising snares; the BREAK ends
	# with a full one-bar sixteenth roll that launches the SURGE.
	var fill: Array = []
	if bar_index == bar_count - 1:
		fill = [12, 13, 14, 15]
		if section["drums"] == "slam":
			fill = range(16)
	for kick in kicks:
		# Short triangle thump (90 ms), never smearing the shotgun.
		layers.append({
			"wave": "triangle", "f0": 155.0, "f1": 45.0, "at": boss_step_time(bar_step + int(kick)),
			"len": 0.09, "vol": 0.45, "decay": 20.0, "attack": 0.001, "release": 0.015,
		})
	for slam in slams:
		# A heavy hit: kick, low tom and a short crash together.
		var at := boss_step_time(bar_step + int(slam))
		layers.append({
			"wave": "triangle", "f0": 150.0, "f1": 38.0, "at": at, "len": 0.16,
			"vol": 0.55, "decay": 12.0, "attack": 0.001, "release": 0.03,
		})
		layers.append({
			"wave": "noise", "f0": 11000.0, "at": at, "len": 0.45, "vol": 0.1,
			"decay": 7.0, "attack": 0.002, "release": 0.15, "seed": 0x2A61,
		})
		low_toms.append(int(slam))
	for tom in low_toms:
		layers.append({
			"wave": "triangle", "f0": 190.0, "f1": 85.0, "at": boss_step_time(bar_step + int(tom)),
			"len": 0.14, "vol": 0.32, "decay": 14.0, "attack": 0.001, "release": 0.03,
		})
	for tom in high_toms:
		layers.append({
			"wave": "triangle", "f0": 260.0, "f1": 135.0, "at": boss_step_time(bar_step + int(tom)),
			"len": 0.11, "vol": 0.26, "decay": 16.0, "attack": 0.001, "release": 0.025,
		})
	for snare in snares:
		if fill.has(snare):
			continue
		_add_boss_snare(layers, bar_step + int(snare), 1.0)
	for position in range(fill.size()):
		var gain := lerpf(0.35, 1.0, float(position + 1) / float(fill.size()))
		_add_boss_snare(layers, bar_step + int(fill[position]), gain)
	for hat in hats:
		var off_beat: bool = int(hat) % 4 == 2
		var level := 0.05 if off_beat else (0.032 if int(hat) % 2 == 0 else 0.022)
		layers.append({
			"wave": "noise", "short": true, "f0": 14000.0, "at": boss_step_time(bar_step + int(hat)),
			"len": 0.03, "vol": level, "decay": 80.0, "attack": 0.001,
		})
	for anvil in anvils:
		# A short metallic tick (short-mode noise + a thin high pulse).
		var anvil_at := boss_step_time(bar_step + int(anvil))
		layers.append({
			"wave": "pulse", "duty": 0.125, "note": 84, "at": anvil_at, "len": 0.05,
			"vol": 0.035, "decay": 40.0, "attack": 0.001, "release": 0.01,
		})
	if bar_index == 0 and bool(section["crash"]):
		layers.append({
			"wave": "noise", "f0": 11000.0, "at": boss_step_time(bar_step), "len": 0.6,
			"vol": 0.07, "decay": 5.0, "attack": 0.002, "release": 0.2, "seed": 0x3C21,
		})


static func _add_boss_snare(layers: Array, step: int, gain: float) -> void:
	# Noise burst plus a short triangle body, a little drier than the combat
	# snare so the faster tempo stays clean.
	var at := boss_step_time(step)
	layers.append({
		"wave": "noise", "f0": 9000.0, "at": at, "len": 0.1, "vol": 0.17 * gain,
		"decay": 28.0, "attack": 0.001,
	})
	layers.append({
		"wave": "triangle", "f0": 240.0, "f1": 165.0, "at": at, "len": 0.045,
		"vol": 0.13 * gain, "attack": 0.001,
	})


# --------------------------------------------------------- cistern theme --

static func cistern_step_time(step: float) -> float:
	# Same quarter-sample bias as combat_step_time() (exact grid placement).
	return (step * CISTERN_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_cistern_layers() -> Array:
	# Converts the CISTERN THEME data into RetroSynth layers (a few hundred
	# notes). Pure computation: safe on a WorkerThreadPool thread, and kept
	# separate from rendering like the other loops so validation can inspect
	# the event list (loop length, note range, no events past the end).
	var layers: Array = []
	for bar in range(CISTERN_BARS):
		var chord: Array = CISTERN_CHORDS[CISTERN_PROGRESSION[bar]]
		var bar_step := bar * 16
		var root: int = chord[0]
		var tones: Array = chord[1]
		# Held triangle bass: root, then root again an octave up on beat 3.
		for half in range(2):
			layers.append({
				"wave": "triangle", "note": root + 12 * half, "at": cistern_step_time(bar_step + half * 8),
				"len": 8 * CISTERN_STEP_SECONDS * 0.95, "vol": 0.3, "attack": 0.02, "release": 0.12,
			})
		# Quiet 50% pulse pad (three chord tones, slow swell).
		for index in range(3):
			layers.append({
				"wave": "pulse", "duty": 0.5, "note": int(tones[index + 1]), "at": cistern_step_time(bar_step),
				"len": 16 * CISTERN_STEP_SECONDS * 0.97, "vol": 0.022, "attack": 0.4, "release": 0.5,
				"vib_rate": 3.5, "vib_depth": 0.004,
			})
		# Dripping arpeggio on the eighths with a dotted (3-step) echo.
		for index in range(8):
			var tone: int = int(tones[ARP_PATTERN[index]]) + 12
			var arp := {
				"wave": "pulse", "duty": 0.125, "note": tone, "at": cistern_step_time(bar_step + index * 2),
				"len": 2 * CISTERN_STEP_SECONDS * 0.8, "vol": 0.04, "decay": 6.0, "release": 0.02,
			}
			layers.append(arp)
			var echo := arp.duplicate()
			# Keep event starts within the loop; only their release tails wrap.
			echo["at"] = cistern_step_time(posmod(bar_step + index * 2 + 3, CISTERN_BARS * 16))
			echo["vol"] = 0.016
			layers.append(echo)
		# Soft kick on beats 1 and the "and" of 3, a rim tick on beat 3,
		# quiet quarter hats.
		for kick in [0, 10]:
			layers.append({
				"wave": "triangle", "f0": 140.0, "f1": 45.0, "at": cistern_step_time(bar_step + int(kick)),
				"len": 0.1, "vol": 0.35, "decay": 16.0, "attack": 0.001, "release": 0.02,
			})
		layers.append({
			"wave": "noise", "short": true, "f0": 7000.0, "at": cistern_step_time(bar_step + 8),
			"len": 0.05, "vol": 0.06, "decay": 50.0, "attack": 0.001,
		})
		for hat in [2, 6, 10, 14]:
			layers.append({
				"wave": "noise", "short": true, "f0": 14000.0, "at": cistern_step_time(bar_step + int(hat)),
				"len": 0.025, "vol": 0.018, "decay": 90.0, "attack": 0.001,
			})
		if bar % 4 == 0:
			# A slow, dark water wash every four bars (wraps across the loop).
			layers.append({
				"wave": "noise", "f0": 22050.0, "lp0": 700.0, "lp1": 350.0, "at": cistern_step_time(bar_step),
				"len": 64 * CISTERN_STEP_SECONDS * 0.9, "vol": 0.03, "attack": 2.0, "release": 2.5,
				"seed": 0x2C1A + bar,
			})
	# Lead with a long echo ("the vault answers").
	for half in range(2):
		var phrase: Array = CISTERN_LEAD_A if half == 0 else CISTERN_LEAD_B
		for note in phrase:
			var start: int = half * 128 + int(note[0])
			var steps: int = int(note[1])
			var lead := {
				"wave": "pulse", "duty": 0.25, "note": note[2], "at": cistern_step_time(start),
				"len": steps * CISTERN_STEP_SECONDS * 0.9, "vol": 0.11, "attack": 0.01, "release": 0.08,
			}
			if steps >= 4:
				lead["vib_rate"] = 5.0
				lead["vib_depth"] = 0.007
			layers.append(lead)
			var echo := lead.duplicate()
			echo["at"] = cistern_step_time(posmod(start + 3, CISTERN_BARS * 16))
			echo["vol"] = 0.04
			echo["duty"] = 0.5
			layers.append(echo)
	# High water drops: a quick downward glide.
	for index in range(CISTERN_DROPS.size()):
		var drop_note: int = CISTERN_DROP_NOTES[index]
		layers.append({
			"wave": "triangle", "note": drop_note, "note_to": drop_note - 7,
			"at": cistern_step_time(int(CISTERN_DROPS[index])), "len": 0.07, "vol": 0.06,
			"attack": 0.001, "release": 0.03,
		})
	return layers


# ------------------------------------------------- optional boss theme --

static func saint_step_time(step: float) -> float:
	# Same quarter-sample bias as combat_step_time() (exact grid placement).
	return (step * SAINT_STEP_FRAMES + 0.25) / Synth.SAMPLE_RATE


static func build_saint_layers() -> Array:
	# Converts the "Mirage Litany" data into RetroSynth layers (roughly five
	# hundred notes). Pure computation: safe on a WorkerThreadPool thread.
	# Every event STARTS inside the loop (echo starts wrap with posmod); only
	# release tails run past the end and are folded back by wrap_around.
	var layers: Array = []
	var loop_steps := SAINT_BARS * 16
	for bar in range(SAINT_BARS):
		var chord: Array = SAINT_CHORDS[SAINT_PROGRESSION[bar]]
		var bar_step := bar * 16
		var root: int = chord[0]
		var tones: Array = chord[1]
		# Triangle bass on beats 1 and 3, a short pickup on the last eighth.
		for hit in [[0, 7, 0], [8, 5, 0], [14, 2, 12]]:
			layers.append({
				"wave": "triangle", "note": root + int(hit[2]), "at": saint_step_time(bar_step + int(hit[0])),
				"len": int(hit[1]) * SAINT_STEP_SECONDS * 0.92, "vol": 0.3, "attack": 0.01, "release": 0.08,
			})
		# Hollow organ pad: three chord tones on two slightly detuned pulses.
		for index in range(3):
			var tone: int = int(tones[index + 1])
			for detune in [0.0, 0.08]:
				layers.append({
					"wave": "pulse", "duty": 0.5, "note": float(tone) + float(detune),
					"at": saint_step_time(bar_step), "len": 16 * SAINT_STEP_SECONDS * 0.97,
					"vol": 0.016, "attack": 0.3, "release": 0.4, "vib_rate": 4.0, "vib_depth": 0.003,
				})
		# The mirrored bell arpeggio on the eighths (see SAINT_MIRROR_ARP).
		for index in range(8):
			layers.append({
				"wave": "pulse", "duty": 0.125, "note": int(tones[SAINT_MIRROR_ARP[index]]) + 24,
				"at": saint_step_time(bar_step + index * 2), "len": 2 * SAINT_STEP_SECONDS * 0.7,
				"vol": 0.03, "decay": 7.0, "release": 0.02,
			})
		# Processional percussion: low tom strokes, a rim tick on 2 and 4 and
		# quiet off-beat shakers; a short tom fill closes every fourth bar.
		var toms := [0, 6, 8]
		if bar % 4 == 3:
			toms = [0, 6, 8, 12, 14]
		for tom in toms:
			layers.append({
				"wave": "triangle", "f0": 160.0, "f1": 62.0, "at": saint_step_time(bar_step + int(tom)),
				"len": 0.14, "vol": 0.32, "decay": 12.0, "attack": 0.001, "release": 0.03,
			})
		for rim in [4, 12]:
			layers.append({
				"wave": "noise", "short": true, "f0": 6500.0, "at": saint_step_time(bar_step + int(rim)),
				"len": 0.045, "vol": 0.07, "decay": 55.0, "attack": 0.001,
			})
		for shaker in [2, 6, 10, 14]:
			layers.append({
				"wave": "noise", "f0": 15000.0, "at": saint_step_time(bar_step + int(shaker)),
				"len": 0.03, "vol": 0.02, "decay": 80.0, "attack": 0.001,
			})
		if bar % 4 == 0:
			# A slow water wash every four bars (its tail wraps across the loop).
			layers.append({
				"wave": "noise", "f0": 22050.0, "lp0": 900.0, "lp1": 400.0, "at": saint_step_time(bar_step),
				"len": 64 * SAINT_STEP_SECONDS * 0.85, "vol": 0.025, "attack": 1.5, "release": 2.0,
				"seed": 0x3D5E + bar,
			})
	# The chant: pulse lead, a triangle an octave below, and a short echo
	# three steps later (the "reflection" of every phrase note).
	for phrase_index in range(SAINT_PHRASES.size()):
		var phrase: Array = SAINT_PHRASES[phrase_index]
		for note in phrase:
			var start: int = phrase_index * 64 + int(note[0])
			var steps: int = int(note[1])
			var lead := {
				"wave": "pulse", "duty": 0.25, "note": note[2], "at": saint_step_time(start),
				"len": steps * SAINT_STEP_SECONDS * 0.9, "vol": 0.1, "attack": 0.02, "release": 0.08,
			}
			if steps >= 4:
				lead["vib_rate"] = 5.5
				lead["vib_depth"] = 0.008
			layers.append(lead)
			layers.append({
				"wave": "triangle", "note": int(note[2]) - 12, "at": saint_step_time(start),
				"len": steps * SAINT_STEP_SECONDS * 0.9, "vol": 0.08, "attack": 0.02, "release": 0.08,
			})
			var echo := lead.duplicate()
			echo["at"] = saint_step_time(posmod(start + 3, loop_steps))
			echo["vol"] = 0.035
			echo["duty"] = 0.5
			layers.append(echo)
	return layers
