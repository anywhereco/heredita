class_name Map
extends Node3D

static var _instance: Map

@export_range(1.0 / 20, 1, 1.0 / 20, "suffix:units/px") var pixel_size: float = 1.0 / 10
var hwrap: bool = true
var vwrap: bool = false
var created_with: String = ""
var hmp_extras: Dictionary = {}

@onready var player_camera: Camera3D = $"../LocalPlayer/CameraPivot/CameraArm/PlayerCamera"
@onready var water: Sprite3D = $"../Water"

@onready var chunk_container_node: Node3D = $MapChunks
@onready var preview_plane: Sprite3D = $PreviewPlane
@onready var map_markings: MapMarkings = $MapMarkings
@onready var map_text: MapText = $MapText
@onready var map_overlays: MapOverlays = $MapOverlays

var default_target_color: Color = Color(1, 1, 1)

var calendar: Calendar = MapData.DEFAULT_CALENDAR.dupe()

var chunk_creation_mutexes: Array[Mutex] = []
## Array[Array[Sprite3D]], x,y/z order
var chunks: Array[Array] = []
## Array[Array[Image]], x,y/z order
var chunk_images: Array[Array] = []

const DEFAULT_MAP_PATH := "uid://do2qcumlvx0lo"

var original_map: Image = null
var original_map_size: Vector2
var original_map_size_exclusive: Vector2

var map_world_bounds: Rect2

var map_pos: ReactiveVector2 = ReactiveVector2.new(Vector2.INF)

var brush_shape_map: BrushShapeMap = BrushShapeMap.new()
var brush_preview_material: ShaderMaterial
var brush_preview_mask_texture: ImageTexture
var brush_preview_fallback_texture: ImageTexture
var _brush_preview_mask_size := -1
var _brush_preview_chunk_origin := Vector2i(-999999, -999999)

var _dirty_chunks: Dictionary = {}
var _last_mouse_pos := Vector2(-1, -1)
var _last_camera_pos := Vector3(-INF, -INF, -INF)
var _last_camera_rot := Vector2(-INF, -INF)

var loaded := false

var pending_resync := ReactiveBool.new(false)

var queued_changes: Array[Dictionary] = []
var pending_markings: Array[Dictionary] = []
var pending_texts := MapTextData.new()
var pending_overlays := MapOverlayData.new()
var _data_pending_init := false


func is_in_bounding_box(test_point: Vector2, min_corner: Vector2, max_corner: Vector2) -> bool:
	return (
		test_point.x >= min_corner.x
		and test_point.x <= max_corner.x
		and test_point.y >= min_corner.y
		and test_point.y <= max_corner.y
	)


func world_space_to_map_space(world_pos: Vector2) -> Vector2:
	world_pos *= 1 / pixel_size
	world_pos += (original_map_size / 2)
	return world_pos


func map_space_to_world_space(_map_pos: Vector2) -> Vector2:
	_map_pos -= (original_map_size / 2)
	_map_pos *= pixel_size
	return _map_pos


func get_chunk_grid_coords(pos: Vector2) -> Vector2i:
	@warning_ignore("narrowing_conversion")
	return Vector2i(
		floorf(pos.x / Statics.CHUNK_SIZE_FLOAT), floorf(pos.y / Statics.CHUNK_SIZE_FLOAT)
	)


func get_chunk_relative_coords(pos: Vector2) -> Vector2:
	return Vector2(
		fposmod(pos.x, Statics.CHUNK_SIZE_FLOAT), fposmod(pos.y, Statics.CHUNK_SIZE_FLOAT)
	)


## If a position is invalid, returns Color(-1, -1, -1, -1).
func get_pixel_at(pos: Vector2) -> Color:
	pos = pos.floor()
	if not is_in_bounding_box(pos, Vector2.ZERO, original_map_size_exclusive):
		return Color(-1, -1, -1, -1)
	var chunk_coords := get_chunk_grid_coords(pos)
	var chunk: Image = chunk_images[chunk_coords.x][chunk_coords.y]
	return chunk.get_pixelv(Vector2i(get_chunk_relative_coords(pos)))


