## A tag, styled after galaxy.click's: a small chip with a coloured bar on the left.
## Custom tags get a dashed bar. Set `toggle_mode` for a selectable chip, else it's just a label.
class_name TagChip
extends Button

enum Kind { DEFAULT, CUSTOM, ERA }

const COLORS: Dictionary[Kind, Color] = {
	Kind.DEFAULT: Color(0.45, 0.66, 1.0),
	Kind.CUSTOM: Color(0.76, 0.56, 1.0),
	Kind.ERA: Color(1.0, 0.73, 0.3),
}
const BAR_WIDTH := 3.0
const DASH_LENGTH := 4.0

var kind := Kind.DEFAULT


static func of(
	tag: String, tag_kind: Kind, selectable: bool = false, description: String = ""
) -> TagChip:
	var chip := TagChip.new()
	chip.text = tag
	chip.kind = tag_kind
	chip.toggle_mode = selectable
	# Tags are user input or come from the API, neither of which are translation keys
	chip.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	chip.focus_mode = Control.FOCUS_NONE
	chip.set_description(description)
	return chip


## Reads `[{"name": ..., "description": ...}]` from the API into an ordered `{name: description}` map
static func parse_tag_list(raw: Variant) -> Dictionary[String, String]:
	var tags: Dictionary[String, String] = {}
	if raw is not Array:
		return tags
	for item: Variant in raw:
		if item is not Dictionary:
			continue
		var entry: Dictionary = item
		var tag_name: Variant = entry.get("name")
		if tag_name is not String or (tag_name as String).is_empty():
			continue
		var desc_raw: Variant = entry.get("description")
		tags[tag_name as String] = desc_raw as String if desc_raw is String else ""
	return tags


func set_description(description: String) -> void:
	tooltip_text = description
	if not toggle_mode:
		# Non-selectable chips need MOUSE_FILTER_PASS so hover tooltips still trigger
		mouse_filter = (
			Control.MOUSE_FILTER_IGNORE if description.is_empty() else Control.MOUSE_FILTER_PASS
		)


func _ready() -> void:
	add_theme_font_size_override("font_size", 14 if toggle_mode else 12)
	# Unselected chips are dimmed, so it's clear which ones are on
	var off := toggle_mode
	var normal := _box(Color(1, 1, 1, 0.04 if off else 0.09))
	var hover := _box(Color(1, 1, 1, 0.1))
	var on := _box(Color(COLORS[kind], 0.35))
	add_theme_stylebox_override("normal", normal)
	add_theme_stylebox_override("hover", hover)
	add_theme_stylebox_override("pressed", on)
	add_theme_stylebox_override("hover_pressed", on)
	add_theme_color_override("font_color", Color(1, 1, 1, 0.6 if off else 0.85))
	add_theme_color_override("font_hover_color", Color(1, 1, 1, 0.85))
	add_theme_color_override("font_pressed_color", Color.WHITE)
	add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	toggled.connect(queue_redraw.unbind(1))


func _box(background: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = background
	box.set_corner_radius_all(3)
	box.content_margin_left = BAR_WIDTH + 6
	box.content_margin_right = 7
	box.content_margin_top = 1
	box.content_margin_bottom = 1
	return box


func _draw() -> void:
	var color := COLORS[kind]
	if toggle_mode and not button_pressed:
		color.a = 0.45
	if kind != Kind.CUSTOM:
		draw_rect(Rect2(0, 0, BAR_WIDTH, size.y), color)
		return
	var y := 1.0
	while y < size.y:
		draw_rect(Rect2(0, y, BAR_WIDTH, minf(DASH_LENGTH, size.y - y)), color)
		y += DASH_LENGTH + 2
