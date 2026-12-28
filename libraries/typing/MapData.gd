class_name MapData

const DEFAULT_PIXEL_SIZE := 0.1

static var DEFAULT_CALENDAR := Calendar.new(12, 1984): # heh
	set(v):
		assert(false, "This is a constant!")

## This should always be in RGBA8 format, since deserialize expects this to be the case
var image: Image
var map_last_painter := PackedInt32Array()
var map_last_color := PackedInt32Array()
## peer_id -> flattened pixel indices (y * map_width + x) that peer has written
## only populated on the server
var map_player_pixels: Dictionary[int, PackedInt32Array] = {}
var map_width := -1
var markings: Array[Dictionary] = []
var texts := MapTextData.new()
var overlays := MapOverlayData.new()

var calendar: Calendar = DEFAULT_CALENDAR.dupe()

var pixel_size: float = DEFAULT_PIXEL_SIZE 

var hwrap: bool = true
var vwrap: bool = false
var created_with: String = ""
## Opaque extra data from .hmp files (unknown 1.y data.json fields, marking types, extra ZIP files)
## preserved across load -> play -> save round-trips.
var hmp_extras: Dictionary = {}

const PACKAGE_VERSION = 6
const MAX_SERIALIZED_BYTES := 256 * 1024 * 1024
const MAX_IMAGE_SIDE := 16384
const MAX_IMAGE_PIXELS := 32 * 1024 * 1024
const MAX_MARKINGS := 8192

const _MAGIC_FILE_HEADER = 0x70_61_4D_50_4D_03_02_01 # 1, 2, 3, MPMap!

enum FileReadErrors {
	NOT_HEREDITA_MAP,
	CORRUPT_MAP_DATA,
	IO_ERROR,
}

func package() -> Dictionary[String, Variant]:
	if image.get_format() != Image.FORMAT_RGBA8:
		push_warning("MapData has an image which is not an RGBA8! This is required for serialization!")
		image.convert(Image.FORMAT_RGBA8) # Make sure the user can at least save!
	return {
		"image": image.get_data(),
		"image_size": image.get_size(),
		"markings": markings,
		"texts": texts.serialize(),
		"overlays": overlays.serialize(),
		"calendar": calendar.to_json(),
		"pixel_size": pixel_size,
		"hwrap": hwrap,
		"vwrap": vwrap,
		"created_with": created_with,
		"hmp_extras": hmp_extras,
	}


func serialize() -> PackedByteArray:
	var serialized_map: PackedByteArray = var_to_bytes(package())
	serialized_map.insert(0, PACKAGE_VERSION)
	return serialized_map

## Used for writing to files
func serialize_with_header() -> PackedByteArray:
	var data := serialize()
	var uncompressed_size := len(data)
	var compressed_data := data.compress(FileAccess.COMPRESSION_ZSTD)
	var content := PackedByteArray()
	content.resize(16)
	content.encode_u64(0, _MAGIC_FILE_HEADER) 
	content.encode_u64(8, uncompressed_size)
	content.append_array(compressed_data)
	return content

static func is_legacy_map_buffer(data: PackedByteArray) -> bool:
	return data.size() >= 16 and data.decode_u64(0) == _MAGIC_FILE_HEADER


static func read_from_buffer(data: PackedByteArray) -> Result:
	if not is_legacy_map_buffer(data):
		return Result.err(FileReadErrors.NOT_HEREDITA_MAP)
	var uncompressed_size := data.decode_u64(8)
	if uncompressed_size < 2 or uncompressed_size > MAX_SERIALIZED_BYTES:
		return Result.err(FileReadErrors.CORRUPT_MAP_DATA)
	var decompressed := data.slice(16).decompress(uncompressed_size, FileAccess.COMPRESSION_ZSTD)
	if decompressed.size() != uncompressed_size:
		return Result.err(FileReadErrors.CORRUPT_MAP_DATA)
	var md := deserialize(decompressed)
	if md == null:
		return Result.err(FileReadErrors.CORRUPT_MAP_DATA)
	return Result.ok(md)
	
static func read_from_file(path: String) -> Result:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return Result.err(FileReadErrors.IO_ERROR)
	var data := file.get_buffer(file.get_length())
	return read_from_buffer(data)
	
