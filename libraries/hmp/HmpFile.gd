class_name HmpFile
extends RefCounted

## Standalone reader/writer for the Heredita map (.hmp) ZIP archive format.
## Intentionally has zero dependencies on Heredita's core engine classes.

const FORMAT_MAJOR := 1
const FORMAT_MINOR := 0
const FORMAT_VERSION := "1.0"

const MIN_PIXEL_SIZE := 0.02
const MAX_PIXEL_SIZE := 0.2
const DEFAULT_PIXEL_SIZE := 0.1
const DEFAULT_H_WRAP := true
const DEFAULT_V_WRAP := false

const MIN_MINUTES_PER_YEAR := 0.0005
const DEFAULT_MINUTES_PER_YEAR := 12.0
const DEFAULT_YEAR := 1984

const MAX_IDENTIFIER_LENGTH := 128

const MARKING_TYPES: Array[String] = ["city", "fort"]
const MAX_MARKINGS_PER_TYPE := 8192
const MIN_MARKING_SCALE := 0.1
const MAX_MARKING_SCALE := 5.0
const MAX_MARKING_NAME_LENGTH := 64

const MAX_TEXTS := 512
const MAX_TEXT_LENGTH := 256
const MIN_TEXT_SIZE := 1.0
const MAX_TEXT_SIZE := 16.0
const DEFAULT_TEXT_SIZE := 4.0

const MAX_OVERLAYS := 32
const MAX_OVERLAY_PIXELS := 16 * 1024 * 1024
const MAX_OVERLAY_SIDE := 8192
const MAX_OVERLAY_BYTES := 16 * 1024 * 1024
const MAX_OVERLAY_TOTAL_BYTES := 64 * 1024 * 1024
const MAX_OVERLAY_NAME_LENGTH := 128
const DEFAULT_OVERLAY_OPACITY := 0.25
const DEFAULT_OVERLAY_FILTER := "linear"
const OVERLAY_FILTER_MODES: Array[String] = ["nearest", "linear"]

const REQUIRED_FILES: Array[String] = [
	"version.txt",
	"basemap.png",
	"data.json",
	"markings.json",
	"texts.json",
]

enum HmpError {
	OK,
	IO_ERROR,
	INVALID_ARCHIVE,
	MISSING_REQUIRED_FILE,
	INVALID_VERSION,
	UNSUPPORTED_VERSION,
	INVALID_BASEMAP,
	INVALID_JSON,
}


class ReadResult:
	extends RefCounted
	var error: HmpError = HmpError.OK
	var error_detail: String = ""
	var file: HmpFile = null

	static func ok(hmp: HmpFile) -> ReadResult:
		var r := ReadResult.new()
		r.error = HmpError.OK
		r.file = hmp
		return r

	static func err(code: HmpError, detail: String = "") -> ReadResult:
		var r := ReadResult.new()
		r.error = code
		r.error_detail = detail
		return r

	func is_ok() -> bool:
		return error == HmpError.OK and file != null

	func is_err() -> bool:
		return not is_ok()


var version_major: int = FORMAT_MAJOR
var version_minor: int = FORMAT_MINOR

var basemap: Image = null

var created_with: String = ""
var last_edited_with: String = ""
var pixel_size: float = DEFAULT_PIXEL_SIZE
var h_wrap: bool = DEFAULT_H_WRAP
var v_wrap: bool = DEFAULT_V_WRAP
var calendar: Dictionary = default_calendar()

## marking_type -> Array[Dictionary]
var markings: Dictionary[String, Array] = {
	"city": [],
	"fort": [],
}

## Array of text label dictionaries: {id, text, size, color, points}
var texts: Array[Dictionary] = []

## Array of overlay dictionaries: {id, name, opacity, filtering_mode, png}
var overlays: Array[Dictionary] = []

## Preserved forward-compatible data from 1.y files when editing directly.
var extra_data_fields: Dictionary = {}
var extra_marking_types: Dictionary = {}
var extra_files: Dictionary[String, PackedByteArray] = {}

static var _temp_counter: int = 0


static func default_calendar() -> Dictionary:
	return {
		"minutes_per_year": DEFAULT_MINUTES_PER_YEAR,
		"year": DEFAULT_YEAR,
		"month": 0,
		"day": 1,
		"hour": 0,
		"minute": 0,
		"second": 0.0,
		"paused": false,
	}


