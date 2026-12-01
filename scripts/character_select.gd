extends Control

const CHARACTERS := preload("res://scripts/character_catalog.gd")
# One card scene is instantiated per catalog entry at runtime. The menu no
# longer depends on hand-placed card nodes, so adding a character to the
# catalog automatically adds its card (the grid wraps after three columns).
const CARD_SCENE := preload("res://scenes/character_card.tscn")
const ARENA_PATH := "res://scenes/arena.tscn"
const TITLE_PATH := "res://scenes/title_screen.tscn"

# Presentation order is independent of persistent gameplay IDs. Keep 1
# meaning Reaper and 2 meaning Scattergunner even though the middle/right
# cards are displayed in Easy/Medium/Hard order. The order and the two-line
# card titles now come from each CharacterDefinition (menu_order, card_title).

# Optional future artwork, indexed by gameplay ID (0=Pistol, 1=Sabre,
# 2=Shotgun). Empty entries fall back to CharacterDefinition.portrait, and
# when that is empty too the framed placeholder stays empty. Artists can
# assign these textures in the Inspector without changing gameplay code.
@export var portraits: Array[Texture2D] = []

# Only persistent choices belong to RunSession. This scene does not create
# a live Player or apply upgrades; Play creates a fresh arena afterward.
@onready var cards_grid: GridContainer = $MarginContainer/VBoxContainer/ScrollContainer/CenterContainer/CardsGrid
@onready var scroll: ScrollContainer = $MarginContainer/VBoxContainer/ScrollContainer
@onready var selected_label: Label = $MarginContainer/VBoxContainer/SelectedLabel
@onready var play_button: Button = $MarginContainer/VBoxContainer/Actions/PlayButton
@onready var back_button: Button = $MarginContainer/VBoxContainer/Actions/BackButton
# cards is in display order; card_by_id maps gameplay ID -> its card.
var cards: Array[Button] = []
var card_by_id: Array[Button] = []
var selected_id: int = 0


func _ready() -> void:
	# Toggle buttons share a group so exactly one card stays selected.
	var group := ButtonGroup.new()
	card_by_id.resize(CHARACTERS.count())
	for character in CHARACTERS.get_menu_order():
		var definition := CHARACTERS.get_definition(character)
		var card := CARD_SCENE.instantiate() as Button
		# Name cards after their stable ID to keep the remote tree readable.
		card.name = String(definition.id)
		cards_grid.add_child(card)
		var contents := card.get_node("MarginContainer/VBoxContainer")
		var portrait := _portrait_for(character, definition)
		if portrait != null:
			contents.get_node("PortraitFrame/Portrait").texture = portrait
		contents.get_node("NameLabel").text = definition.get_card_title()
		contents.get_node("StyleLabel").text = definition.style_text
		card.button_group = group
		card.pressed.connect(_on_card_pressed.bind(character))
		card.focus_entered.connect(_reveal_card.bind(card))
		cards.append(card)
		card_by_id[character] = card
	# Package 3: state the run goal of the chosen mode under the heading.
	var instructions := get_node_or_null("MarginContainer/VBoxContainer/Instructions") as Label
	if instructions != null:
		if RunSession.selected_mode == RunSession.Mode.SURVIVAL:
			instructions.text = "Choose a weapon. Survive 5:00 AND slay the Dune Abomination (it rises at 4:00)."
		else:
			instructions.text = "Choose a weapon. Shape your run. A boss rises every five minutes."
	selected_id = clampi(RunSession.selected_character, 0, CHARACTERS.count() - 1)
	_select_character(selected_id)
	_card_for_id(selected_id).grab_focus()
	play_button.pressed.connect(_play)
	back_button.pressed.connect(_back)
	get_viewport().size_changed.connect(_update_columns)
	_update_columns()
	# The title theme keeps playing across Title <-> Selection: play_music()
	# ignores a request for the cue that is already running, so it neither
	# restarts nor duplicates. Hover/keyboard-focus blips are connected after
	# the initial grab_focus() calls above, and GameAudio only voices focus
	# changes caused by navigation keys, never programmatic focus.
	GameAudio.play_music(&"title")
	GameAudio.connect_ui_sounds(self)


func _portrait_for(character: int, definition: CharacterDefinition) -> Texture2D:
	# Scene-level Inspector override first, then the character's own data.
	if character < portraits.size() and portraits[character] != null:
		return portraits[character]
	return definition.portrait


func _update_columns() -> void:
	# On narrow windows use a scrollable vertical list. Header and action
	# buttons remain outside the ScrollContainer, so Play is always reachable.
	# canvas_items stretch keeps a virtual 1280-wide canvas even when the
	# real window is narrower. Use physical window width for this decision.
	cards_grid.columns = 3 if get_window().size.x >= 1000 else 1
	if not cards.is_empty():
		_reveal_card(_card_for_id(selected_id))


func _reveal_card(card: Control) -> void:
	# A resize can change the grid after focus was already assigned. Wait
	# for container layout before scrolling, otherwise an old card rectangle
	# may incorrectly appear visible. Do not steal focus from Play or Back.
	await get_tree().process_frame
	if is_inside_tree() and card.has_focus():
		scroll.ensure_control_visible(card)


func _on_card_pressed(character: int) -> void:
	# Player-initiated selection only. _ready() calls _select_character()
	# directly, so restoring the remembered choice stays silent.
	GameAudio.play_sfx(&"ui_select")
	_select_character(character)


func _select_character(character: int) -> void:
	selected_id = character
	RunSession.selected_character = character
	_card_for_id(character).button_pressed = true
	# Keep selection and keyboard focus aligned. The scroll container
	# follows focus when cards form a vertical list on narrow windows.
	_card_for_id(character).grab_focus()
	var definition := CHARACTERS.get_definition(character)
	selected_label.text = "Selected: %s / %s" % [definition.display_name, definition.weapon.display_name]


func _card_for_id(character: int) -> Button:
	# Translate gameplay identity into its UI card rather than silently
	# changing save/session meanings when a designer rearranges the cards.
	return card_by_id[clampi(character, 0, card_by_id.size() - 1)]


func _play() -> void:
	GameAudio.play_sfx(&"ui_start")
	_change_scene(ARENA_PATH)


func _back() -> void:
	GameAudio.play_sfx(&"ui_back")
	_change_scene(TITLE_PATH)


func _change_scene(path: String) -> void:
	# Disable every action during the request to avoid duplicate transitions.
	# Both selected mode and character remain in the autoload across scenes.
	play_button.disabled = true
	back_button.disabled = true
	for card in cards:
		card.disabled = true
	var error := get_tree().change_scene_to_file(path)
	if error != OK:
		play_button.disabled = false
		back_button.disabled = false
		for card in cards:
			card.disabled = false
		play_button.grab_focus()
		push_error("Could not change selection scene. Error: %s" % error)