static func create_from_buffer(data: PackedByteArray, format: String) -> Result:
	var _map: MapData
	var is_map := is_legacy_map_buffer(data)
	if is_map:
		var result := read_from_buffer(data)
		if result.is_ok():
			_map = result.val()
	else:
		var get_image := _bytes_to_image(format, data)
		if get_image.is_ok():
			_map = MapData.new()
			_map.image = get_image.val()
		else:
			return get_image
	return Result.ok(_map)
	
static func _bytes_to_image(
	fmt: String, buf: PackedByteArray, max_size: Vector2i = Vector2i.ZERO, max_pixels: int = -1
) -> Result:
	var _image := Image.new()
	if (
		fmt in ["png", "bmp", "jpg", "jpeg", "webp"]
		and (max_size.x > 0 or max_size.y > 0 or max_pixels > 0)
	):
		var buf_stream := StreamPeerBuffer.new()
		buf_stream.data_array = buf
		var res := ImageHeaderReader.get_reader(fmt).read_resolution(buf_stream)
		if (
			res.x <= 0
			or res.y <= 0
			or (max_size.x > 0 and res.x > max_size.x)
			or (max_size.y > 0 and res.y > max_size.y)
			or (max_pixels > 0 and res.x * res.y > max_pixels)
		):
			return Result.err(2)
	
	match fmt:
		"png":
			_image.load_png_from_buffer(buf)
		"bmp":
			_image.load_bmp_from_buffer(buf)
		"jpg", "jpeg":
			_image.load_jpg_from_buffer(buf)
		"webp":
			_image.load_webp_from_buffer(buf)
	if _image.is_empty():
		return Result.err(1)
	_image.convert(Image.FORMAT_RGBA8)
	return Result.ok(_image)

static func deserialize(serialized: PackedByteArray, is_server: bool = false) -> MapData:
	if serialized.size() < 2 or serialized.size() > MAX_SERIALIZED_BYTES:
		return null
	var md := MapData.new()
	var package_version := serialized[0]
	var s_data := serialized.slice(1)
	var raw_data: Variant = bytes_to_var(s_data)
	if raw_data is not Dictionary:
		return null
	var map_data := raw_data as Dictionary
	if package_version >= 0:
		if (
			map_data.get("image_size") is not Vector2i
			or map_data.get("image") is not PackedByteArray
		):
			return null
		var image_size: Vector2i = map_data["image_size"]
		@warning_ignore("integer_division")
		if (
			image_size.x <= 0
			or image_size.y <= 0
			or image_size.x > MAX_IMAGE_SIDE
			or image_size.y > MAX_IMAGE_SIDE
			or image_size.x > MAX_IMAGE_PIXELS / image_size.y
		):
			return null
		var image_bytes := map_data["image"] as PackedByteArray
		if image_bytes.size() != image_size.x * image_size.y * 4:
			return null
		md.image = Image.create_from_data(
			image_size.x, image_size.y, false, Image.FORMAT_RGBA8, image_bytes
		)
		if md.image == null or md.image.is_empty():
			return null
		if map_data.has("markings") and map_data["markings"] is Array:
			for marking: Variant in map_data["markings"]:
				if md.markings.size() >= MAX_MARKINGS:
					break
				@warning_ignore("unsafe_call_argument")
				if marking is Dictionary and _valid_serialized_marking(marking):
					if package_version == 3:
						if map_data.has("pixel_size") and _valid_number(map_data["pixel_size"]):
							@warning_ignore("unsafe_call_argument")
							var v3_ps := float(map_data["pixel_size"])
							if v3_ps > 0.0:
								marking["position"][0] /= v3_ps
								marking["position"][1] /= v3_ps
					elif package_version < 3:
						marking["position"][0] *= 32/3.0
						marking["position"][1] *= 32/3.0
					md.markings.append(marking)
		md.map_width = image_size.x
		if is_server:
			md.map_last_painter.resize(image_size.x * image_size.y)
			md.map_last_painter.fill(-2)
			md.map_last_color.resize(image_size.x * image_size.y)
			md.map_player_pixels = {}
	if package_version >= 2: # Calendar
		if map_data.has("calendar") and map_data["calendar"] is Dictionary:
			@warning_ignore("unsafe_call_argument")
			md.calendar = Calendar.from_json_safe(map_data.get("calendar"))
		if md.calendar == null:
			md.calendar = DEFAULT_CALENDAR.dupe()
	if package_version >= 3: # Pixel size
		if map_data.has("pixel_size") and _valid_number(map_data["pixel_size"]):
			@warning_ignore("unsafe_call_argument")
			var ps := float(map_data["pixel_size"])
			if ps > 0.0:
				md.pixel_size = ps
	if package_version >= 6:
		if map_data.has("hwrap") and map_data["hwrap"] is bool:
			@warning_ignore("unsafe_call_argument")
			md.hwrap = map_data["hwrap"]
		if map_data.has("vwrap") and map_data["vwrap"] is bool:
			@warning_ignore("unsafe_call_argument")
			md.vwrap = map_data["vwrap"]
	if map_data.get("created_with") is String:
		md.created_with = map_data["created_with"]
	if map_data.get("hmp_extras") is Dictionary:
		md.hmp_extras = (map_data["hmp_extras"] as Dictionary).duplicate(true)
	if map_data.get("texts") is Array:
		md.texts.load_labels(map_data["texts"] as Array, Vector2(md.image.get_size()))
	if map_data.get("overlays") is Array:
		md.overlays.load_overlays(map_data["overlays"] as Array)
	return md