static func is_hmp_buffer(buffer: PackedByteArray) -> bool:
	return (
		buffer.size() >= 4
		and buffer[0] == 0x50
		and buffer[1] == 0x4B
		and buffer[2] == 0x03
		and buffer[3] == 0x04
	)


static func is_valid_identifier(value: Variant) -> bool:
	if value is not String:
		return false
	var s: String = value
	if s.is_empty() or s.length() > MAX_IDENTIFIER_LENGTH:
		return false
	for i in s.length():
		var c := s.unicode_at(i)
		var is_upper := c >= 65 and c <= 90
		var is_lower := c >= 97 and c <= 122
		var is_digit := c >= 48 and c <= 57
		var is_special := c == 95 or c == 45  # '_' or '-'
		if not (is_upper or is_lower or is_digit or is_special):
			return false
	return true


static func sanitize_identifier(raw: String, fallback_prefix: String = "id_") -> String:
	var out := ""
	for i in raw.length():
		var c := raw.unicode_at(i)
		var is_upper := c >= 65 and c <= 90
		var is_lower := c >= 97 and c <= 122
		var is_digit := c >= 48 and c <= 57
		var is_special := c == 95 or c == 45
		if is_upper or is_lower or is_digit or is_special:
			out += raw[i]
		else:
			out += "_"
		if out.length() >= MAX_IDENTIFIER_LENGTH:
			break
	if out.is_empty():
		out = fallback_prefix + str(randi())
	return out.left(MAX_IDENTIFIER_LENGTH)


