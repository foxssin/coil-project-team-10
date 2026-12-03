class_name CharacterDefinition
extends Resource

# ---------------------------------------------------------------------------
# CharacterDefinition: everything the selection menu and Player need to know
# about one playable survivor.
#
# OWNERSHIP
# Instances live in res://data/characters/*.tres and are listed by
# scripts/characters/character_catalog.gd. The catalog INDEX is the gameplay ID that
# RunSession.selected_character stores (0 = Gunslinger, 1 = Desert Reaper,
# 2 = Scattergunner). Player resolves that index back to this Resource when a
# fresh arena starts. Like WeaponDefinition, this is shared read-only data.
#
# MENU ORDER IS SEPARATE FROM THE ID
# Cards are shown sorted by menu_order (Easy / Medium / Hard), so designers
# can rearrange the menu without changing what a remembered ID means.
#
# ADDING A CHARACTER
# 1. Duplicate an existing .tres in data/characters/.
# 2. Change the texts, colors and menu_order, and assign a WeaponDefinition.
# 3. Append the new file to CharacterCatalog.DEFINITIONS.
# The selection screen creates one card per catalog entry automatically.
# ---------------------------------------------------------------------------

# Stable identifier for logs/tests and the card node name.
@export var id: StringName = &"survivor"
# Short name used in the HUD and the "Selected: ..." line.
@export var display_name: String = "Survivor"
# Two-line card heading, e.g. "Gunslinger\nPistol (Easy)". When empty, the
# card shows display_name and the weapon's display_name instead.
@export_multiline var card_title: String = ""
# Lower values appear first on the selection screen. Ties keep catalog order.
@export var menu_order: int = 0
# Albedo color applied to the Player capsule (a private material copy).
@export var body_color: Color = Color.WHITE
# Optional card artwork. Empty keeps the framed placeholder empty. The
# CharacterSelect node's "portraits" Inspector array can still override it.
@export var portrait: Texture2D
# Strength/weakness lines shown on the card. \n separates the lines.
@export_multiline var style_text: String = ""
@export var weapon: WeaponDefinition

# ---------------------------------------------------------------------------
# PRESENTATION (generalizes the earlier single-character sprite selector)
# The shared scenes/player/player.tscn contains ONE AnimatedSprite3D with the
# Gunslinger sheet. Each character decides here whether it uses sprite art:
#   uses_scene_sprite      true: show the scene's AnimatedSprite3D (the
#                          Gunslinger's artwork) instead of the coloured
#                          fallback capsule
#   sprite_frames          optional OWN SpriteFrames for a future character;
#                          when set it replaces the scene's frames for this
#                          character only (needs walk_up/down/left/right)
#   hide_weapon_with_sprite  hide the code-built weapon while sprite art is
#                          active (the art already draws the weapon)
# Characters without art (Desert Reaper, Scattergunner) keep their coloured
# body AND their visible weapon model. Text fields above are English SOURCE
# messages translated at display (see README "Localization").
# ---------------------------------------------------------------------------
@export_group("Presentation")
@export var uses_scene_sprite: bool = false
@export var sprite_frames: SpriteFrames
@export var hide_weapon_with_sprite: bool = true


func uses_sprite_art() -> bool:
	return uses_scene_sprite or sprite_frames != null


func get_card_title() -> String:
	if card_title != "":
		return card_title
	return "%s\n%s" % [display_name, weapon.display_name if weapon != null else ""]
