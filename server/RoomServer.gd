extends Node
class_name RoomServer

const NOT_VALID_PLAYER_ID = -3
const MAX_CHAT_LENGTH := 4000
const MAX_DICE_BOUND := 1_000_000
const MAX_MAP_SEND_QUEUE := 4
const RESYNC_COOLDOWN_MS := 5000
const MAX_PLAYER_ID := 32767

var rid: int = -1

var room: Room = null
@onready var server_controller: ServerController = get_parent()
@onready var ws_server: WSServer = get_parent().ws_server
@onready var _peer_messages := PeerMessages.new(ws_server)
var connected_peers: Dictionary[int, bool] = {}  #peers that have finished making a connection
var _pending_handshake_peers: Dictionary[int, bool] = {}
var _peer_to_player: Dictionary[int, int] = {}
var _pending_load_map: bool = false

var tasks: Array[Task] = []
var _map_send_queues: Dictionary[int, Array] = {}
var _last_resync_ms: Dictionary[int, int] = {}


const VERIFY_TIMEOUT_SECONDS := 30.0

func _get_verification(target_eid: int, peer_id: int = -1) -> Result:
	var pending := PendingVerification.new(target_eid, peer_id)
	var timer := get_tree().create_timer(VERIFY_TIMEOUT_SECONDS)
	timer.timeout.connect(pending.timed_out)
	server_controller.bridge.token_verification.connect(pending.received)
	ws_server.closed.connect(pending.peer_closed)
	var result: Result = await pending.done
	server_controller.bridge.token_verification.disconnect(pending.received)
	ws_server.closed.disconnect(pending.peer_closed)
	timer.timeout.disconnect(pending.timed_out)
	return result


class PendingVerification:
	extends RefCounted

	signal done(result: Result)

	var target_eid: int
	var peer_id: int

	func _init(eid: int, pid: int) -> void:
		target_eid = eid
		peer_id = pid

	func received(eid: int, result: Result) -> void:
		if eid == target_eid:
			done.emit(result)

	func peer_closed(id: int, _code: int, _reason: String) -> void:
		if peer_id != -1 and id == peer_id:
			done.emit(Result.err(ERR_CONNECTION_ERROR))

	func timed_out() -> void:
		done.emit(Result.err(ERR_TIMEOUT))


func peer_player_id(peer_id: int) -> int:
	return _peer_to_player.get(peer_id, -1)


func _on_peer_close(peer_id: int) -> void:
	ws_server.set_peer_binary_allowed(peer_id, false)
	_map_send_queues.erase(peer_id)
	_last_resync_ms.erase(peer_id)
	_pending_handshake_peers.erase(peer_id)
	var had_peer := connected_peers.erase(peer_id)
	var player_id := peer_player_id(peer_id)
	_peer_to_player.erase(peer_id)
	if room.map != null:
		room.map.map_player_pixels.erase(peer_id)
	if player_id != -1:
		room.player_ids_chronological.erase(player_id)
		room.players.erase(player_id)
		send_event("_is2_player_exit", player_id)
	if (had_peer or player_id != -1) and room.close_on_empty and not room.players.keys():
		var room_id: Variant = server_controller._room_find_id(self)
		if room_id is int and server_controller.rooms.has(room_id):
			server_controller.close_room(room_id as int)


func peer_close(peer_id: int, code := 1000, reason := "") -> void:
	ws_server.close(peer_id, code, reason)
	server_controller.peer_rooms.erase(peer_id)
	_on_peer_close(peer_id)


func send_event(event: String, details: Variant, origin_id := -1) -> Error:
	var payload := JSON.stringify({"event": event, "player_id": origin_id, "details": details})
	var last_error: Error = OK
	for player_id: int in room.players.keys():
		var peer_id: int = room.players.getv(player_id).peer_id
		var error := ws_server.send_text(peer_id, payload)
		if error != OK:
			last_error = error
	return last_error


func send_binary_event(event: int, details: PackedByteArray) -> Error:
	var player_ids := room.players.keys()
	if player_ids.is_empty():
		return OK
	if event in [ISUtil.BinaryEvents.SYNC_MAP, ISUtil.BinaryEvents.FORCE_RESYNC_MAP]:
		var compressed := details.compress(ISUtil.COMPRESSION_MODE)
		for player_id: int in player_ids:
			_queue_map_event(room.players.getv(player_id).peer_id, event, compressed, details.size())
		return OK
	var last_error: Error = OK
	for player_id: int in player_ids:
		var peer_id: int = room.players.getv(player_id).peer_id
		var error := ws_server.send_targeted_binary(peer_id, event, details)
		if error != OK:
			last_error = error
	return last_error


