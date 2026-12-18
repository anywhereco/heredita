extends VBoxContainer

@onready var name_input: LineEdit = %Name
@onready var description_input: TextEdit = %Description
@onready var tag_picker: RoomTagPicker = %Tags


func _ready() -> void:
	var room := State.room
	name_input.max_length = Room.MAX_NAME_LENGTH
	name_input.text = room.name
	description_input.text = room.description
	tag_picker.set_year(Map._instance.calendar.year)
	tag_picker.set_values(room.tags, room.custom_tags, room.era_override)
	%Back.pressed.connect(Prompts.close_top_prompt)
	%Save.pressed.connect(save)


func save() -> void:
	if name_input.text.strip_edges().is_empty():
		InfoPrompt.prompt("roomcreate/name.empty")
		return
	State.client.send(
		"room_details",
		{
			"name": name_input.text,
			"description": description_input.text,
			"tags": tag_picker.selected_tags(),
			"custom_tags": tag_picker.custom_tags(),
			"era_override": tag_picker.era_override()
		}
	)
	Prompts.close_top_prompt()
