extends FunctionalMenuButton

const FLOPPY = preload("res://assets/icons/floppy.svg")
const IMAGE = preload("res://assets/icons/image.svg")
const OPENFOLDER = preload("res://assets/icons/openfolder.svg")


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if State.player.privileged():
		entry("mapper/map.save", FLOPPY,
			func() -> void:
				var data: MapData = Map._instance.get_data()
				var buffer := MapFileIO.save_hmp_buffer(data)
				FilePrompter.save(self, buffer, "saved_map.hmp", "map", "application/octet-stream")
		)
		
	entry("mapper/map.export", IMAGE,
		func() -> void:
			var img: Image = Map._instance.get_map_as_image()
			var buffer := img.save_png_to_buffer()
			FilePrompter.save(self, buffer, "saved_map.png", "map_export", "image/png")
	)
	
	if State.player.privileged():
		seperator()
		entry("mapper/map.load", OPENFOLDER, load_map)
	super()
	

func load_map() -> void:
	var map_file := await FilePrompter.load_file(self, ImagePickerButton.NO_SVG_MAP_FILTER, ImagePickerButton.NO_SVG_MAP_FILTER_WEB, "map")
	if map_file.is_empty() or not is_inside_tree() or not is_instance_valid(State.client):
		return
	if State.player == null or not State.player.privileged():
		return
	var map_buffer: PackedByteArray = map_file["buffer"]
	var map_ext: String = map_file["extension"]
	var map := MapFileIO.load_from_buffer(map_buffer, map_ext)
	if map.is_ok():
		State.client.send("load_map")
		@warning_ignore("unsafe_call_argument")
		State.client.chunk_sender.send(ISUtil.BinaryEvents.FORCE_RESYNC_MAP, -1, map.val().serialize())
	else:
		InfoPrompt.prompt(MapFileIO.error_message_key(map.err_code() as int))