static func read_from_buffer(buffer: PackedByteArray) -> ReadResult:
	if not is_hmp_buffer(buffer):
		return ReadResult.err(HmpError.INVALID_ARCHIVE, "Buffer is not a ZIP archive")
	var temp_path := _next_temp_path()
	var f := FileAccess.open(temp_path, FileAccess.WRITE)
	if f == null:
		return ReadResult.err(HmpError.IO_ERROR, "Failed to create temporary file")
	f.store_buffer(buffer)
	f.close()
	var result := read_from_file(temp_path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
	return result


static func read_from_file(path: String) -> ReadResult:
	var reader := ZIPReader.new()
	var open_err := reader.open(path)
	if open_err != OK:
		return ReadResult.err(HmpError.INVALID_ARCHIVE, "Could not open ZIP archive (%d)" % open_err)

	var result := _read_from_zip(reader)
	reader.close()
	return result


func write_to_buffer() -> PackedByteArray:
	var temp_path := _next_temp_path()
	var err := write_to_file(temp_path)
	if err != HmpError.OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return PackedByteArray()
	var bytes := FileAccess.get_file_as_bytes(temp_path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
	return bytes


func write_to_file(path: String) -> HmpError:
	if basemap == null or basemap.is_empty():
		return HmpError.INVALID_BASEMAP

	var packer := ZIPPacker.new()
	var open_err := packer.open(path)
	if open_err != OK:
		return HmpError.IO_ERROR

	var version_str := "%d.%d" % [version_major, version_minor]
	if _write_zip_entry(packer, "version.txt", version_str.to_utf8_buffer()) != OK:
		packer.close()
		return HmpError.IO_ERROR

	var img := basemap
	if img.get_format() != Image.FORMAT_RGBA8:
		img = img.duplicate() as Image
		img.convert(Image.FORMAT_RGBA8)
	var basemap_png := img.save_png_to_buffer()
	if basemap_png.is_empty():
		packer.close()
		return HmpError.INVALID_BASEMAP
	if _write_zip_entry(packer, "basemap.png", basemap_png) != OK:
		packer.close()
		return HmpError.IO_ERROR

	var data_dict := extra_data_fields.duplicate(true)
	data_dict["created_with"] = created_with
	data_dict["last_edited_with"] = last_edited_with
	data_dict["pixel_size"] = clampf(pixel_size, MIN_PIXEL_SIZE, MAX_PIXEL_SIZE)
	data_dict["h_wrap"] = h_wrap
	data_dict["v_wrap"] = v_wrap
	data_dict["calendar"] = _sanitized_calendar_dict(calendar)
	if _write_zip_entry(packer, "data.json", JSON.stringify(data_dict, "\t").to_utf8_buffer()) != OK:
		packer.close()
		return HmpError.IO_ERROR

	var markings_dict := extra_marking_types.duplicate(true)
	for mtype: String in MARKING_TYPES:
		var list: Array = markings.get(mtype, [])
		var cleaned: Array = []
		for item: Variant in list:
			if item is Dictionary:
				cleaned.append((item as Dictionary).duplicate(true))
		markings_dict[mtype] = cleaned
	if _write_zip_entry(packer, "markings.json", JSON.stringify(markings_dict, "\t").to_utf8_buffer()) != OK:
		packer.close()
		return HmpError.IO_ERROR

	var texts_list: Array = []
	for item: Dictionary in texts:
		texts_list.append(item.duplicate(true))
	if _write_zip_entry(packer, "texts.json", JSON.stringify(texts_list, "\t").to_utf8_buffer()) != OK:
		packer.close()
		return HmpError.IO_ERROR

	for overlay: Dictionary in overlays:
		var id: String = String(overlay.get("id", ""))
		if not is_valid_identifier(id):
			continue
		var png: Variant = overlay.get("png")
		if png is not PackedByteArray or (png as PackedByteArray).is_empty():
			continue
		var meta := {
			"name": String(overlay.get("name", "")).left(MAX_OVERLAY_NAME_LENGTH),
			"opacity": clampf(float(overlay.get("opacity", DEFAULT_OVERLAY_OPACITY)), 0.0, 1.0),
			"filtering_mode": (
				String(overlay.get("filtering_mode", DEFAULT_OVERLAY_FILTER))
				if String(overlay.get("filtering_mode", DEFAULT_OVERLAY_FILTER)) in OVERLAY_FILTER_MODES
				else DEFAULT_OVERLAY_FILTER
			),
		}
		if _write_zip_entry(packer, "overlays/%s.png" % id, png as PackedByteArray) != OK:
			packer.close()
			return HmpError.IO_ERROR
		if _write_zip_entry(packer, "overlays/%s.json" % id, JSON.stringify(meta, "\t").to_utf8_buffer()) != OK:
			packer.close()
			return HmpError.IO_ERROR

	for extra_path: String in extra_files.keys():
		if _write_zip_entry(packer, extra_path, extra_files[extra_path]) != OK:
			packer.close()
			return HmpError.IO_ERROR

	packer.close()
	return HmpError.OK


static func _read_from_zip(reader: ZIPReader) -> ReadResult:
	var file_list := reader.get_files()
	var file_set: Dictionary[String, bool] = {}
	for path: String in file_list:
		file_set[path] = true

	for req: String in REQUIRED_FILES:
		if not file_set.has(req):
			return ReadResult.err(HmpError.MISSING_REQUIRED_FILE, "Missing required file: %s" % req)

	var hmp := HmpFile.new()

	# 1. version.txt
	var version_text := reader.read_file("version.txt").get_string_from_utf8().strip_edges()
	var parsed_ver := _parse_version(version_text)
	if parsed_ver.is_empty():
		return ReadResult.err(HmpError.INVALID_VERSION, "Invalid version.txt: %s" % version_text)
	hmp.version_major = parsed_ver[0]
	hmp.version_minor = parsed_ver[1]
	if hmp.version_major != FORMAT_MAJOR:
		return ReadResult.err(
			HmpError.UNSUPPORTED_VERSION,
			"Unsupported major version %d (expected %d)" % [hmp.version_major, FORMAT_MAJOR]
		)

	# 2. basemap.png
	var basemap_bytes := reader.read_file("basemap.png")
	var img := Image.new()
	if img.load_png_from_buffer(basemap_bytes) != OK or img.is_empty():
		return ReadResult.err(HmpError.INVALID_BASEMAP, "Could not decode basemap.png")
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	hmp.basemap = img
	var map_bounds := Vector2(img.get_size())

	# 3. data.json
	var data_parsed: Variant = JSON.parse_string(reader.read_file("data.json").get_string_from_utf8())
	if data_parsed is not Dictionary:
		return ReadResult.err(HmpError.INVALID_JSON, "data.json must be a JSON object")
	_parse_data_json(hmp, data_parsed as Dictionary)

	# 4. markings.json
	var markings_parsed: Variant = JSON.parse_string(reader.read_file("markings.json").get_string_from_utf8())
	if markings_parsed is not Dictionary:
		return ReadResult.err(HmpError.INVALID_JSON, "markings.json must be a JSON object")
	_parse_markings_json(hmp, markings_parsed as Dictionary)

	# 5. texts.json
	var texts_parsed: Variant = JSON.parse_string(reader.read_file("texts.json").get_string_from_utf8())
	if texts_parsed is not Array:
		return ReadResult.err(HmpError.INVALID_JSON, "texts.json must be a JSON array")
	_parse_texts_json(hmp, texts_parsed as Array, map_bounds)

	# 6. overlays/ (optional) + unknown extra files
	var consumed_files: Dictionary[String, bool] = {}
	for req: String in REQUIRED_FILES:
		consumed_files[req] = true
	_parse_overlays(hmp, reader, file_list, consumed_files)

	for path: String in file_list:
		if consumed_files.has(path) or path.ends_with("/"):
			continue
		hmp.extra_files[path] = reader.read_file(path)

	return ReadResult.ok(hmp)


static func _parse_version(text: String) -> Array[int]:
	var parts := text.split(".")
	if parts.size() != 2:
		return []
	if not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return []
	var major := parts[0].to_int()
	var minor := parts[1].to_int()
	if major < 0 or minor < 0:
		return []
	return [major, minor]


static func _parse_data_json(hmp: HmpFile, data: Dictionary) -> void:
	const KNOWN_KEYS := ["created_with", "last_edited_with", "pixel_size", "h_wrap", "v_wrap", "calendar"]

	if data.get("created_with") is String:
		hmp.created_with = data["created_with"]
	if data.get("last_edited_with") is String:
		hmp.last_edited_with = data["last_edited_with"]
	if _valid_number(data.get("pixel_size")):
		hmp.pixel_size = clampf(float(data["pixel_size"]), MIN_PIXEL_SIZE, MAX_PIXEL_SIZE)
	if data.get("h_wrap") is bool:
		hmp.h_wrap = data["h_wrap"]
	if data.get("v_wrap") is bool:
		hmp.v_wrap = data["v_wrap"]
	if data.get("calendar") is Dictionary:
		hmp.calendar = _sanitized_calendar_dict(data["calendar"] as Dictionary)

	for key: Variant in data.keys():
		if key is String and key not in KNOWN_KEYS:
			hmp.extra_data_fields[key] = data[key]


static func _sanitized_calendar_dict(raw: Dictionary) -> Dictionary:
	var cal := default_calendar()
	if _valid_number(raw.get("minutes_per_year")):
		cal["minutes_per_year"] = maxf(float(raw["minutes_per_year"]), MIN_MINUTES_PER_YEAR)
	if _valid_number(raw.get("year")):
		cal["year"] = int(raw["year"])
	if _valid_number(raw.get("month")):
		cal["month"] = clampi(int(raw["month"]), 0, 11)
	if _valid_number(raw.get("day")):
		cal["day"] = maxi(int(raw["day"]), 1)
	if _valid_number(raw.get("hour")):
		cal["hour"] = clampi(int(raw["hour"]), 0, 23)
	if _valid_number(raw.get("minute")):
		cal["minute"] = clampi(int(raw["minute"]), 0, 59)
	if _valid_number(raw.get("second")):
		var sec := float(raw["second"])
		if sec >= 0.0 and sec < 60.0:
			cal["second"] = sec
	if raw.get("paused") is bool:
		cal["paused"] = raw["paused"]
	return cal


static func _parse_markings_json(hmp: HmpFile, data: Dictionary) -> void:
	var seen_ids: Dictionary[String, bool] = {}

	for mtype: String in MARKING_TYPES:
		var out_list: Array = []
		var raw_list: Variant = data.get(mtype, [])
		if raw_list is Array:
			for entry: Variant in raw_list as Array:
				if out_list.size() >= MAX_MARKINGS_PER_TYPE:
					break
				if entry is not Dictionary:
					continue
				var parsed := _parse_marking_entry(entry as Dictionary, seen_ids)
				if not parsed.is_empty():
					seen_ids[String(parsed["id"])] = true
					out_list.append(parsed)
		hmp.markings[mtype] = out_list

	for key: Variant in data.keys():
		if key is String and key not in MARKING_TYPES:
			hmp.extra_marking_types[key] = data[key]


static func _parse_marking_entry(entry: Dictionary, seen_ids: Dictionary[String, bool]) -> Dictionary:
	var id: Variant = entry.get("id")
	if not is_valid_identifier(id) or seen_ids.has(String(id)):
		return {}
	var pos := _parse_position(entry.get("position"))
	if pos.is_empty():
		return {}
	var color := _parse_color_rgb(entry.get("color"))
	if color.is_empty():
		return {}

	var scale := 1.0
	if entry.has("scale"):
		if not _valid_number(entry["scale"]):
			return {}
		scale = clampf(float(entry["scale"]), MIN_MARKING_SCALE, MAX_MARKING_SCALE)

	var rotation := 0.0
	if entry.has("rotation"):
		if not _valid_number(entry["rotation"]):
			return {}
		rotation = float(entry["rotation"])

	var name_str := ""
	if entry.has("name"):
		if entry["name"] is not String or (entry["name"] as String).length() > MAX_MARKING_NAME_LENGTH:
			return {}
		name_str = entry["name"]

	return {
		"id": String(id),
		"position": pos,
		"scale": scale,
		"rotation": rotation,
		"color": color,
		"name": name_str,
	}


static func _parse_texts_json(hmp: HmpFile, data: Array, bounds: Vector2) -> void:
	var seen_ids: Dictionary[String, bool] = {}

	for entry: Variant in data:
		if hmp.texts.size() >= MAX_TEXTS:
			break
		if entry is not Dictionary:
			continue
		var d := entry as Dictionary
		var id: Variant = d.get("id")
		if not is_valid_identifier(id) or seen_ids.has(String(id)):
			continue
		var content: Variant = d.get("text")
		if content is not String:
			continue
		var text_str: String = (content as String).replace("\n", " ").replace("\r", " ")
		if text_str.length() > MAX_TEXT_LENGTH or text_str.strip_edges().is_empty():
			continue

		var size := DEFAULT_TEXT_SIZE
		if d.has("size"):
			if not _valid_number(d["size"]):
				continue
			size = clampf(float(d["size"]), MIN_TEXT_SIZE, MAX_TEXT_SIZE)

		var color := _parse_color_rgb(d.get("color"))
		if color.is_empty():
			continue

		var raw_points: Variant = d.get("points")
		if raw_points is not Array or (raw_points as Array).size() != 4:
			continue
		var points: Array = []
		var valid_points := true
		for p: Variant in raw_points as Array:
			var parsed_p := _parse_position(p)
			if parsed_p.is_empty():
				valid_points = false
				break
			points.append([
				clampf(parsed_p[0], 0.0, bounds.x),
				clampf(parsed_p[1], 0.0, bounds.y),
			])
		if not valid_points:
			continue

		seen_ids[String(id)] = true
		hmp.texts.append({
			"id": String(id),
			"text": text_str,
			"size": size,
			"color": color,
			"points": points,
		})


static func _parse_overlays(
	hmp: HmpFile,
	reader: ZIPReader,
	file_list: PackedStringArray,
	consumed_files: Dictionary[String, bool]
) -> void:
	var png_ids: Dictionary[String, String] = {}
	var json_ids: Dictionary[String, String] = {}

	for path: String in file_list:
		if not path.begins_with("overlays/") or path.ends_with("/"):
			continue
		var rel := path.substr("overlays/".length())
		if "/" in rel:
			continue
		if rel.ends_with(".png"):
			var id := rel.substr(0, rel.length() - 4)
			if is_valid_identifier(id):
				png_ids[id] = path
				consumed_files[path] = true
		elif rel.ends_with(".json"):
			var id := rel.substr(0, rel.length() - 5)
			if is_valid_identifier(id):
				json_ids[id] = path
				consumed_files[path] = true

	var total_bytes := 0
	var sorted_ids: Array = png_ids.keys()
	sorted_ids.sort()

	for id_var: Variant in sorted_ids:
		var id: String = id_var
		if hmp.overlays.size() >= MAX_OVERLAYS:
			break
		if not json_ids.has(id):
			push_warning("HmpFile: Ignoring overlay '%s' missing matching .json file" % id)
			continue

		var png_bytes := reader.read_file(png_ids[id])
		if png_bytes.is_empty() or png_bytes.size() > MAX_OVERLAY_BYTES:
			push_warning("HmpFile: Ignoring overlay '%s' (invalid size)" % id)
			continue
		if total_bytes + png_bytes.size() > MAX_OVERLAY_TOTAL_BYTES:
			push_warning("HmpFile: Ignoring overlay '%s' (exceeds 64MB total overlay budget)" % id)
			continue

		var png_size := _read_png_dimensions(png_bytes)
		if (
			png_size.x <= 0
			or png_size.y <= 0
			or png_size.x > MAX_OVERLAY_SIDE
			or png_size.y > MAX_OVERLAY_SIDE
			or png_size.x * png_size.y > MAX_OVERLAY_PIXELS
		):
			push_warning("HmpFile: Ignoring overlay '%s' (exceeds dimension/megapixel limit or invalid PNG)" % id)
			continue

		var img := Image.new()
		if img.load_png_from_buffer(png_bytes) != OK or img.is_empty():
			push_warning("HmpFile: Ignoring overlay '%s' (invalid PNG)" % id)
			continue

		var meta_parsed: Variant = JSON.parse_string(reader.read_file(json_ids[id]).get_string_from_utf8())
		if meta_parsed is not Dictionary:
			push_warning("HmpFile: Ignoring overlay '%s' (invalid .json metadata)" % id)
			continue
		var meta := meta_parsed as Dictionary

		var name_val: Variant = meta.get("name")
		if name_val is not String or (name_val as String).length() > MAX_OVERLAY_NAME_LENGTH:
			push_warning("HmpFile: Ignoring overlay '%s' (invalid name)" % id)
			continue

		var opacity := DEFAULT_OVERLAY_OPACITY
		if meta.has("opacity"):
			if not _valid_number(meta["opacity"]):
				push_warning("HmpFile: Ignoring overlay '%s' (invalid opacity)" % id)
				continue
			opacity = clampf(float(meta["opacity"]), 0.0, 1.0)

		var filter := DEFAULT_OVERLAY_FILTER
		if meta.has("filtering_mode"):
			if meta["filtering_mode"] is not String or meta["filtering_mode"] not in OVERLAY_FILTER_MODES:
				push_warning("HmpFile: Ignoring overlay '%s' (invalid filtering_mode)" % id)
				continue
			filter = meta["filtering_mode"]

		total_bytes += png_bytes.size()
		hmp.overlays.append({
			"id": id,
			"name": String(name_val),
			"opacity": opacity,
			"filtering_mode": filter,
			"png": png_bytes,
		})

	for id: String in json_ids.keys():
		if not png_ids.has(id):
			push_warning("HmpFile: Ignoring overlay '%s' missing matching .png file" % id)


static func _read_png_dimensions(png_bytes: PackedByteArray) -> Vector2i:
	# PNG signature (8 bytes) + IHDR length (4) + "IHDR" (4) + width (4 BE) + height (4 BE) = 24 bytes
	if png_bytes.size() < 24:
		return Vector2i.ZERO
	if (
		png_bytes[0] != 0x89 or png_bytes[1] != 0x50 or png_bytes[2] != 0x4E or png_bytes[3] != 0x47
		or png_bytes[4] != 0x0D or png_bytes[5] != 0x0A or png_bytes[6] != 0x1A or png_bytes[7] != 0x0A
	):
		return Vector2i.ZERO
	var width := (png_bytes[16] << 24) | (png_bytes[17] << 16) | (png_bytes[18] << 8) | png_bytes[19]
	var height := (png_bytes[20] << 24) | (png_bytes[21] << 16) | (png_bytes[22] << 8) | png_bytes[23]
	return Vector2i(width, height)


static func _valid_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _parse_position(value: Variant) -> Array[float]:
	if value is not Array:
		return []
	var arr := value as Array
	if arr.size() != 2 or not _valid_number(arr[0]) or not _valid_number(arr[1]):
		return []
	return [float(arr[0]), float(arr[1])]


static func _parse_color_rgb(value: Variant) -> Array[float]:
	if value is not Array:
		return []
	var arr := value as Array
	if arr.size() < 3 or arr.size() > 4:
		return []
	for i in arr.size():
		if not _valid_number(arr[i]):
			return []
	return [
		clampf(float(arr[0]), 0.0, 1.0),
		clampf(float(arr[1]), 0.0, 1.0),
		clampf(float(arr[2]), 0.0, 1.0),
	]


static func _write_zip_entry(packer: ZIPPacker, path: String, data: PackedByteArray) -> int:
	var err := packer.start_file(path)
	if err != OK:
		return err
	err = packer.write_file(data)
	if err != OK:
		packer.close_file()
		return err
	return packer.close_file()


static func _next_temp_path() -> String:
	_temp_counter += 1
	return "user://_hmp_tmp_%d_%d.hmp" % [Time.get_ticks_usec(), _temp_counter]
