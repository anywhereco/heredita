class_name RoomTemplate
extends PanelContainer

signal _readied

const ROOM_TEMPLATE = preload("uid://cfjumnaqf88s3")
const MAX_TITLE_WIDTH := 240.0  ## when there's a description to share the line with

var handler: RoomHandler

@export var lobby_id: String

@onready var join: Button = %Join
@onready var title: Label = %Title
@onready var description: Label = %Description
@onready var player_count: Label = %PlayerCount
@onready var friend_count: Label = %FriendCount
@onready var tag_list: HFlowContainer = %Tags
@onready var lock: TextureRect = %Lock
@onready var year_label: Label = %Year
@onready var join_text: VBoxContainer = %Text
@onready var join_action: Label = %Action


static func of(
	handler_: RoomHandler,
	lobby_id_: String,
	title_: String,
	desc: String,
	players: int,
	max_players: int,
	locked: bool,
	year: String,
	friends: Array[Player],
	tags: Array[TagChip]
) -> RoomTemplate:
	var inst: RoomTemplate = ROOM_TEMPLATE.instantiate()
	inst._readied.connect(
		func() -> void:
			inst.handler = handler_
			inst.lobby_id = lobby_id_
			inst._set_heading(title_, desc)
			inst.year_label.text = year
			inst.year_label.visible = not year.is_empty()
			inst.lock.visible = locked
			if locked:
				# on the button, since the icon itself lets the mouse through
				inst.join.tooltip_text = "roomlist/room.locked"
			if players >= max_players:
				inst.join.disabled = true
				inst.join_action.text = "roomlist/room.full"
				inst.join_text.modulate.a = 0.5
			inst.player_count.text = "%d/%d" % [players, max_players]
			inst.friend_count.text = TranslationServer.translate_plural("roomlist/friend.count", "roomlist/friend.count_plural", friends.size()) 
			inst.friend_count.text %= friends.size()
			if friends.size() == 0:
				inst.friend_count.hide()
			for chip: TagChip in tags:
				inst.tag_list.add_child(chip)
			inst.tag_list.visible = not tags.is_empty()
	)
	return inst


## The title takes only the width it needs, leaving the rest of the line for the description
func _set_heading(title_: String, desc: String) -> void:
	title.text = title_
	description.text = desc.replace("\n", " ")
	description.visible = not desc.is_empty()
	if desc.is_empty():
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		return
	var width := title.get_theme_font("font").get_string_size(
		title_, HORIZONTAL_ALIGNMENT_LEFT, -1, title.get_theme_font_size("font_size")
	).x
	title.custom_minimum_size.x = minf(ceilf(width) + 1, MAX_TITLE_WIDTH)


func _ready() -> void:
	_readied.emit()
	join.pressed.connect(handler.join_room.bind(lobby_id))
