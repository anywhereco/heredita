extends VBoxContainer

const GALLERY := preload("res://scenes/main_menu/pages/room_list/new_room/gallery/Gallery.tscn")

## When the gallery is made, *the same mapdata* is sent to it!!
#eventually this will be an actual Map object
var map := ReactiveMapData.new(_load_default_map())
var _image: Image = null
@onready var roomname: LineEdit = %Name


static func _load_default_map() -> MapData:
	var result := MapFileIO.load_from_file("res://assets/map/maps/map.hmp")
	if result.is_ok():
		return result.val() as MapData
	push_error("Failed to load default map (error %s)" % str(result.err_code()))
	var fallback := MapData.new()
	fallback.image = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	fallback.map_width = 1
	return fallback


func change_map_data(_map: ReactiveMapData) -> void:
	if _image != map.value.image:
		%Map.texture = ImageTexture.create_from_image(_map.value.image)
	%Map.texture = ImageTexture.create_from_image(_map.value.image)


func _ready() -> void:
	roomname.max_length = Room.MAX_NAME_LENGTH
	roomname.text = tr("roomcreate/name")
	map.value_changed.connect(change_map_data)
	change_map_data(map)
	var tag_picker: RoomTagPicker = %Tags
	_suggest_era(map)
	map.value_changed.connect(_suggest_era)
	%ChangeMap.pressed.connect(change_map)
	%Create.pressed.connect(create_room)
	@warning_ignore("unsafe_call_argument")
	var ppu := find_child("PPUValue", true, false)
	if ppu != null:
		ppu.setup(map)
	var wrap := find_child("WrapValue", true, false)
	if wrap != null:
		wrap.setup(map)


## The default calendar's year wasn't picked by anyone, so don't name an era for it
func _suggest_era(new_map: ReactiveMapData) -> void:
	var year := new_map.value.calendar.year
	var tag_picker: RoomTagPicker = %Tags
	tag_picker.set_year(null if year == MapData.DEFAULT_CALENDAR.year else year)


func change_map() -> void:
	var prompt_res := Prompts.new_fullscreen_prompt()
	if prompt_res.is_err():
		return
	hide()
	var prompt: PromptInstance = prompt_res.val()
	var gallery := GALLERY.instantiate()
	gallery.find_child("MapPickerButton").map = map
	prompt.prompt_closed.connect(show)
	prompt.add_child(gallery)


func create_room() -> void:
	var create_dict: Dictionary = {}
	if not %Name.text:
		InfoPrompt.prompt("roomcreate/name.empty")
		return
	create_dict["name"] = %Name.text
	create_dict["description"] = %Description.text
	create_dict["password"] = %Password.text
	create_dict["player_cap"] = %PlayerCap.value
	var tag_picker: RoomTagPicker = %Tags
	create_dict["tags"] = tag_picker.selected_tags()
	create_dict["custom_tags"] = tag_picker.custom_tags()
	create_dict["era_override"] = tag_picker.era_override()
	var map_object := map.value
	var prompt := Prompts.get_prompt_in(self)
	if prompt != null:
		Prompts.close_prompt(prompt.idx)
	RoomHandler._instance.join_room("", create_dict, map_object)