#func get_pixels_at(rect: Rect2i) -> Image:
#if not Rect2i(Vector2i.ZERO, original_map_size).encloses(rect):
#return
#rect.
#var chunk_coords := get_chunk_grid_coords(pos)
#var chunk: Image = chunks[chunk_coords.x][chunk_coords.y].texture.get_image()
#return chunk.get_pixelv(Vector2i(get_chunk_relative_coords(pos)))


func set_pixel_at(pos: Vector2, color: Color) -> bool:
	pos = pos.floor()
	if not is_in_bounding_box(pos, Vector2.ZERO, original_map_size_exclusive):
		return false
	var px := int(pos.x)
	var py := int(pos.y)
	@warning_ignore("integer_division")
	var cx := px / Statics.CHUNK_SIZE
	@warning_ignore("integer_division")
	var cy := py / Statics.CHUNK_SIZE
	chunk_images[cx][cy].set_pixel(px % Statics.CHUNK_SIZE, py % Statics.CHUNK_SIZE, color)
	_dirty_chunks[Vector2i(cx, cy)] = true
	return true


func set_pixels_at(
	positions: PackedVector2Array, color: Color, offset: Vector2 = Vector2.ZERO
) -> void:
	offset = offset.floor()
	var cs := Statics.CHUNK_SIZE
	for pos in positions:
		pos += offset
		if not is_in_bounding_box(pos, Vector2.ZERO, original_map_size_exclusive):
			continue
		var px := int(pos.x)
		var py := int(pos.y)
		@warning_ignore("integer_division")
		var cx := px / Statics.CHUNK_SIZE
		@warning_ignore("integer_division")
		var cy := py / Statics.CHUNK_SIZE
		chunk_images[cx][cy].set_pixel(px % cs, py % cs, color)
		_dirty_chunks[Vector2i(cx, cy)] = true


func set_pixels_at_targeted(
	positions: PackedVector2Array, color: Color, target: Color, offset: Vector2 = Vector2.ZERO
) -> void:
	for pos in positions:
		pos += offset
		if not is_in_bounding_box(pos, Vector2.ZERO, original_map_size_exclusive):
			continue
		var px := int(pos.x)
		var py := int(pos.y)
		@warning_ignore("integer_division")
		var cx := px / Statics.CHUNK_SIZE
		@warning_ignore("integer_division")
		var cy := py / Statics.CHUNK_SIZE
		var chunk: Image = chunk_images[cx][cy]
		var lx := px % Statics.CHUNK_SIZE
		var ly := py % Statics.CHUNK_SIZE
		var current := chunk.get_pixel(lx, ly)
		if (target.a == 0.0 and current.a == 0.0) or current.is_equal_approx(target):
			chunk.set_pixel(lx, ly, color)
			_dirty_chunks[Vector2i(cx, cy)] = true


func set_pixels_at_land(
	positions: PackedVector2Array, color: Color, offset: Vector2 = Vector2.ZERO
) -> void:
	for pos in positions:
		pos += offset
		if not is_in_bounding_box(pos, Vector2.ZERO, original_map_size_exclusive):
			continue
		var px := int(pos.x)
		var py := int(pos.y)
		@warning_ignore("integer_division")
		var cx := px / Statics.CHUNK_SIZE
		@warning_ignore("integer_division")
		var cy := py / Statics.CHUNK_SIZE
		var chunk: Image = chunk_images[cx][cy]
		var lx := px % Statics.CHUNK_SIZE
		var ly := py % Statics.CHUNK_SIZE
		if chunk.get_pixel(lx, ly).a > 0:
			chunk.set_pixel(lx, ly, color)
			_dirty_chunks[Vector2i(cx, cy)] = true


func set_pixels_at_maybe_targeted(
	positions: PackedVector2Array,
	color: Color,
	target: Color,
	targeted: bool,
	offset: Vector2 = Vector2.ZERO
) -> void:
	if targeted:
		set_pixels_at_targeted(positions, color, target, offset)
	else:
		set_pixels_at_land(positions, color, offset)


