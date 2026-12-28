class_name MapFileIO
extends RefCounted

## Thin adapter between Heredita's in-memory MapData and on-disk map formats
## (.hmp via HmpFile, legacy .map via MapData, and plain images).

enum LoadError {
	OK,
	IO_ERROR,
	INVALID_FORMAT,
	MISSING_REQUIRED_FILE,
	INVALID_VERSION,
	UNSUPPORTED_VERSION,
	INVALID_BASEMAP,
	INVALID_JSON,
}


static func current_editor_string() -> String:
	var version: String = str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	return "Heredita %s" % version


static func error_message_key(code: int) -> String:
	match code:
		LoadError.UNSUPPORTED_VERSION:
			return "mapper/map.error.unsupported_version"
		LoadError.INVALID_VERSION:
			return "mapper/map.error.invalid_version"
		LoadError.MISSING_REQUIRED_FILE:
			return "mapper/map.error.missing_file"
		LoadError.INVALID_BASEMAP:
			return "mapper/map.error.invalid_basemap"
		LoadError.INVALID_JSON:
			return "mapper/map.error.invalid_json"
		LoadError.IO_ERROR:
			return "mapper/map.error.io"
		_:
			return "mapper/map.error.invalid_format"


static func to_hmp(map_data: MapData) -> HmpFile:
	var hmp := HmpFile.new()
	var editor := current_editor_string()
	hmp.created_with = map_data.created_with if not map_data.created_with.is_empty() else editor
	hmp.last_edited_with = editor
	hmp.pixel_size = clampf(map_data.pixel_size, HmpFile.MIN_PIXEL_SIZE, HmpFile.MAX_PIXEL_SIZE)
	hmp.h_wrap = map_data.hwrap
	hmp.v_wrap = map_data.vwrap

	if not map_data.hmp_extras.is_empty():
		var minor: int = int(map_data.hmp_extras.get("version_minor", HmpFile.FORMAT_MINOR))
		hmp.version_minor = maxi(minor, HmpFile.FORMAT_MINOR)
		if map_data.hmp_extras.get("extra_data_fields") is Dictionary:
			hmp.extra_data_fields = (map_data.hmp_extras["extra_data_fields"] as Dictionary).duplicate(true)
		if map_data.hmp_extras.get("extra_marking_types") is Dictionary:
			hmp.extra_marking_types = (map_data.hmp_extras["extra_marking_types"] as Dictionary).duplicate(true)
		if map_data.hmp_extras.get("extra_files") is Dictionary:
			for path: Variant in (map_data.hmp_extras["extra_files"] as Dictionary).keys():
				var content: Variant = (map_data.hmp_extras["extra_files"] as Dictionary)[path]
				if path is String and content is PackedByteArray:
					hmp.extra_files[path] = content

	if map_data.image != null:
		if map_data.image.get_format() != Image.FORMAT_RGBA8:
			var img_copy := map_data.image.duplicate() as Image
			img_copy.convert(Image.FORMAT_RGBA8)
			hmp.basemap = img_copy
		else:
			hmp.basemap = map_data.image

	if map_data.calendar != null:
		var cal_json := map_data.calendar.to_json()
		hmp.calendar = {
			"minutes_per_year": float(cal_json["minutes_per_year"]),
			"year": int(cal_json["year"]),
			"month": int(cal_json["month"]),
			"day": int(cal_json["day"]),
			"hour": int(cal_json["hour"]),
			"minute": int(cal_json["minute"]),
			"second": float(cal_json["second"]),
			"paused": bool(cal_json["paused"]),
		}

	# Group markings by type and ensure unique valid Identifiers
	var used_marking_ids: Dictionary[String, bool] = {}
	for mtype: String in HmpFile.MARKING_TYPES:
		hmp.markings[mtype] = []
	for marking: Dictionary in map_data.markings:
		var mtype: String = String(marking.get("marking_type", ""))
		if mtype not in HmpFile.MARKING_TYPES:
			continue
		var id := _ensure_unique_id(String(marking.get("id", "")), used_marking_ids, "m_")
		var raw_color: Array = marking.get("color", [1.0, 1.0, 1.0])
		var color: Array[float] = [
			clampf(float(raw_color[0]), 0.0, 1.0),
			clampf(float(raw_color[1]), 0.0, 1.0),
			clampf(float(raw_color[2]), 0.0, 1.0),
		]
		var raw_pos: Array = marking.get("position", [0.0, 0.0])
		hmp.markings[mtype].append({
			"id": id,
			"position": [float(raw_pos[0]), float(raw_pos[1])],
			"scale": clampf(float(marking.get("scale", 1.0)), HmpFile.MIN_MARKING_SCALE, HmpFile.MAX_MARKING_SCALE),
			"rotation": float(marking.get("rotation", 0.0)),
			"color": color,
			"name": String(marking.get("name", "")).left(HmpFile.MAX_MARKING_NAME_LENGTH),
		})

	# Convert texts
	var used_text_ids: Dictionary[String, bool] = {}
	for label: Dictionary in map_data.texts.serialize():
		var id := _ensure_unique_id(String(label.get("id", "")), used_text_ids, "t_")
		hmp.texts.append({
			"id": id,
			"text": String(label.get("text", "")),
			"size": float(label.get("size", HmpFile.DEFAULT_TEXT_SIZE)),
			"color": (label.get("color", [1.0, 1.0, 1.0]) as Array).duplicate(),
			"points": (label.get("points", []) as Array).duplicate(true),
		})

	# Convert overlays
	var used_overlay_ids: Dictionary[String, bool] = {}
	for overlay: Dictionary in map_data.overlays.serialize():
		var id := _ensure_unique_id(String(overlay.get("id", "")), used_overlay_ids, "ov_")
		var png: Variant = overlay.get("image")
		if png is not PackedByteArray or (png as PackedByteArray).is_empty():
			continue
		hmp.overlays.append({
			"id": id,
			"name": String(overlay.get("name", "")).left(HmpFile.MAX_OVERLAY_NAME_LENGTH),
			"opacity": clampf(float(overlay.get("opacity", HmpFile.DEFAULT_OVERLAY_OPACITY)), 0.0, 1.0),
			"filtering_mode": String(overlay.get("filter", HmpFile.DEFAULT_OVERLAY_FILTER)),
			"png": png as PackedByteArray,
		})

	return hmp


