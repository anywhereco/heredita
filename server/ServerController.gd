extends Node
class_name ServerController


var rooms: Dictionary[int, RoomServer]
var peer_rooms: Dictionary[int, int]
var ws_server := WSServer.new()
@onready var _peer_messages := PeerMessages.new(ws_server)

var bridge: Server2ServerBridge

var roomblocked_ips_file: FileAccess
var roomblocked_ips: Array
const ROOMBLOCKED_IPS_PATH: String = "roomblocked_ips.txt"


func _ready() -> void:
	load_roomblocked_ips()
	bridge = Server2ServerBridge.new(self)
	add_child(bridge)
	add_child(ws_server)
	ws_server.text_data.connect(_text_data)
	ws_server.binary_message.connect(_binary_message)
	ws_server.connected.connect(_connected)
	ws_server.closed.connect(_closed)


const MAX_PASSWORD_LENGTH := 128
const MAX_PLAYER_LIMIT := 256

func load_roomblocked_ips() -> void:
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(ROOMBLOCKED_IPS_PATH) else FileAccess.WRITE_READ
	roomblocked_ips_file = FileAccess.open(ROOMBLOCKED_IPS_PATH, mode)
	if roomblocked_ips_file == null:
		push_warning("Could not open %s (error %d)" % [ROOMBLOCKED_IPS_PATH, FileAccess.get_open_error()])
		roomblocked_ips = []
		return
	roomblocked_ips = []
	for line: String in roomblocked_ips_file.get_as_text().split("\n", false):
		var trimmed := line.strip_edges()
		if trimmed and trimmed not in roomblocked_ips:
			roomblocked_ips.append(trimmed)
	roomblocked_ips_file.seek_end()


func roomblock(ip: String) -> void:
	if ip.is_empty() or ip in roomblocked_ips:
		return
	roomblocked_ips.append(ip)
	if roomblocked_ips_file != null:
		roomblocked_ips_file.store_line(ip)
		roomblocked_ips_file.flush()


func new_room_id() -> int:
	var id := randi()
	while id in rooms:
		id = randi()
	return id


func create_room(data: Dictionary = {}, map_data: PackedByteArray = PackedByteArray()) -> int:
	var deserialized := MapData.deserialize(map_data, true)
	if deserialized == null:
		return -1
	var id := new_room_id()
	var room := Room.new()
	room.map = deserialized
	room.apply_details(data)
	for key: String in data:
		if key == "password":
			if data[key] is String:
				room.password = (data[key] as String).left(MAX_PASSWORD_LENGTH)
		elif key == "player_cap":
			var raw_cap: Variant = data[key]
			if Verify.is_numeric(raw_cap):
				@warning_ignore("unsafe_call_argument")
				var cap := float(raw_cap)
				if is_finite(cap):
					room.player_limit = clampi(int(cap), 1, MAX_PLAYER_LIMIT)
	var room_server := RoomServer.new()
	room_server.room = room
	rooms[id] = room_server
	add_child(room_server)
	return id


func close_room(id: int) -> void:
	if not rooms.has(id):
		return
	var room_server := rooms[id]
	rooms.erase(id)
	for peer_id: int in peer_rooms.keys():
		if peer_rooms[peer_id] == id:
			peer_rooms.erase(peer_id)
	room_server.close_room()


func _room_find_id(room: RoomServer) -> Variant:
	return rooms.find_key(room)


func _connected(peer_id: int) -> void:
	ws_server.send_targeted_event(peer_id, "_is2_handshake")
	var json := await _peer_messages.text(peer_id)
	if ISUtil.valid_event_is(json, "_is2_room_info"):
		if not json.val().has("details") or not Verify.is_numeric(json.val()["details"]):
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failure")
			return
		@warning_ignore("unsafe_call_argument")
		var rid := int(json.val()["details"])
		if not rooms.has(rid):
			ws_server.close(peer_id, ISUtil.CloseCode.ROOM_NOT_FOUND, "Room does not exist")
			return
		peer_rooms[peer_id] = rid
		var r := rooms[rid]
		r._connected(peer_id)
		return
	elif ISUtil.valid_event_is(json, "_is2_create_room"):
		if ws_server.peer_ip(peer_id) in roomblocked_ips:
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Unable to create room")
			return
		if not json.val().has("details") or json.val()["details"] is not Dictionary:
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failure")
			return
		ws_server.set_peer_binary_allowed(peer_id, true)
		var msg := await _peer_messages.binary(peer_id, ISUtil.BinaryEvents.SYNC_MAP)
		ws_server.set_peer_binary_allowed(peer_id, false)
		if msg.get("event") != ISUtil.BinaryEvents.SYNC_MAP:
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Expected a map")
			return
		@warning_ignore("unsafe_call_argument")
		var rid := create_room(json.val()["details"], msg["data"])
		if rid == -1:
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Invalid map data")
			return
		peer_rooms[peer_id] = rid
		var r := rooms[rid]
		r._connected(peer_id, true, rid)
		return
	ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failuree")


func _text_data(peer_id: int, data: Dictionary) -> void:
	if peer_id in peer_rooms:
		var rid := peer_rooms[peer_id]
		if not rooms.has(rid):
			peer_rooms.erase(peer_id)
			return
		rooms[rid]._text_data(peer_id, data)
	else:
		var data_json := Result.ok(data)
		if not (
			ISUtil.valid_event_is(data_json, "_is2_room_info")
			or ISUtil.valid_event_is(data_json, "_is2_create_room")
		):
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failured")


func _binary_message(
	peer_id: int, event: int, player_id: int, flags: int, details: PackedByteArray
) -> void:
	if peer_id in peer_rooms:
		var rid := peer_rooms[peer_id]
		if not rooms.has(rid):
			peer_rooms.erase(peer_id)
			return
		rooms[rid]._binary_message(peer_id, event, player_id, flags, details)
	else:
		if not event in ISUtil.BinaryEvents.values():  # TODO probably needs to be only the map events
			ws_server.close(peer_id, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failurec")


func _closed(peer_id: int, code: int, reason: String) -> void:
	if peer_id in peer_rooms:
		var rid := peer_rooms[peer_id]
		peer_rooms.erase(peer_id)
		if rooms.has(rid):
			rooms[rid]._closed(peer_id, code, reason)