func set_pixels_at_map_pos_targeted(
	positions: PackedVector2Array, color: Color, target: Color, targeted: bool = true
) -> void:
	set_pixels_at_maybe_targeted(
		positions, color, target, targeted, Vector2(Vector2i(map_pos.value.floor()))
	)


func get_map_as_image() -> Image:
	@warning_ignore("narrowing_conversion")
	var map_image: Image = Image.create_empty(
		original_map_size.x, original_map_size.y, false, Image.FORMAT_RGBA8
	)
	for x in len(chunk_images):
		var chunk_column: Array = chunk_images[x]
		for y in len(chunk_column):
			var chunk: Image = chunk_column[y]
			map_image.blit_rect(
				chunk,
				Rect2i(0, 0, chunk.get_width(), chunk.get_height()),
				Vector2i(x * Statics.CHUNK_SIZE, y * Statics.CHUNK_SIZE)
			)
	return map_image


func get_data() -> MapData:
	var data := MapData.new()
	data.image = get_map_as_image()
	if is_node_ready():
		data.markings = map_markings.serialize_markings()
		data.texts = map_text.data
		data.overlays = map_overlays.global_data
	else:
		data.markings = pending_markings
		data.texts = pending_texts
		data.overlays = pending_overlays
	data.pixel_size = pixel_size
	data.hwrap = hwrap
	data.vwrap = vwrap
	data.created_with = created_with
	data.hmp_extras = hmp_extras.duplicate(true)
	data.calendar = calendar.dupe()
	return data


func set_data(data: MapData) -> void:
	original_map = data.image
	pixel_size = data.pixel_size
	hwrap = data.hwrap
	vwrap = data.vwrap
	created_with = data.created_with
	hmp_extras = data.hmp_extras.duplicate(true)
	original_map_size = original_map.get_size()
	original_map_size_exclusive = original_map_size - Vector2(1, 1)
	calendar = data.calendar.dupe()
	
	if is_node_ready():
		map_markings.set_markings(data.markings)
		map_text.set_texts(data.texts)
		map_overlays.set_globals(data.overlays)
	else:
		pending_markings = data.markings
		pending_texts = data.texts
		pending_overlays = data.overlays
		_data_pending_init = true
	if is_node_ready() and (not State.client.operator or loaded):
		load_from_original()
	if pending_resync.value:
		return


func _init() -> void:
	_instance = self


func load_from_original() -> void:
	reset_chunks()
	var water_size := map_space_to_world_space(Vector2.ZERO).abs() * 2
	water.scale = Vector3(water_size.x, 1.0, water_size.y)
	map_world_bounds = Rect2(
		map_space_to_world_space(Vector2.ZERO), water_size
	)
	map_text.rebuild()
	map_overlays.rebuild()


func reset_chunks() -> void:
	if original_map == null:
		original_map = load(DEFAULT_MAP_PATH) as Image
	_dirty_chunks.clear()
	chunk_creation_mutexes.clear()
	chunks.clear()
	chunk_images.clear()
	_brush_preview_chunk_origin = Vector2i(-999999, -999999)
	if chunk_container_node.get_children().size() > 0:
		for child in chunk_container_node.get_children():
			child.queue_free()
	original_map_size = original_map.get_size()
	original_map_size_exclusive = original_map_size - Vector2(1, 1)
	var row_size := ceili(original_map_size.x / Statics.CHUNK_SIZE)
	var column_size := ceili(original_map_size.y / Statics.CHUNK_SIZE)
	for chunk_row in row_size:
		var chunk_array := []
		var chunk_image_array := []
		chunk_array.resize(column_size)
		chunk_image_array.resize(column_size)
		chunks.append(chunk_array)
		chunk_images.append(chunk_image_array)
		chunk_creation_mutexes.append(Mutex.new())
	var chunk_count := row_size * ceili(original_map_size.y / Statics.CHUNK_SIZE)
	var id := WorkerThreadPool.add_group_task(initialize_chunk.bind(row_size), chunk_count)
	WorkerThreadPool.wait_for_group_task_completion(id)
	add_chunks()
	@warning_ignore("unsafe_call_argument")
	brightness_change(Settings.get_reactive("map_brightness"))
	loaded = true
	_update_brush_preview_shader_map()