static func from_hmp(hmp: HmpFile) -> MapData:
	var md := MapData.new()
	md.image = hmp.basemap
	md.map_width = md.image.get_size().x
	md.created_with = hmp.created_with
	md.pixel_size = hmp.pixel_size
	md.hwrap = hmp.h_wrap
	md.vwrap = hmp.v_wrap
	if (
		hmp.version_minor > HmpFile.FORMAT_MINOR
		or not hmp.extra_data_fields.is_empty()
		or not hmp.extra_marking_types.is_empty()
		or not hmp.extra_files.is_empty()
	):
		md.hmp_extras = {
			"version_minor": hmp.version_minor,
			"extra_data_fields": hmp.extra_data_fields.duplicate(true),
			"extra_marking_types": hmp.extra_marking_types.duplicate(true),
			"extra_files": hmp.extra_files.duplicate(true),
		}

	var cal := Calendar.from_json_safe(hmp.calendar)
	md.calendar = cal if cal != null else MapData.DEFAULT_CALENDAR.dupe()

	# Flatten markings back into MapData's flat array format
	for mtype: String in HmpFile.MARKING_TYPES:
		var list: Array = hmp.markings.get(mtype, [])
		for entry: Variant in list:
			if entry is not Dictionary:
				continue
			var item := (entry as Dictionary).duplicate(true)
			item["marking_type"] = mtype
			md.markings.append(item)

	# Load texts (also enforces MapTextData.ensure_minimum_length)
	md.texts.load_labels(hmp.texts, Vector2(md.image.get_size()))

	# Load overlays (maps filtering_mode -> filter, png -> image)
	var overlay_dicts: Array = []
	for ov: Dictionary in hmp.overlays:
		overlay_dicts.append({
			"id": ov["id"],
			"name": ov["name"],
			"opacity": ov["opacity"],
			"filter": ov["filtering_mode"],
			"image": ov["png"],
		})
	md.overlays.load_overlays(overlay_dicts)

	return md


