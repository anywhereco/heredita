class_name FilePrompter

static var default_locations: Dictionary[String, String] = {} #TODO: make this save between sessions

## Open a save dialog.
## Root is the parent of the dialog (on desktop).
## Type is a category used to save default directories between dialogs.
static func save(root: Node, buffer: PackedByteArray, default_filename: String, type: String = "", mime: String = "text/plain") -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.download_buffer(buffer, default_filename, mime)
	else:
		var file_dialog := FileDialog.new()
		file_dialog.use_native_dialog = true
		file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		if type in default_locations:
			print(default_locations[type])
			file_dialog.current_dir = default_locations[type]
			print(file_dialog.current_dir)
		file_dialog.current_file = default_filename
		file_dialog.file_selected.connect(
			func(path: String) -> void:
				_on_save_file_selected(path, buffer, type)
				file_dialog.queue_free()
		)
		file_dialog.canceled.connect(file_dialog.queue_free)
		root.add_child(file_dialog, false, root.INTERNAL_MODE_BACK)
		file_dialog.popup_centered(file_dialog.min_size)
		
static func _on_save_file_selected(path: String, buffer: PackedByteArray, type: String) -> void:
	default_locations[type] = path.get_base_dir()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("FilePrompter: failed to open '%s' for writing (error %d)" % [path, FileAccess.get_open_error()])
		return
	file.store_buffer(buffer)
	if file.get_error() != OK:
		push_error("FilePrompter: failed to write '%s' (error %d)" % [path, file.get_error()])


class _DialogResult:
	extends RefCounted
	signal done(path: String)


class _WebDialogResult:
	extends RefCounted
	signal done(handle: HTML5FileHandle)


static func load_file(root: Node, filter: PackedStringArray, filter_web: PackedStringArray, type: String = "") -> Dictionary:
	if OS.has_feature("web"):
		var web_file_dialog := HTML5FileDialog.new()
		web_file_dialog.file_mode = HTML5FileDialog.FileMode.OPEN_FILE
		web_file_dialog.filters = filter_web
		var web_result := _WebDialogResult.new()
		web_file_dialog.file_selected.connect(func(h: HTML5FileHandle) -> void: web_result.done.emit(h))
		web_file_dialog.canceled.connect(func() -> void: web_result.done.emit(null))
		web_file_dialog.tree_exiting.connect(func() -> void: web_result.done.emit(null))
		root.add_child(web_file_dialog, false, root.INTERNAL_MODE_BACK)
		web_file_dialog.register()
		web_file_dialog.show()
		var handle: HTML5FileHandle = await web_result.done
		if handle == null:
			if is_instance_valid(web_file_dialog):
				web_file_dialog.queue_free()
			return {}
		var ext := handle.name.get_extension().to_lower()
		if ext.is_empty():
			ext = convert_mime(handle.mime_type)
		var buf := await handle.as_buffer()
		if is_instance_valid(web_file_dialog):
			web_file_dialog.queue_free()
		return { buffer = buf, extension = ext, filename = handle.name }
	else:
		var file_dialog := FileDialog.new()
		file_dialog.use_native_dialog = true
		file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		file_dialog.access = FileDialog.ACCESS_FILESYSTEM
		file_dialog.filters = filter
		if type in default_locations:
			file_dialog.current_dir = default_locations[type]
		var result := _DialogResult.new()
		file_dialog.file_selected.connect(func(p: String) -> void: result.done.emit(p))
		file_dialog.canceled.connect(func() -> void: result.done.emit(""))
		file_dialog.tree_exiting.connect(func() -> void: result.done.emit(""))
		root.add_child(file_dialog, false, root.INTERNAL_MODE_BACK)
		file_dialog.popup_centered(file_dialog.min_size)
		var path: String = await result.done
		if is_instance_valid(file_dialog):
			file_dialog.queue_free()
		if path.is_empty():
			return {}
		default_locations[type] = path.get_base_dir()
		return { buffer = FileAccess.get_file_as_bytes(path), extension = path.get_extension().to_lower(), filename = path.get_file() }

static func convert_mime(mime_type: String) -> String:
	# Converts a MIME type to an extension
	var parts := mime_type.rsplit("/", true, 1)
	if parts.size() < 2:
		return ""
	return parts[1].get_slice("+", 0).to_lower()
