extends Control

# ---------------------------------------------------------------------------
# Options modal, shared by the Title screen and the Pause menu.
#
# Values belong to the persistent autoloads: GameAudio (Music/SFX), GameLocale
# (language) and GameInput (Controls submenu). This modal edits them live,
# shows the current values and saves each owner's file once when it closes,
# never on every slider tick. The owner of this modal (TitleScreen or
# PauseMenu) disables its own buttons while it is open and restores focus on
# `closed`.
#
# CONTROLLER/KEYBOARD
# Up/Down move through Music, SFX, Language, Controls and Back (wrapping);
# Left/Right change a focused slider or cycle the language; Confirm opens the
# Controls submenu; Back/Escape closes the topmost layer only.
# ---------------------------------------------------------------------------

signal closed

const CONTROLS_MENU := preload("res://scripts/ui/menus/controls_menu.gd")

@onready var music_slider: HSlider = %MusicSlider
@onready var sfx_slider: HSlider = %SfxSlider
@onready var music_value: Label = %MusicValue
@onready var sfx_value: Label = %SfxValue
@onready var language_selector: OptionButton = %LanguageSelector
@onready var controls_button: Button = %ControlsButton
@onready var back_button: Button = %BackButton

var controls_menu: Control
var prompt_bar: PromptBar
# Locale codes in language_selector item order ("auto" first).
var language_codes: PackedStringArray = PackedStringArray()


func _ready() -> void:
	music_slider.value_changed.connect(_change_music)
	sfx_slider.value_changed.connect(_change_sfx)
	back_button.pressed.connect(close)
	controls_button.pressed.connect(_open_controls)
	language_selector.item_selected.connect(_on_language_selected)
	language_selector.gui_input.connect(_cycle_language)
	# A short preview on release makes SFX changes audible without flooding
	# playback while dragging. Keyboard adjustments preview one throttled blip.
	sfx_slider.drag_ended.connect(_preview_sfx)
	sfx_slider.gui_input.connect(_sfx_key_input)
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PROMPT_BACK, LocText.mark("Back")]])
	back_button.get_parent().add_child(prompt_bar)
	controls_menu = CONTROLS_MENU.new()
	controls_menu.name = "ControlsMenu"
	add_child(controls_menu)
	controls_menu.connect(&"closed", _on_controls_closed)
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func present() -> void:
	# Synchronize without emitting value_changed: merely opening Options must
	# never overwrite settings or produce an unwanted sound.
	music_slider.set_value_no_signal(GameAudio.music_volume * 100.0)
	sfx_slider.set_value_no_signal(GameAudio.sfx_volume * 100.0)
	_update_labels()
	_fill_languages()
	show()
	# Left/Right neighbours point at the control itself: sliders and the
	# language list consume Left/Right first, and focus can never slide out
	# of the modal sideways.
	MenuFocus.link_vertical([music_slider, sfx_slider, language_selector, controls_button, back_button])
	music_slider.grab_focus()


func is_submenu_open() -> bool:
	return controls_menu != null and controls_menu.visible


func _input(event: InputEvent) -> void:
	# The Controls submenu (a child) handles its own Back first.
	if visible and not is_submenu_open() and event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		close()


func _change_music(value: float) -> void:
	GameAudio.music_volume = value / 100.0
	_update_labels()


func _change_sfx(value: float) -> void:
	GameAudio.sfx_volume = value / 100.0
	_update_labels()


func _update_labels() -> void:
	music_value.text = LocText.tr_format("{value}%", {"value": roundi(music_slider.value)})
	sfx_value.text = LocText.tr_format("{value}%", {"value": roundi(sfx_slider.value)})


func _preview_sfx(changed: bool) -> void:
	if changed:
		GameAudio.play_sfx(&"ui_select")


func _sfx_key_input(event: InputEvent) -> void:
	if event.is_action_released("ui_left") or event.is_action_released("ui_right"):
		GameAudio.play_sfx(&"ui_select")


# -------------------------------------------------------------- language --

func _fill_languages() -> void:
	# Real catalogs are selectable; planned languages remain visible TODOs.
	# The developer pseudo locale never appears in this player-facing list.
	language_codes = PackedStringArray()
	language_selector.clear()
	for row: Dictionary in GameLocale.get_language_choices():
		language_codes.append(String(row.locale))
		var index := language_selector.item_count
		language_selector.add_item(String(row.label))
		language_selector.set_item_disabled(index, not bool(row.enabled))
		language_selector.set_item_tooltip(index, String(row.tooltip))
	var current: String = GameLocale.choice
	language_selector.select(maxi(0, language_codes.find(current)))


func _on_language_selected(index: int) -> void:
	if index < 0 or index >= language_codes.size():
		return
	if language_selector.is_item_disabled(index):
		return
	GameAudio.play_sfx(&"ui_select")
	GameLocale.set_choice(language_codes[index])


func _cycle_language(event: InputEvent) -> void:
	if not language_selector.has_focus() or language_selector.item_count == 0:
		return
	var step := 0
	if event.is_action_pressed(&"ui_left", true):
		step = -1
	elif event.is_action_pressed(&"ui_right", true):
		step = 1
	if step == 0:
		return
	language_selector.accept_event()
	# D-pad/left-stick horizontal navigation cycles only available choices.
	# Disabled TODO rows cannot trap focus, apply an unavailable language or
	# be saved accidentally. Popup navigation also skips disabled items.
	var next := language_selector.selected
	for attempt in range(language_selector.item_count):
		next = wrapi(next + step, 0, language_selector.item_count)
		if not language_selector.is_item_disabled(next):
			language_selector.select(next)
			_on_language_selected(next)
			break


func _on_locale_changed(_locale: String) -> void:
	# Static captions refresh automatically; re-render the dynamic ones.
	_update_labels()
	if visible:
		var focused := language_selector.has_focus()
		_fill_languages()
		if focused:
			language_selector.grab_focus()


# -------------------------------------------------------------- controls --

func _open_controls() -> void:
	GameAudio.play_sfx(&"ui_select")
	MenuFocus.set_branch_focus($Center, false)
	controls_menu.call(&"present")


func _on_controls_closed() -> void:
	MenuFocus.set_branch_focus($Center, true)
	if visible:
		controls_button.grab_focus()


func close() -> void:
	if not visible:
		return
	if is_submenu_open():
		controls_menu.call(&"close")
	GameAudio.save_audio_settings()
	GameLocale.save_settings()
	GameAudio.play_sfx(&"ui_back")
	hide()
	closed.emit()