func initialize_chunk(index: int, row_size: int) -> void:
	var x_idx := index % row_size
	var y_idx := floori(index / (row_size as float))
	#prints(index, row_size, x_idx, y_idx)
	var x := x_idx * Statics.CHUNK_SIZE
	var y := y_idx * Statics.CHUNK_SIZE
	var chunk_coords := Rect2i(Vector2i(x, y), Vector2i(Statics.CHUNK_SIZE, Statics.CHUNK_SIZE))
	var img := original_map.get_region(chunk_coords)
	#Image.create_empty(Statics.CHUNK_SIZE, Statics.CHUNK_SIZE, false, original_map.get_format())
	#img.blit_rect(original_map, chunk_coords, Vector2i.ZERO)
	var chunk := Sprite3D.new()
	chunk.texture = ImageTexture.create_from_image(img)
	chunk.axis = Vector3.Axis.AXIS_Y
	chunk.double_sided = false
	@warning_ignore("integer_division")
	var center := map_space_to_world_space(
		Vector2(x + (Statics.CHUNK_SIZE / 2), y + (Statics.CHUNK_SIZE / 2))
	)
	chunk.position = Vector3(center.x, 0, center.y)
	chunk.name = "MapChunk%d:%d" % [x_idx, y_idx]
	chunk.pixel_size = pixel_size
	chunk.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	chunk_creation_mutexes[x_idx].lock()
	chunks[x_idx][y_idx] = chunk
	chunk_images[x_idx][y_idx] = img
	chunk_creation_mutexes[x_idx].unlock()


func add_chunks() -> void:
	for row in chunks:
		for chunk: Sprite3D in row:
			chunk_container_node.add_child(chunk)


func _ready() -> void:
	var water_img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	water_img.fill(Color.WHITE)
	water.texture = ImageTexture.create_from_image(water_img)
	Settings.get_reactive("map_brightness").value_changed.connect(brightness_change)
	if not pending_markings.is_empty():
		map_markings.set_markings(pending_markings)
		pending_markings.clear()
	if State.client.operator:
		load_from_original()
	elif _data_pending_init:
		load_from_original()
		_data_pending_init = false
	preview_plane.pixel_size = pixel_size
	if not pending_texts.labels.is_empty():
		map_text.set_texts(pending_texts)
	if not pending_overlays.overlays.is_empty():
		map_overlays.set_globals(pending_overlays)


func brightness_change(brightness: ReactiveFloat) -> void:
	for chunk: Sprite3D in chunk_container_node.get_children():
		chunk.modulate = Color(brightness.value, brightness.value, brightness.value, 1)


func screen_to_world_pos(screen_pos: Vector2) -> Vector2:
	var camera := player_camera if player_camera != null else get_viewport().get_camera_3d()
	if camera == null:
		return -Vector2.INF
	var intersect: Variant = Plane.PLANE_XZ.intersects_ray(
		camera.project_ray_origin(screen_pos), camera.project_ray_normal(screen_pos)
	)
	if intersect is not Vector3:
		return -Vector2.INF
	@warning_ignore("unsafe_call_argument")
	return Vector2(intersect.x, intersect.z)


func screen_to_map_pos(screen_pos: Vector2) -> Vector2:
	var world_pos := screen_to_world_pos(screen_pos)
	if not world_pos.is_finite():
		return Vector2.INF
	return world_space_to_map_space(world_pos)


func update_map_pos() -> void:
	var new_pos := screen_to_map_pos(get_viewport().get_mouse_position())
	if not new_pos.is_finite():
		return
	var prev_pos := map_pos.value
	if not is_in_bounding_box(
		new_pos, Vector2(-30, -30), original_map_size + Vector2(30, 30)
	):
		return
	map_pos.value = new_pos
	if (
		Vector2i(prev_pos.floor()) != Vector2i(map_pos.value.floor())
		and MapperRoot._instance.tool.value == MapperRoot.Tool.BRUSH
	):
		update_brush_preview()


