extends Control

# Values belong to the persistent GameAudio autoload. This modal edits them
# live, displays percentages and saves on close instead of writing a file on
# every mouse movement. TitleScreen owns focus restoration and background UI.
signal closed

@onready var music_slider: HSlider = %MusicSlider
@onready var sfx_slider: HSlider = %SfxSlider
@onready var music_value: Label = %MusicValue
@onready var sfx_value: Label = %SfxValue
@onready var back_button: Button = %BackButton


func _ready() -> void:
	music_slider.value_changed.connect(_change_music)
	sfx_slider.value_changed.connect(_change_sfx)
	back_button.pressed.connect(close)
	# A short preview on release makes SFX changes audible without flooding
	# playback while dragging. Keyboard adjustments preview one throttled blip.
	sfx_slider.drag_ended.connect(_preview_sfx)
	sfx_slider.gui_input.connect(_sfx_key_input)
	GameAudio.connect_ui_sounds(self)


func present() -> void:
	# Synchronize without emitting value_changed: merely opening Options must
	# never overwrite settings or produce an unwanted sound.
	music_slider.set_value_no_signal(GameAudio.music_volume * 100.0)
	sfx_slider.set_value_no_signal(GameAudio.sfx_volume * 100.0)
	_update_labels()
	show()
	music_slider.grab_focus()


func _input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		close()


func _change_music(value: float) -> void:
	GameAudio.music_volume = value / 100.0
	_update_labels()


func _change_sfx(value: float) -> void:
	GameAudio.sfx_volume = value / 100.0
	_update_labels()


func _update_labels() -> void:
	music_value.text = "%d%%" % roundi(music_slider.value)
	sfx_value.text = "%d%%" % roundi(sfx_slider.value)


func _preview_sfx(changed: bool) -> void:
	if changed:
		GameAudio.play_sfx(&"ui_select")


func _sfx_key_input(event: InputEvent) -> void:
	if event.is_action_released("ui_left") or event.is_action_released("ui_right"):
		GameAudio.play_sfx(&"ui_select")


func close() -> void:
	if not visible:
		return
	GameAudio.save_audio_settings()
	GameAudio.play_sfx(&"ui_back")
	hide()
	closed.emit()