static func save_hmp_buffer(map_data: MapData) -> PackedByteArray:
	return to_hmp(map_data).write_to_buffer()


static func save_hmp_file(map_data: MapData, path: String) -> HmpFile.HmpError:
	return to_hmp(map_data).write_to_file(path)


static func load_from_file(path: String) -> Result:
	if not FileAccess.file_exists(path):
		return Result.err(LoadError.IO_ERROR)
	var ext := path.get_extension().to_lower()
	if ext == "hmp":
		var res := HmpFile.read_from_file(path)
		if res.is_err():
			push_warning("MapFileIO: Failed to read .hmp '%s': %s" % [path, res.error_detail])
			return Result.err(_map_hmp_error(res.error))
		return Result.ok(from_hmp(res.file))
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return Result.err(LoadError.IO_ERROR)
	return load_from_buffer(bytes, ext)


static func load_from_buffer(buffer: PackedByteArray, format_hint: String = "") -> Result:
	if buffer.is_empty():
		return Result.err(LoadError.INVALID_FORMAT)
	var fmt := format_hint.to_lower()
	if HmpFile.is_hmp_buffer(buffer) or fmt == "hmp":
		var res := HmpFile.read_from_buffer(buffer)
		if res.is_err():
			push_warning("MapFileIO: Failed to read .hmp buffer: %s" % res.error_detail)
			return Result.err(_map_hmp_error(res.error))
		return Result.ok(from_hmp(res.file))
	if MapData.is_legacy_map_buffer(buffer) or fmt == "map":
		var legacy := MapData.read_from_buffer(buffer)
		if legacy.is_err():
			return Result.err(LoadError.INVALID_FORMAT)
		return Result.ok(legacy.val())
	var img_res := MapData._bytes_to_image(
		fmt, buffer, Vector2i(MapData.MAX_IMAGE_SIDE, MapData.MAX_IMAGE_SIDE), MapData.MAX_IMAGE_PIXELS
	)
	if img_res.is_ok():
		var md := MapData.new()
		md.image = img_res.val()
		md.map_width = md.image.get_size().x
		return Result.ok(md)
	return Result.err(LoadError.INVALID_FORMAT)


static func _map_hmp_error(err: HmpFile.HmpError) -> LoadError:
	match err:
		HmpFile.HmpError.OK:
			return LoadError.OK
		HmpFile.HmpError.IO_ERROR:
			return LoadError.IO_ERROR
		HmpFile.HmpError.MISSING_REQUIRED_FILE:
			return LoadError.MISSING_REQUIRED_FILE
		HmpFile.HmpError.INVALID_VERSION:
			return LoadError.INVALID_VERSION
		HmpFile.HmpError.UNSUPPORTED_VERSION:
			return LoadError.UNSUPPORTED_VERSION
		HmpFile.HmpError.INVALID_BASEMAP:
			return LoadError.INVALID_BASEMAP
		HmpFile.HmpError.INVALID_JSON:
			return LoadError.INVALID_JSON
		_:
			return LoadError.INVALID_FORMAT


static func _ensure_unique_id(raw: String, used: Dictionary[String, bool], fallback_prefix: String) -> String:
	var candidate := raw if HmpFile.is_valid_identifier(raw) else HmpFile.sanitize_identifier(raw, fallback_prefix)
	var base := candidate
	var suffix := 1
	while used.has(candidate):
		var suffix_str := "_%d" % suffix
		candidate = base.left(HmpFile.MAX_IDENTIFIER_LENGTH - suffix_str.length()) + suffix_str
		suffix += 1
	used[candidate] = true
	return candidate
