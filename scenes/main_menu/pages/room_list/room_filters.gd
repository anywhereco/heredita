## Sort and tag filter controls for the room list. The API server does the actual work.
class_name RoomFilters
extends HBoxContainer

signal changed
signal descriptions_loaded

const TYPING_DELAY := 0.5  # so that typing doesn't send a request for every letter

const SORTS: Array[Dictionary] = [
	{"key": "", "label": "roomlist/sort.default"},
	{"key": "players", "label": "roomlist/sort.players"},
	{"key": "year", "label": "roomlist/sort.year"},
	# TODO: add {"key": "friends", "label": "roomlist/sort.friends"} once friends can be
	# added in-game. The API server already supports sorting by it.
]

# static, so that choices survive going back to the menu
static var _sort := ""
static var _descending := true
static var _tags: Array[String] = []
static var _other_tags := ""
static var _available_tags: Dictionary[String, String] = {}

var _sort_button := OptionButton.new()
var _order_button := Button.new()
var _filter_button := Button.new()
var _popup := PopupPanel.new()
var _chips := HFlowContainer.new()
var _other_input := LineEdit.new()
var _typing_timer := Timer.new()


func _ready() -> void:
	for sort: Dictionary in SORTS:
		_sort_button.add_item(sort["label"] as String)
		if sort["key"] == _sort:
			_sort_button.select(_sort_button.item_count - 1)
	_sort_button.item_selected.connect(_sort_selected)
	add_child(_sort_button)

	_order_button.pressed.connect(_toggle_order)
	add_child(_order_button)

	_filter_button.pressed.connect(_open_popup)
	add_child(_filter_button)

	var content := VBoxContainer.new()
	content.custom_minimum_size.x = 280
	content.add_theme_constant_override("separation", 8)
	content.add_child(_chips)
	_other_input.placeholder_text = "roomlist/filter.other"
	_other_input.text = _other_tags
	_other_input.text_changed.connect(_other_changed)
	content.add_child(_other_input)
	_popup.add_child(content)
	# The same background as the game's other popups
	_popup.add_theme_stylebox_override("panel", get_theme_stylebox("panel", "TooltipPanel"))
	add_child(_popup)

	_typing_timer.one_shot = true
	_typing_timer.wait_time = TYPING_DELAY
	_typing_timer.timeout.connect(_emit_changed)
	add_child(_typing_timer)

	_update_buttons()
	_load_tags()


## Query parameters for the room list request
func query() -> Dictionary[String, Variant]:
	var params: Dictionary[String, Variant] = {}
	if _sort:
		params["sort"] = _sort
		params["order"] = "desc" if _descending else "asc"
	var tags := _all_tags()
	if tags:
		params["tags"] = ",".join(tags)
	return params


func is_filtering() -> bool:
	return not _all_tags().is_empty()


func tag_description(tag: String) -> String:
	return _available_tags[tag] if _available_tags.has(tag) else ""


func _all_tags() -> Array[String]:
	var tags := _tags.duplicate()
	for tag: String in _other_tags.split(",", false):
		if tag.strip_edges():
			tags.append(tag.strip_edges())
	return tags


func _load_tags() -> void:
	var result := await HTTP.request(Statics.HEREDITA_URL, "rooms/tags")
	if not is_inside_tree():
		return
	if result.is_err() or result.val() is not Dictionary:
		return
	var config: Dictionary = result.val()
	if config.get("tags") is not Array:
		return
	_available_tags = TagChip.parse_tag_list(config.get("tags"))
	descriptions_loaded.emit()
	# forget selections that the server no longer offers, as they'd have no chip to unselect
	_tags.assign(_tags.filter(func(tag: String) -> bool: return _available_tags.has(tag)))
	for tag: String in _available_tags:
		var chip := TagChip.of(tag, TagChip.Kind.DEFAULT, true, _available_tags[tag])
		chip.button_pressed = tag in _tags
		chip.toggled.connect(_tag_toggled.bind(tag))
		_chips.add_child(chip)
	_update_buttons()


func _sort_selected(index: int) -> void:
	_sort = SORTS[index]["key"]
	_emit_changed()


func _toggle_order() -> void:
	_descending = not _descending
	_emit_changed()


func _tag_toggled(on: bool, tag: String) -> void:
	if on:
		_tags.append(tag)
	else:
		_tags.erase(tag)
	_emit_changed()


func _other_changed(text: String) -> void:
	_other_tags = text
	_update_buttons()
	_typing_timer.start()


func _emit_changed() -> void:
	_update_buttons()
	changed.emit()


func _update_buttons() -> void:
	_order_button.text = "roomlist/sort.descending" if _descending else "roomlist/sort.ascending"
	_order_button.visible = not _sort.is_empty()
	_filter_button.text = tr("roomlist/filter")
	var count := _all_tags().size()
	if count:
		_filter_button.text += " (%d)" % count


func _open_popup() -> void:
	var button_rect := Rect2(_filter_button.get_screen_position(), _filter_button.size)
	_popup.popup(Rect2i(Vector2i(button_rect.position), Vector2i.ZERO))
	# The chips only know how many rows they need once laid out at their final width
	await get_tree().process_frame
	if not is_inside_tree() or not _popup.visible:
		return
	_popup.reset_size()
	var bounds := get_viewport_rect().size
	var pos := Vector2(button_rect.end.x - _popup.size.x, button_rect.end.y + 6)
	_popup.position = Vector2i(pos.clamp(Vector2.ZERO, (bounds - Vector2(_popup.size)).max(Vector2.ZERO)))
