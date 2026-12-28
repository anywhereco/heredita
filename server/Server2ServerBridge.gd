class_name Server2ServerBridge
extends Node

static var event_id := 0

var timeout: float = 0

var socket := WebSocketPeer.new()
var controller: ServerController

signal token_verification(for_id: int, res: Result)


static func get_event_id() -> int:
	event_id += 1
	return event_id


func _configure_socket(ws: WebSocketPeer) -> void:
	ws.outbound_buffer_size = ISUtil.BUFFER_SIZE_KB * 1024
	ws.inbound_buffer_size = ISUtil.BUFFER_SIZE_KB * 1024


func _init(_controller: ServerController) -> void:
	controller = _controller
	_configure_socket(socket)
	print("connecting to pyserver")
	socket.connect_to_url("ws" + Statics.HEREDITA_URL.right(-4) + "/__internal__heredita__/s2s")


func get_msg() -> Variant:
	var pkt := socket.get_packet().get_string_from_utf8()
	return JSON.parse_string(pkt)


func poll(delta: float) -> void:
	timeout -= delta
	if socket.get_ready_state() != socket.STATE_CLOSED:
		socket.poll()
	elif timeout <= 0:
		socket = WebSocketPeer.new()
		_configure_socket(socket)
		print("connecting to pyserver")
		socket.connect_to_url("ws" + Statics.HEREDITA_URL.right(-4) + "/__internal__heredita__/s2s")
		timeout = 5.0
	while socket.get_ready_state() == socket.STATE_OPEN and socket.get_available_packet_count():
		_poll_loop()


func _poll_loop() -> void:
	var message: Variant = get_msg()
	if message is not Dictionary:
		return
	if not message.has("event"):
		return
	match message["event"]:
		"key":
			send_event("key_of", {"key": Statics.S2S_KEY})
		"roomlist":
			var rooms_json: Dictionary = {}
			for room in controller.rooms:
				rooms_json[room] = controller.rooms[room].room.to_json_for_server()
			send_event("roomlist_response", {"rooms": rooms_json})
		"validated":
			if (
				message.has("eid")
				and message.has("user_id")
				and message.has("user")
				and message.has("rank")
			):
				@warning_ignore("unsafe_call_argument")
				token_verification.emit(
					message.eid,
					Result.ok(
						UserPartial.new(
							message.user_id, message.user, UserEnums.string_to_rank(message.rank)
						)
					)
				)
		"invalid_token":
			if message.has("eid"):
				token_verification.emit(message.eid, Result.err(-1))


func send_event(event: String, content: Dictionary[String, Variant]) -> int:
	content["event"] = event
	var eid := get_event_id()
	content["eid"] = eid
	if socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return eid
	socket.send_text(JSON.stringify(content))
	return eid


func validate_token_request(token: String) -> int:
	return send_event("validate", {"token": token})


func new_server(room: Room, rid: int) -> void:
	send_event("new_room", {"room": room.to_json_for_server(), "date": room.map.calendar.primary_string(), "rid": str(rid)})


func _process(delta: float) -> void:
	poll(delta)
