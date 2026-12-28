extends ImagePickerButton
class_name MapPickerButton

var map := ReactiveMapData.new(null)

func _on_file_selected_html5(file: HTML5FileHandle) -> void:
	var res := await _file_handle_to_map(file)
	if not is_inside_tree():
		return
	if res.is_err():
		var code: int = res.err_code() as int
		if code < 0:
			_err_text(tr(MapFileIO.error_message_key(-code)))
		else:
			_err(code as PickedImageError)
		return
	map.value = res.val()
	image.value = res.val().image
	_new_image(file.name)
	_mark_local_picked()


func _mark_local_picked() -> void:
	if get_parent() != null and get_parent().get_parent() != null:
		var gallery := get_parent().get_parent().find_child("Gallery", true, false)
		if gallery is ImagePickingCoordinator:
			(gallery as ImagePickingCoordinator).current_picked = "local"


func _on_file_selected(path: String) -> void:
	var fmt := path.get_extension().to_lower()
	var _map: MapData
	if fmt in ["hmp", "map"]:
		var result := MapFileIO.load_from_file(path)
		if result.is_err():
			_err_text(tr(MapFileIO.error_message_key(result.err_code() as int)))
			return
		_map = result.val()
	else:
		var res := _bytes_to_image(fmt, FileAccess.get_file_as_bytes(path))
		if res.is_err():
			_err(res.err_code() as int)
			return
		_map = MapData.new()
		_map.image = res.val()
	map.value = _map
	image.value = _map.image
	_new_image(path.get_file())
	_mark_local_picked()


func _file_handle_to_map(file: HTML5FileHandle) -> Result:
	var fmt := file.name.get_extension().to_lower()
	var buf := await file.as_buffer()
	var _map: MapData
	if fmt in ["hmp", "map"] or HmpFile.is_hmp_buffer(buf) or MapData.is_legacy_map_buffer(buf):
		var result := MapFileIO.load_from_buffer(buf, fmt)
		if result.is_err():
			# Negative error code signals a MapFileIO.LoadError to _on_file_selected_html5
			return Result.err(-(result.err_code() as int))
		_map = result.val()
	else:
		var get_image := await _file_handle_to_image(file)
		if get_image.is_ok():
			_map = MapData.new()
			_map.image = get_image.val()
		else:
			return get_image
	return Result.ok(_map)


func _ready() -> void:
	allow_maps = true
	allow_svgs = false
	super()
