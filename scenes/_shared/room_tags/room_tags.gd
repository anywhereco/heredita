## Era and tag inputs, shared between room creation and the in-game room details
class_name RoomTagPicker
extends VBoxContainer

var _year: Variant = null  # int, or null to not suggest an era
var _eras: Array = []
var _initial_tags: Array[String] = []  # to be selected once the default tags have loaded

@onready var era_input: LineEdit = $Era
@onready var tags_button: Button = $TagsButton
@onready var popup: PopupPanel = $TagsPopup
@onready var default_tags: HFlowContainer = $TagsPopup/Content/DefaultTags
@onready var custom_input: LineEdit = $TagsPopup/Content/CustomTags
@onready var custom_preview: HFlowContainer = $TagsPopup/Content/CustomPreview


func _ready() -> void:
	custom_input.text_changed.connect(_update_custom.unbind(1))
	tags_button.pressed.connect(_open_popup)
	# The same background as the game's other popups
	popup.add_theme_stylebox_override("panel", get_theme_stylebox("panel", "TooltipPanel"))
	_update_era()
	_load_config()


## The in-game year, which decides the automatic era. Pass null to leave the era unnamed
func set_year(year: Variant) -> void:
	_year = year
	_update_era()


## Fills in the current values of an existing room
func set_values(tags: Array[String], custom: Array[String], era: String) -> void:
	_initial_tags = tags
	for button: Button in default_tags.get_children():
		button.button_pressed = button.text in tags
	custom_input.text = ", ".join(custom)
	era_input.text = era
	_update_custom()


func _load_config() -> void:
	var result := await HTTP.request(Statics.HEREDITA_URL, "rooms/tags")
	if not is_inside_tree():
		return
	# Tags are optional, so on failure the room can still be made with custom ones
	if result.is_err() or result.val() is not Dictionary:
		return
	var config: Dictionary = result.val()
	var tags := TagChip.parse_tag_list(config.get("tags"))
	for tag: String in tags:
		var button := TagChip.of(tag, TagChip.Kind.DEFAULT, true, tags[tag])
		button.button_pressed = tag in _initial_tags
		button.toggled.connect(_update_count.unbind(1))
		default_tags.add_child(button)
	var eras_raw: Variant = config.get("eras")
	if eras_raw is Array:
		_eras = eras_raw
	_update_era()
	_update_count()


## Opens beside the button like a submenu, kept inside the window
func _open_popup() -> void:
	var button_rect := Rect2(tags_button.get_screen_position(), tags_button.size)
	popup.popup(Rect2i(Vector2i(button_rect.position), Vector2i.ZERO))
	# The tags only know how many rows they need once they've been laid out at their final width
	await get_tree().process_frame
	if not is_inside_tree() or not popup.visible:
		return
	popup.reset_size()
	var bounds := get_viewport_rect().size
	var pos := Vector2(button_rect.end.x + 8, button_rect.get_center().y - popup.size.y / 2.0)
	popup.position = Vector2i(pos.clamp(Vector2.ZERO, (bounds - Vector2(popup.size)).max(Vector2.ZERO)))


func _update_custom() -> void:
	for chip: Node in custom_preview.get_children():
		custom_preview.remove_child(chip)
		chip.queue_free()
	for tag: String in custom_tags():
		custom_preview.add_child(TagChip.of(tag, TagChip.Kind.CUSTOM))
	_update_count()
	popup.reset_size.call_deferred()


## Shows how many tags are set, since the popup hides them
func _update_count() -> void:
	var count := selected_tags().size() + custom_tags().size()
	tags_button.text = tr("roomcreate/tags")
	if count:
		tags_button.text += " (%d)" % count


## The era the room will get if it isn't overridden. Mirrors era_for_year() on the API server
func _auto_era() -> String:
	var era_name := ""
	if _year == null:
		return era_name
	for era: Dictionary in _eras:
		if era.get("start") == null or _year >= int(era["start"] as float):
			era_name = era["name"]
	return era_name


func _update_era() -> void:
	var auto := _auto_era()
	if auto:
		era_input.placeholder_text = tr("roomcreate/era.auto") % auto
	else:
		era_input.placeholder_text = tr("roomcreate/era.placeholder")


func selected_tags() -> Array[String]:
	# If the list never loaded, keep what the room already had
	if default_tags.get_child_count() == 0:
		return _initial_tags.duplicate()
	var selected: Array[String] = []
	for button: Button in default_tags.get_children():
		if button.button_pressed:
			selected.append(button.text)
	return selected


func custom_tags() -> Array[String]:
	return Room.clean_tags(Array(custom_input.text.split(",", false)), Room.MAX_CUSTOM_TAGS)


func era_override() -> String:
	return era_input.text.strip_edges()