func update_brush_preview() -> void:
	var clipped := map_space_to_world_space(Vector2i(map_pos.value))
	clipped = clipped + Vector2(pixel_size * 1 / 2, pixel_size * 1 / 2)
	preview_plane.position = Vector3(clipped.x, 0, clipped.y)
	MapperRoot._instance.brush._update_brush()


func update_brush_preview_material(
	brush_size: int, brush_mask: Image, target: Color, targeted: bool, preview_color: Color
) -> void:
	if brush_preview_material == null:
		return
	if _brush_preview_mask_size != brush_size:
		brush_preview_mask_texture.update(brush_mask)
		_brush_preview_mask_size = brush_size
	brush_preview_material.set_shader_parameter("target_color", target)
	brush_preview_material.set_shader_parameter("targeted", targeted)
	brush_preview_material.set_shader_parameter("preview_color", preview_color)
	_update_brush_preview_shader_map()


func _get_brush_preview_pixel_origin() -> Vector2i:
	var float_base_pos: Vector2 = map_pos.value - brush_shape_map.image_pixel_offset
	var base_pos := Vector2i(float_base_pos.floor())
	if float_base_pos.x < -(brush_shape_map.BRUSH_SIZE_MAX - 1):
		base_pos.x += 1
	if float_base_pos.y < -(brush_shape_map.BRUSH_SIZE_MAX - 1):
		base_pos.y += 1
	return base_pos


func _update_brush_preview_shader_map() -> void:
	if brush_preview_material == null:
		return
	if not is_finite(map_pos.value.x) or not is_finite(map_pos.value.y):
		brush_preview_material.set_shader_parameter("preview_enabled", false)
		return

	var pixel_origin := _get_brush_preview_pixel_origin()
	var first_chunk := Vector2i(
		floori(pixel_origin.x / Statics.CHUNK_SIZE_FLOAT),
		floori(pixel_origin.y / Statics.CHUNK_SIZE_FLOAT)
	)
	brush_preview_material.set_shader_parameter("brush_pixel_origin", pixel_origin)
	brush_preview_material.set_shader_parameter("map_size", Vector2i(original_map_size))
	brush_preview_material.set_shader_parameter("preview_enabled", loaded)
	if first_chunk == _brush_preview_chunk_origin:
		return

	_brush_preview_chunk_origin = first_chunk
	brush_preview_material.set_shader_parameter("first_chunk", first_chunk)
	brush_preview_material.set_shader_parameter(
		"map_00", _get_map_chunk_texture(first_chunk.x, first_chunk.y)
	)
	brush_preview_material.set_shader_parameter(
		"map_10", _get_map_chunk_texture(first_chunk.x + 1, first_chunk.y)
	)
	brush_preview_material.set_shader_parameter(
		"map_01", _get_map_chunk_texture(first_chunk.x, first_chunk.y + 1)
	)
	brush_preview_material.set_shader_parameter(
		"map_11", _get_map_chunk_texture(first_chunk.x + 1, first_chunk.y + 1)
	)


func _get_map_chunk_texture(x: int, y: int) -> Texture2D:
	if x < 0 or y < 0 or x >= chunks.size() or y >= chunks[x].size():
		return brush_preview_fallback_texture
	var chunk := chunks[x][y] as Sprite3D
	if chunk == null:
		return brush_preview_fallback_texture
	return chunk.texture


