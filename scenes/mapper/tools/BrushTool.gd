class_name BrushTool
extends Resource

const INVALID_POS := Vector2i(-2147483648, -2147483648)

var size: int = 1
var shape: BrushShapeMap = BrushShapeMap.new()
var is_painting: bool = false
var paint_color: ReactiveColor = ReactiveColor.new(Color.WHITE)
var target_color: ReactiveColor = ReactiveColor.new(Color.WHITE)
var is_targeted: ReactiveBool = ReactiveBool.new(true)
var _last_sent_pos := INVALID_POS
var _last_painted_pos := INVALID_POS


func _init() -> void:
	pass


static func can_paint_water() -> bool:
	var player := State.player
	return player != null and player.privileged()


func _can_paint(paint: Color, target: Color) -> bool:
	return (paint.a == 1.0 and (not is_targeted.value or target.a == 1.0)) or can_paint_water()


func _map_ready() -> void:
	UIRoot._instance.brush_ui.size_controller.brush_size.value_changed.connect(
		_brush_size_changed.unbind(1)
	)
	_brush_size_changed()
	target_color = UIRoot._instance.brush_ui.target_picker.color
	target_color.value_changed.connect(func(_color: ReactiveColor) -> void: _update_brush())
	paint_color = UIRoot._instance.brush_ui.paint_picker.color
	paint_color.value_changed.connect(func(_color: ReactiveColor) -> void: _update_brush())
	paint_color.value = Color()  #black feels more sensible as a default for paint
	target_color.value = Map._instance.default_target_color
	UIRoot._instance.brush_ui.untargeted_checkbox.toggled.connect(
		func(toggled: bool) -> void: is_targeted.value = not toggled
	)
	is_targeted.value_changed.connect(
		func(targeted: ReactiveBool) -> void:
			_update_brush()
			UIRoot._instance.brush_ui.untargeted_checkbox.button_pressed = not targeted.value
			if not targeted.value:
				UIRoot._instance.brush_ui.target_picker.modulate = Color(1, 1, 1, .5)
			else:
				UIRoot._instance.brush_ui.target_picker.modulate = Color(1, 1, 1, 1)
	)


func brush_events(event: InputEvent) -> void:
	if event.is_action_pressed("pick_paint"):
		var color := Map._instance.get_pixel_at(Map._instance.map_pos.value)
		if color.a == 1 or (color.a == 0 and can_paint_water()):
			UIRoot._instance.brush_ui.paint_picker.color.value = color
	if event.is_action_pressed("pick_target"):
		var color := Map._instance.get_pixel_at(Map._instance.map_pos.value)
		if color.a == 1 or (color.a == 0 and can_paint_water()):
			UIRoot._instance.brush_ui.target_picker.color.value = color
			is_targeted.value = true
	if event.is_action_pressed("switch_targeting_status"):
		is_targeted.value = not is_targeted.value

	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		is_painting = true
		_last_sent_pos = INVALID_POS
		_last_painted_pos = INVALID_POS
	if (
		event is InputEventMouseButton
		and not event.pressed
		and event.button_index == MOUSE_BUTTON_LEFT
	):
		is_painting = false


static func _quantize_color(color: Color) -> Color:
	return Color.from_rgba8(
		clampi(color.r8, 0, 255),
		clampi(color.g8, 0, 255),
		clampi(color.b8, 0, 255),
		clampi(color.a8, 0, 255)
	)


func brush_action(
	brush_size: int, paint: Color, target: Color, offset: Vector2 = Vector2.INF
) -> void:
	if not _can_paint(paint, target):
		return
	var q_paint := _quantize_color(paint)
	var q_target := _quantize_color(target)
	if Map._instance.pending_resync.value:
		Map._instance.queued_changes.append(
			{
				"type": "brush",
				"size": float(brush_size),
				"paint_color": [q_paint.r, q_paint.g, q_paint.b, q_paint.a],
				"target_color": [q_target.r, q_target.g, q_target.b, q_target.a],
				"targeted": is_targeted.value,
				"pos": [offset.x, offset.y] if offset.is_finite() else [floorf(Map._instance.map_pos.value.x), floorf(Map._instance.map_pos.value.y)]
			}
		)
		return
	if offset.is_finite():
		Map._instance.set_pixels_at_maybe_targeted(
			shape.get_vec2s(brush_size), q_paint, q_target, is_targeted.value, offset
		)
	else:
		Map._instance.set_pixels_at_map_pos_targeted(
			shape.get_vec2s(brush_size), q_paint, q_target, is_targeted.value
		)


func _brush_size_changed() -> void:
	size = UIRoot._instance.brush_ui.size_controller.brush_size.value
	_update_brush()


func _update_brush() -> void:
	var mod: Color = paint_color.value * (Settings.getv("map_brightness") as float)
	if paint_color.value.a == 0.0:
		# Transparency has no visible color of its own; preview it using the water color.
		mod = Map._instance.water.modulate
	mod.a = 0.5
	if not _can_paint(paint_color.value, target_color.value):
		mod.a = 0.0
	Map._instance.update_brush_preview_material(
		size, shape.get_as_image(size), _quantize_color(target_color.value), is_targeted.value, mod
	)
	_last_painted_pos = INVALID_POS
	_last_sent_pos = INVALID_POS


func _send_brush_update(pos: Vector2) -> void:
	State.client.send_binary(
		ISUtil.BinaryEvents.BRUSH_UPDATE,
		0,
		ISUtil.encode_brush_update(
			pos, size, paint_color.value, target_color.value, is_targeted.value
		)
	)


func _process(_delta: float) -> void:
	if is_painting:
		if (
			MapperRoot._instance.tool.value != MapperRoot.Tool.BRUSH
			or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		):
			is_painting = false
			return
		if Map._instance.pending_resync.value or not _can_paint(paint_color.value, target_color.value):
			return
		var cur_pos := Vector2i(Map._instance.map_pos.value.floor())
		if cur_pos != _last_painted_pos:
			_last_painted_pos = cur_pos
			brush_action(size, paint_color.value, target_color.value, Vector2(cur_pos))
		if State.client:
			if cur_pos != _last_sent_pos:
				_last_sent_pos = cur_pos
				_send_brush_update(cur_pos)