## Returns an empty dictionary if invalid, or a canonical representation otherwise.
func apply_update(request: Dictionary, peer: int) -> Dictionary:
	var details := request.duplicate(true)
	if details.get("type") is not String:
		return {}
	var type: String = details["type"]
	if type == "brush":
		if (
			typeof(details.get("size")) != TYPE_FLOAT
			or not _valid_number(details.get("size"))
			or details["size"] < 1
			or details["size"] > BrushShapes.SIZE_MAX
			or typeof(details.get("targeted")) != TYPE_BOOL
			or not Verify.array_is_type(details.get("paint_color"), TYPE_FLOAT)
			or not Verify.array_is_type(details.get("target_color"), TYPE_FLOAT)
			or not Verify.array_is_type(details.get("pos"), TYPE_FLOAT)
			or not _valid_color_array(details.get("paint_color"))
			or not _valid_color_array(details.get("target_color"))
			or not _valid_vec2_array(details.get("pos"))
		):
			return {}
		@warning_ignore("unsafe_call_argument")
		set_pixels_at_maybe_targeted(
			BrushShapes.circle(int(details["size"])),
			ISUtil.to_color(details["paint_color"]),
			ISUtil.to_color(details["target_color"]),
			details["targeted"],
			ISUtil.to_vec2(details["pos"]),
			peer
		)
		return details
	elif type == "marking":
		if not apply_marking_update(details):
			return {}
		var sanitized := {"type": "marking", "op": details["op"], "id": details["id"]}
		if details["op"] != "delete":
			sanitized.merge(markings[_marking_index(details["id"])].duplicate(true))
		return sanitized
	elif type == "overlay":
		if not overlays.apply_update(details):
			return {}
		return overlays.canonical_update(details)
	elif type == "text":
		if not texts.apply_update(details, Vector2(image.get_size())):
			return {}
		var id: String = details["id"]
		var sanitized := {"type": "text", "op": details["op"], "id": id}
		if details["op"] != "delete":
			sanitized.merge(texts.labels[id].duplicate(true))
		return sanitized
	return {}


static func _valid_marking_type(marking_type: Variant) -> bool:
	return marking_type is String and marking_type in ["city", "fort"]


static func _valid_marking_id(id: Variant) -> bool:
	return id is String and not id.is_empty() and id.length() <= 128


static func _valid_marking_name(name: Variant) -> bool:
	return name is String and name.length() <= 64


static func _valid_number(number: Variant) -> bool:
	@warning_ignore("unsafe_call_argument")
	return Verify.is_numeric(number) and absf(float(number)) < INF


static func _valid_color_array(color: Variant) -> bool:
	return (
		color is Array
		and color.size() >= 3
		and _valid_number(color[0])
		and _valid_number(color[1])
		and _valid_number(color[2])
		and (color.size() < 4 or _valid_number(color[3]))
	)


static func _valid_vec2_array(vec: Variant) -> bool:
	return vec is Array and vec.size() >= 2 and _valid_number(vec[0]) and _valid_number(vec[1])


static func _valid_serialized_marking(marking: Dictionary) -> bool:
	return (
		_valid_marking_id(marking.get("id"))
		and _valid_marking_type(marking.get("marking_type"))
		and _valid_vec2_array(marking.get("position"))
		and _valid_number(marking.get("scale"))
		and _valid_number(marking.get("rotation"))
		and _valid_color_array(marking.get("color"))
		and _valid_marking_name(marking.get("name", ""))
	)


func _marking_index(id: String) -> int:
	for idx in markings.size():
		if markings[idx].get("id") == id:
			return idx
	return -1