func _queue_map_event(
	peer_id: int, event: int, details: PackedByteArray, uncompressed_size: int = -1
) -> void:
	var compressed := details
	if uncompressed_size == -1:
		uncompressed_size = details.size()
		compressed = details.compress(ISUtil.COMPRESSION_MODE)
	if _map_send_queues.has(peer_id):
		var queue: Array = _map_send_queues[peer_id]
		if event == ISUtil.BinaryEvents.SYNC_MAP or event == ISUtil.BinaryEvents.FORCE_RESYNC_MAP:
			# Full map snapshot supersedes all queued snapshots and overlay deltas.
			queue.clear()
			queue.append([event, compressed, uncompressed_size])
			return
		if queue.size() == 1 and int(queue[0][0]) == ISUtil.BinaryEvents.FORCE_RESYNC_MAP and int(queue[0][2]) == -1:
			# A deferred full resync is already queued; it will capture the latest state when sent.
			return
		if queue.size() >= MAX_MAP_SEND_QUEUE:
			# Avoid silently dropping overlay updates; coalesce overflow into a deferred full resync.
			queue.clear()
			queue.append([ISUtil.BinaryEvents.FORCE_RESYNC_MAP, PackedByteArray(), -1])
			return
		queue.append([event, compressed, uncompressed_size])
		return
	_map_send_queues[peer_id] = [[event, compressed, uncompressed_size]]
	while _map_send_queues.has(peer_id) and not _map_send_queues[peer_id].is_empty():
		var packet: Array = _map_send_queues[peer_id].pop_front()
		var pkt_event := int(packet[0])
		var pkt_compressed: PackedByteArray = packet[1]
		var pkt_uncompressed := int(packet[2])
		if pkt_event == ISUtil.BinaryEvents.FORCE_RESYNC_MAP and pkt_uncompressed == -1:
			if room == null or room.map == null:
				continue
			var resync := room.map.serialize()
			pkt_uncompressed = resync.size()
			pkt_compressed = resync.compress(ISUtil.COMPRESSION_MODE)
		await ws_server.send_targeted_compressed_chunk_data(
			peer_id, pkt_event, pkt_compressed, pkt_uncompressed
		)
	_map_send_queues.erase(peer_id)


func update_player_status(player_id: int) -> void:
	send_event(
		"_is2_player_status_update",
		{"player_id": player_id, "status": room.players.getv(player_id).status}
	)


func update_player_operator_status(player_id: int) -> void:
	send_event(
		"_is2_player_operator_status_update",
		{"player_id": player_id, "operator": room.players.getv(player_id).operator}
	)


func sync_calendar() -> void:
	room.map.calendar.update_from_lpt = true
	send_event("calendar_sync", room.map.calendar.to_json())
	room.map.calendar.update_from_lpt = false


func close_room() -> void:
	for player_id: int in room.players.keys():
		@warning_ignore("unsafe_call_argument")
		ws_server.close(room.players.getv(player_id).peer_id)
	for pending_peer_id: int in _pending_handshake_peers.keys():
		ws_server.close(pending_peer_id)
	_pending_handshake_peers.clear()
	queue_free()


func _abort_handshake(peer_id: int, created: bool, code: int = -1, reason: String = "") -> void:
	_pending_handshake_peers.erase(peer_id)
	if code != -1:
		ws_server.close(peer_id, code, reason)
	if created and room.close_on_empty and room.players.keys().is_empty():
		var room_id: Variant = server_controller._room_find_id(self)
		if room_id is int and server_controller.rooms.has(room_id):
			server_controller.close_room(room_id as int)