func _setup_brush_preview_shader() -> void:
	if brush_preview_material != null:
		return
	var fallback_image := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	fallback_image.fill(Color.TRANSPARENT)
	brush_preview_fallback_texture = ImageTexture.create_from_image(fallback_image)
	brush_preview_mask_texture = ImageTexture.create_from_image(brush_shape_map.get_as_image(1))
	brush_preview_material = ShaderMaterial.new()
	brush_preview_material.render_priority = 2
	brush_preview_material.shader = load("res://scenes/mapper/map/brush_preview.gdshader") as Shader
	brush_preview_material.set_shader_parameter("map_size", Vector2i(1, 1))
	brush_preview_material.set_shader_parameter("brush_pixel_origin", Vector2i(0, 0))
	brush_preview_material.set_shader_parameter("first_chunk", Vector2i(0, 0))
	brush_preview_material.set_shader_parameter("target_color", Color.WHITE)
	brush_preview_material.set_shader_parameter("preview_color", Color(1, 1, 1, 0.5))
	brush_preview_material.set_shader_parameter("targeted", true)
	brush_preview_material.set_shader_parameter("preview_enabled", false)
	brush_preview_material.set_shader_parameter("brush_mask", brush_preview_mask_texture)
	brush_preview_material.set_shader_parameter("map_00", brush_preview_fallback_texture)
	brush_preview_material.set_shader_parameter("map_10", brush_preview_fallback_texture)
	brush_preview_material.set_shader_parameter("map_01", brush_preview_fallback_texture)
	brush_preview_material.set_shader_parameter("map_11", brush_preview_fallback_texture)
	preview_plane.material_override = brush_preview_material
	preview_plane.texture = brush_preview_mask_texture
	preview_plane.modulate = Color.WHITE


func resync() -> void:
	pending_resync.value = true
	State.client.send("map_resync")


func sync_calendar(details: Dictionary) -> void:
	var updated := Calendar.from_json_safe(details)
	if updated != null:
		calendar = updated


func finish_resync() -> void:
	pending_resync.value = false
	var changes := queued_changes
	queued_changes = []
	for event in changes:
		apply_update(event)


func apply_update(details: Dictionary) -> void:
	var type: String = details["type"]
	if pending_resync.value:
		queued_changes.append(details)
		return
	if type == "brush":
		if (
			not details.has("size")
			or not details.has("paint_color")
			or not details.has("target_color")
			or not details.has("pos")
			or not details.has("targeted")
			or not Verify.is_numeric(details["size"])
			or not Verify.array_is_type(details["paint_color"], TYPE_FLOAT)
			or not Verify.array_is_type(details["target_color"], TYPE_FLOAT)
			or not Verify.array_is_type(details["pos"], TYPE_FLOAT)
			or not typeof(details["targeted"]) == TYPE_BOOL
		):
			return
		@warning_ignore("unsafe_call_argument")
		set_pixels_at_maybe_targeted(
			brush_shape_map.get_vec2s(details["size"]),
			ISUtil.to_color(details["paint_color"]),
			ISUtil.to_color(details["target_color"]),
			details["targeted"],
			ISUtil.to_vec2(details["pos"])
		)
	elif type == "marking":
		map_markings.apply_update(details)
	elif type == "text":
		map_text.apply_update(details)
	elif type == "overlay":
		map_overlays.apply_update(details)


func _process(delta: float) -> void:
	calendar.process(delta)
	var mouse_pos := get_viewport().get_mouse_position()
	var cam := player_camera
	var cam_changed := (
		cam.global_position != _last_camera_pos
		or Vector2(cam.rotation.y, cam.rotation.x) != _last_camera_rot
	)
	if mouse_pos != _last_mouse_pos or cam_changed:
		_last_mouse_pos = mouse_pos
		_last_camera_pos = cam.global_position
		_last_camera_rot = Vector2(cam.rotation.y, cam.rotation.x)
		update_map_pos()
	if MapperRoot._instance.tool.value == MapperRoot.Tool.BRUSH:
		if brush_preview_material == null:
			_setup_brush_preview_shader()
			update_brush_preview()
		preview_plane.visible = true
	else:
		preview_plane.visible = false
	if not _dirty_chunks.is_empty():
		for coord: Vector2i in _dirty_chunks:
			chunks[coord.x][coord.y].texture.update(chunk_images[coord.x][coord.y])
		_dirty_chunks.clear()


func _unhandled_input(event: InputEvent) -> void:
	MapperRoot._instance.process_tool_use(event)