func apply_marking_update(details: Dictionary) -> bool:
	var op: Variant = details.get("op")
	var id: Variant = details.get("id")
	if op is not String or not _valid_marking_id(id):
		return false

	if op == "create":
		if not _valid_serialized_marking(details):
			return false
		@warning_ignore("unsafe_call_argument")
		var marking := {
			"id": details["id"],
			"marking_type": details["marking_type"],
			"position": details["position"],
			"scale": clampf(float(details["scale"]), 0.1, 5.0),
			"rotation": float(details["rotation"]),
			"color": details["color"],
			"name": details.get("name", "")
		}
		@warning_ignore("unsafe_call_argument")
		var existing_idx := _marking_index(id)
		if existing_idx == -1:
			if markings.size() >= MAX_MARKINGS:
				return false
			markings.append(marking)
		else:
			markings[existing_idx] = marking
		return true
	elif op == "delete":
		@warning_ignore("unsafe_call_argument")
		var idx := _marking_index(id)
		if idx != -1:
			markings.remove_at(idx)
			return true
	elif op == "edit":
		@warning_ignore("unsafe_call_argument")
		var idx := _marking_index(id)
		if idx == -1:
			return false
		var marking := markings[idx].duplicate()
		if details.has("color"):
			if not _valid_color_array(details["color"]):
				return false
			marking["color"] = details["color"]
		if details.has("name"):
			if not _valid_marking_name(details["name"]):
				return false
			marking["name"] = details["name"]
		markings[idx] = marking
		return true
	return false


func is_in_bounding_box(test_point: Vector2, min_corner: Vector2, max_corner: Vector2) -> bool:
	return (
		test_point.x >= min_corner.x
		and test_point.x <= max_corner.x
		and test_point.y >= min_corner.y
		and test_point.y <= max_corner.y
	)


func set_pixels_at_targeted(
	positions: PackedVector2Array, color: Color, target: Color, offset: Vector2, peer: int
) -> void:
	var max_x := image.get_width() - 1
	var max_y := image.get_height() - 1
	var ox := int(offset.x)
	var oy := int(offset.y)
	var player_pixels: PackedInt32Array = map_player_pixels.get(peer, PackedInt32Array())
	if map_player_pixels.has(peer):
		# Detach from dictionary so append() mutates in place instead of copying via CoW.
		map_player_pixels.erase(peer)
	for pos in positions:
		var px := int(pos.x) + ox
		var py := int(pos.y) + oy
		if px < 0 or py < 0 or px > max_x or py > max_y:
			continue
		var img_color := image.get_pixel(px, py)
		if (target.a == 0.0 and img_color.a == 0.0) or img_color.is_equal_approx(target):
			var index := py * map_width + px
			if map_last_painter[index] != peer:
				map_last_color[index] = img_color.to_rgba32()
				map_last_painter[index] = peer
				player_pixels.append(index)
			image.set_pixel(px, py, color)
	if not player_pixels.is_empty():
		map_player_pixels[peer] = player_pixels

func set_pixels_at(
	positions: PackedVector2Array, color: Color, offset: Vector2, peer: int
) -> void:
	var max_x := image.get_width() - 1
	var max_y := image.get_height() - 1
	var ox := int(offset.x)
	var oy := int(offset.y)
	var player_pixels: PackedInt32Array = map_player_pixels.get(peer, PackedInt32Array())
	if map_player_pixels.has(peer):
		# Detach from dictionary so append() mutates in place instead of copying via CoW.
		map_player_pixels.erase(peer)
	for pos in positions:
		var px := int(pos.x) + ox
		var py := int(pos.y) + oy
		if px < 0 or py < 0 or px > max_x or py > max_y:
			continue
		var img_color := image.get_pixel(px, py)
		if img_color.a > 0:
			var index := py * map_width + px
			if map_last_painter[index] != peer:
				map_last_color[index] = img_color.to_rgba32()
				map_last_painter[index] = peer
				player_pixels.append(index)
			image.set_pixel(px, py, color)
	if not player_pixels.is_empty():
		map_player_pixels[peer] = player_pixels

func set_pixels_at_maybe_targeted(
	positions: PackedVector2Array, color: Color, target: Color, targeted: bool, offset: Vector2, peer: int
) -> void:
	offset = offset.floor()
	if targeted:
		set_pixels_at_targeted(positions, color, target, offset, peer)
	else:
		set_pixels_at(positions, color, offset, peer)