func _connected(peer_id: int, created: bool = false, _rid: int = -1) -> void:
	_pending_handshake_peers[peer_id] = true
	if created:
		rid = _rid
	if room.players.size() >= room.player_limit:
		_abort_handshake(peer_id, created, ISUtil.CloseCode.ROOM_FULL, "The room is at maximum capacity.")
		return
	if ws_server.peer_ip(peer_id) in room.banned_ips:
		_abort_handshake(peer_id, created, ISUtil.CloseCode.BANNED_ON_JOIN, "You are banned from this room.")
		return
	room.id_iterator += 1
	if room.id_iterator > MAX_PLAYER_ID:
		room.id_iterator = 1
	var attempts_id := 0
	while room.id_iterator in room.players.keys():
		room.id_iterator += 1
		if room.id_iterator > MAX_PLAYER_ID:
			room.id_iterator = 1
		attempts_id += 1
		if attempts_id > MAX_PLAYER_ID:
			_abort_handshake(peer_id, created, ISUtil.CloseCode.ROOM_FULL, "The room is at maximum capacity.")
			return
	var player_id := room.id_iterator

	if created:
		ws_server.send_targeted_event(
			peer_id,
			"_is2_room_info",
			{"room_id": server_controller._room_find_id(self), "player_id": player_id}
		)
	else:
		ws_server.send_targeted_event(peer_id, "_is2_room_info", {"player_id": player_id})
	if room.password:
		ws_server.send_targeted_event(peer_id, "_is2_login")
		var attempts := 1
		while attempts <= 5:
			var password_json := await _peer_messages.text(peer_id)
			if not _pending_handshake_peers.has(peer_id):
				_abort_handshake(peer_id, created)
				return
			if not ISUtil.valid_event_is(password_json, "_is2_password_attempt") or not password_json.val().has("details"):
				_abort_handshake(peer_id, created, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failurea")
				return
			if password_json.is_err():
				_abort_handshake(peer_id, created, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failure")
				return
			if password_json.val()["details"] == room.password:
				ws_server.send_targeted_event(peer_id, "_is2_login_valid_password")
				break
			ws_server.send_targeted_event(peer_id, "_is2_login_invalid_password", 5 - attempts)
			attempts += 1
		if attempts > 5:
			_abort_handshake(peer_id, created, ISUtil.CloseCode.TOO_MANY_PASSWORD_ATTEMPTS, "Too many password attempts")
			return

	ws_server.send_targeted_event(peer_id, "_is2_username")
	var username_json := await _peer_messages.text(peer_id)
	if not _pending_handshake_peers.has(peer_id):
		_abort_handshake(peer_id, created)
		return
	var player: Player
	if (
		not ISUtil.valid_event_is(username_json, "_is2_username")
		or not username_json.val().has("details")
		or username_json.val()["details"] is not String
	):
		_abort_handshake(peer_id, created, ISUtil.CloseCode.REQUEST_REJECTED, "Protocol failureb")
		return
	else:
		player = Player.new(peer_id, {username = username_json.val()["details"], logged_in = false})

	if len(player.username) < 3 or len(player.username) > 20:
		_abort_handshake(peer_id, created, ISUtil.CloseCode.INVALID_USERNAME, "Invalid username")
		return

	if player.username in room.taken_usernames():
		_abort_handshake(peer_id, created, ISUtil.CloseCode.USERNAME_IN_USE, "Username in use")
		return

	ws_server.send_targeted_event(peer_id, "_is2_token")
	var token_json := await _peer_messages.text(peer_id)
	if not _pending_handshake_peers.has(peer_id):
		_abort_handshake(peer_id, created)
		return
	if not ISUtil.valid_event_is(token_json, "_is2_token") or not token_json.val().has("details"):
		_abort_handshake(peer_id, created, ISUtil.CloseCode.REQUEST_REJECTED, "Expected a token")
		return
	var token: Variant = token_json.val()["details"]
	if token == "" or token == null:
		player.logged_in = false
	elif token is not String:
		_abort_handshake(peer_id, created, ISUtil.CloseCode.INVALID_TOKEN, "Invalid token")
		return
	else:
		var eid := server_controller.bridge.validate_token_request(token as String)
		var result := await _get_verification(eid, peer_id)
		if not _pending_handshake_peers.has(peer_id):
			_abort_handshake(peer_id, created)
			return
		if result.is_err():
			_abort_handshake(peer_id, created, ISUtil.CloseCode.INVALID_TOKEN, "Invalid token")
			return
		else:
			player.logged_in = true
			player.username = result.val().username
			@warning_ignore("unsafe_call_argument")
			player.rank = UserEnums.variant_to_rank(result.val().rank)

	if room.players.size() >= room.player_limit:
		_abort_handshake(peer_id, created, ISUtil.CloseCode.ROOM_FULL, "The room is at maximum capacity.")
		return
	if ws_server.peer_ip(peer_id) in room.banned_ips:
		_abort_handshake(peer_id, created, ISUtil.CloseCode.BANNED_ON_JOIN, "You are banned from this room.")
		return
	if player.username in room.taken_usernames():
		_abort_handshake(peer_id, created, ISUtil.CloseCode.USERNAME_IN_USE, "Username in use")
		return

	_pending_handshake_peers.erase(peer_id)
	if created:
		player.operator = true
		room.creator_ip = ws_server.peer_ip(peer_id)

	room.players.setv(player_id, player)
	_peer_to_player[peer_id] = player_id

	ws_server.send_targeted_event(
		peer_id,
		"_is2_handshake_complete",
		room.details().merged({"players": room.player_info()})
	)
	send_event("_is2_player_join", {"player_id": player_id, "details": player.get_info()})

	if created:
		server_controller.bridge.new_server(room, rid)
	else:
		var serialized := room.map.serialize()
		_queue_map_event(peer_id, ISUtil.BinaryEvents.SYNC_MAP, serialized)
	
	
	room.map.calendar.update_from_lpt = true
	ws_server.send_targeted_event(peer_id, "calendar_sync", room.map.calendar.to_json())
	room.map.calendar.update_from_lpt = false

	room.player_ids_chronological.append(player_id)
	connected_peers[peer_id] = true
	ws_server.set_peer_binary_allowed(peer_id, true)


func parse_player_id(data: Variant) -> int:
	if not Verify.is_numeric(data):
		return NOT_VALID_PLAYER_ID
	@warning_ignore("unsafe_call_argument")
	return int(data)


func parse_event(data: Dictionary, peer_id: int) -> bool:
	if data.get("event") is not String:
		return false
	var sender_id := peer_player_id(peer_id)
	if not room.players.has(sender_id):
		return false
	var sender: Player = room.players.getv(sender_id)
	var event: String = data["event"]
	if event.begins_with("mod:"):
		if not (sender.rank >= UserEnums.Rank.MODERATOR):
			return false
	match event:
		"mod:roomblock_creator":
			var ip: String = room.creator_ip
			server_controller.roomblock(ip)
			return false
		"load_map":
			if sender.privileged() and not _pending_load_map:
				_pending_load_map = true
				var msg := await _peer_messages.binary(peer_id, ISUtil.BinaryEvents.FORCE_RESYNC_MAP)
				_pending_load_map = false
				if msg.get("event") != ISUtil.BinaryEvents.FORCE_RESYNC_MAP:
					return false #Dude. Uncool
				if not room.players.has(sender_id) or not (room.players.getv(sender_id) as Player).privileged():
					return false
				@warning_ignore("unsafe_call_argument")
				var new_map := MapData.deserialize(msg["data"], true)
				if new_map == null:
					return false
				room.map = new_map
				send_binary_event(ISUtil.BinaryEvents.FORCE_RESYNC_MAP, msg["data"])
			return false
		"map_update":
			if not data.get("details") is Dictionary:
				return false
			if data["details"].get("type") == "overlay":
				_dispatch_overlay_update(data["details"] as Dictionary, peer_id)
				return false
			var update := _apply_map_update(data["details"] as Dictionary, peer_id)
			if not update.is_empty():
				send_event("map_update", update, sender_id)
			return false
		"typing_status":
			var typing_raw: Variant = data.get("details")
			if not Verify.is_numeric(typing_raw):
				return false
			@warning_ignore("unsafe_call_argument")
			var typing_num := float(typing_raw)
			if not is_finite(typing_num):
				return false
			sender.status["typing"] = clampi(int(typing_num), 0, 1)
			update_player_status(sender_id)
			return false
		"change_rp_name":
			var rp_name: Variant = data.get("details")
			if rp_name is not String:
				return false
			if ISUtil.validate_rp_name(rp_name as String) or rp_name == "":  #allow blanking to reset
				sender.status["rp_name"] = rp_name
				update_player_status(sender_id)
			return false
		"map_resync":
			var now_ms := Time.get_ticks_msec()
			if _last_resync_ms.has(peer_id) and now_ms - _last_resync_ms[peer_id] < RESYNC_COOLDOWN_MS:
				return false
			_last_resync_ms[peer_id] = now_ms
			var serialized := room.map.serialize()
			_queue_map_event(peer_id, ISUtil.BinaryEvents.SYNC_MAP, serialized)
			return false
		"dice":
			var dice_details: Variant = data.get("details")
			if dice_details is not Dictionary:
				return false
			var settings: Variant = (dice_details as Dictionary).get("settings")
			var pos: Variant = (dice_details as Dictionary).get("position")
			if settings is not Dictionary or pos is not Array or (pos as Array).size() != 3:
				return false
			var raw_min: Variant = (settings as Dictionary).get("min")
			var raw_max: Variant = (settings as Dictionary).get("max")
			if (
				not Verify.is_numeric(raw_min)
				or not Verify.is_numeric(raw_max)
				or not Verify.array_is_type(pos as Array, TYPE_FLOAT)
			):
				return false
			@warning_ignore("unsafe_call_argument")
			var min_f := float(raw_min)
			@warning_ignore("unsafe_call_argument")
			var max_f := float(raw_max)
			if (
				not is_finite(min_f)
				or not is_finite(max_f)
				or min_f > max_f
				or min_f < -MAX_DICE_BOUND
				or max_f > MAX_DICE_BOUND
			):
				return false
			for coord: float in pos as Array:
				if not is_finite(coord):
					return false
			send_event(
				"dice_result",
				{
					"player_id": sender_id,
					"position": pos,
					"result": Dice.roll({"min": int(min_f), "max": int(max_f)}).to_data()
				}
			)
			return false
		"room_details":
			if data.get("details") is Dictionary and sender.privileged():
				room.apply_details(data["details"] as Dictionary)
				send_event("room_details", room.details())
			return false
		"calendar_sync":
			if sender.privileged() and data.get("details") is Dictionary:
				var tempcal := Calendar.from_json_safe(data["details"] as Dictionary)
				if tempcal == null:
					return false
				room.map.calendar = tempcal
				if room.map.calendar.year < -1_000_000_000:
					room.map.calendar.year = -1_000_000_000
				if room.map.calendar.year > 1_000_000_000:
					room.map.calendar.year = 1_000_000_000
				sync_calendar()
			return false
		"ban":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged_over(player):
				var banned_peer: int = player.peer_id
				room.banned_ips.append(ws_server.peer_ip(banned_peer))
				ws_server.close(banned_peer, ISUtil.CloseCode.BANNED, "Banned from this room")
			return false
		"kick":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged_over(player):
				var kicked_peer: int = player.peer_id
				ws_server.close(kicked_peer, ISUtil.CloseCode.KICKED, "Kicked from this room")
			return false
		"mute":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged_over(player):
				player.status["muted"] = true
				update_player_status(id)
			return false
		"unmute":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged_over(player):
				player.status["muted"] = false
				update_player_status(id)
			return false
		"make_operator":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged():
				player.operator = true
				update_player_operator_status(id)
			return false
		"remove_operator":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged_over(player) and player.operator:
				player.operator = false
				update_player_operator_status(id)
			return false
		"purge_player":
			var id := parse_player_id(data.get("details"))
			if id == NOT_VALID_PLAYER_ID or not room.players.has(id):
				return false
			var player: Player = room.players.getv(id)
			if sender.privileged_over(player):
				revert_peer_drawing(id)
			return false
		"chat_message":
			var msg: Variant = data.get("details")
			return (
				not sender.status.get("muted", false)
				and msg is String
				and (msg as String).length() <= MAX_CHAT_LENGTH
			)
		"player_update_request":
			return true

	#return value is true if it should be broadcasted to the rest of the server
	return false


func revert_peer_drawing(peer: int) -> void:
	var user: int = room.players.getv(peer).peer_id
	var pixel_list: PackedInt32Array = room.map.map_player_pixels.get(user, PackedInt32Array())
	for index in pixel_list:
		if room.map.map_last_painter[index] == user:
			@warning_ignore("integer_division")
			var x := index % room.map.map_width
			@warning_ignore("integer_division")
			var y := index / room.map.map_width
			room.map.image.set_pixel(x, y, Color.hex(room.map.map_last_color[index] & 0xFFFFFFFF))
			room.map.map_last_painter[index] = -2
	room.map.map_player_pixels.erase(user)

	send_binary_event(ISUtil.BinaryEvents.FORCE_RESYNC_MAP, room.map.serialize())


func _closed(peer_id: int, _code: int, _reason: String) -> void:
	_on_peer_close(peer_id)


func _text_data(peer_id: int, data: Dictionary) -> void:
	if connected_peers.has(peer_id):
		var data_json := Result.ok(data)
		if ISUtil.valid_event(data_json):
			@warning_ignore("unsafe_call_argument")
			if await parse_event(data_json.val(), peer_id):
				@warning_ignore("unsafe_call_argument")
				send_event(
					data_json.val()["event"], data_json.val().get("details"), peer_player_id(peer_id)
				)


func _apply_map_update(details: Dictionary, peer_id: int) -> Dictionary:
	if details.get("type") == "overlay":
		var player_id := peer_player_id(peer_id)
		if not room.players.has(player_id) or not room.players.getv(player_id).privileged():
			return {}
	if details.get("type") is String and details["type"] == "brush":
		var player_id := peer_player_id(peer_id)
		if not room.players.has(player_id):
			return {}
		if (
			not MapData._valid_color_array(details.get("paint_color"))
			or not MapData._valid_color_array(details.get("target_color"))
			or details.get("targeted") is not bool
		):
			return {}
		var player: Player = room.players.getv(player_id)
		if not player.privileged():
			var paint := ISUtil.to_color(details["paint_color"])
			var target := ISUtil.to_color(details["target_color"])
			if paint.a != 1.0 or (details["targeted"] and target.a != 1.0):
				return {}
	return room.map.apply_update(details, peer_id)


@warning_ignore("unused_parameter")
func _binary_message(
	peer_id: int, event: int, player_id: int, flags: int, details: PackedByteArray
) -> void:
	if not connected_peers.has(peer_id):
		return
	if event == ISUtil.BinaryEvents.BRUSH_UPDATE:
		var brush_data := ISUtil.decode_brush_update(details)
		if brush_data.is_empty():
			return
		if not _apply_map_update(brush_data, peer_id).is_empty():
			_broadcast_binary_to_others(peer_id, event, details)
	elif event == ISUtil.BinaryEvents.AVATAR_UPDATE:
		if details.size() != 41:
			return
		for offset in range(0, 40, 4):
			if not is_finite(details.decode_float(offset)):
				return
		_broadcast_binary_to_others(peer_id, event, details)
	elif event == ISUtil.BinaryEvents.OVERLAY_UPDATE:
		var sender: Player = room.players.getv(peer_player_id(peer_id))
		if sender == null or not sender.privileged():
			ws_server.send_targeted_event(peer_id, "overlay_rejected")
			return
		if details.size() > MapOverlayData.MAX_IMAGE_BYTES + 4096:
			ws_server.send_targeted_event(peer_id, "overlay_rejected")
			return
		var update: Variant = bytes_to_var(details)
		if not update is Dictionary or update.get("type") != "overlay":
			return
		_dispatch_overlay_update(update, peer_id)


func _dispatch_overlay_update(update: Dictionary, peer_id: int) -> void:
	var applied := _apply_map_update(update, peer_id)
	if applied.is_empty():
		ws_server.send_targeted_event(peer_id, "overlay_rejected")
		return
	var canonical := var_to_bytes(applied)
	var compressed := canonical.compress(ISUtil.COMPRESSION_MODE)
	for id: int in room.players.keys():
		_queue_map_event(
			room.players.getv(id).peer_id,
			ISUtil.BinaryEvents.OVERLAY_UPDATE,
			compressed,
			canonical.size()
		)


## overwrites the uid with the real sender's player_id so receivers can't be spoofed
func _broadcast_binary_to_others(sender_peer_id: int, event: int, details: PackedByteArray) -> void:
	var should_compress := details.size() > 64
	var sender_player_id := peer_player_id(sender_peer_id)
	var packet := ISUtil._create_binary(event, sender_player_id, details, should_compress)
	for player_id: int in room.players.keys():
		var peer_id: int = room.players.getv(player_id).peer_id
		if peer_id != sender_peer_id:
			ws_server.send_raw_binary(peer_id, packet)


func _ready() -> void:
	tasks.append(Task.new(sync_calendar, 5))

	## ctrl+k this to show the server map
	#var trect := TextureRect.new()
	#trect.texture = ImageTexture.create_from_image(room.map.image)
	#trect.scale = Vector2.ONE / 8
	#tasks.append(Task.new(func() -> void: trect.texture.update(room.map.image), 1))
	#add_child(trect)


func _process(delta: float) -> void:
	room.map.calendar.process(delta)
	for task in tasks:
		task.poll()
