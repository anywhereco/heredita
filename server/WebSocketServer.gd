extends Node
class_name WSServer

var PORT := 443

var x509_cert: X509Certificate = null
var private_key: CryptoKey = null
var tlsoptions: TLSOptions = null

const BUFFER_SIZE_KB := 2048
const MAX_TIMEOUT := 30.0
const MAX_ACCEPTS_PER_FRAME := 10

var _tcp_server: TCPServer = TCPServer.new()

var _peers: Dictionary[int, WebSocketPeer] = {}
var _peer_status: Dictionary[int, WebSocketPeer.State] = {}
## Will be empty if TLS is disabled.
var _peer_tls: Dictionary[int, StreamPeerTLS] = {}
var _pending_tls: Dictionary[int, StreamPeerTLS] = {}
var _pending_tls_timeouts: Dictionary[int, float] = {}
var _pending_tls_error_counts: Dictionary[int, int] = {}
var _peer_chunk_senders: Dictionary[int, ISUtil.ChunkSender] = {}
var _peer_chunk_receivers: Dictionary[int, ISUtil.ChunkReceiver] = {}
var _binary_allowed: Dictionary[int, bool] = {}

var last_peer_id := 1


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg.begins_with("--server-port="):
			PORT = int(arg.split("=", true, 1)[1])
		if arg.begins_with("--certificate-path="):
			x509_cert = X509Certificate.new()
			var x509_err := x509_cert.load(arg.split("=", true, 1)[1])
			if x509_err:
				push_error("Failed to set the x509 certificate, exiting! Error code ", x509_err)
				get_tree().quit()
				return
		if arg.begins_with("--private-key="):
			private_key = CryptoKey.new()
			var pk_err := private_key.load(arg.split("=", true, 1)[1])
			if pk_err:
				push_error("Failed to set the private key, exiting! Error code ", pk_err)
				get_tree().quit()
				return
	if x509_cert == null and private_key == null:
		if OS.has_feature("editor"):
			print("Running without a certificate.")
		elif OS.has_feature("debug"):
			push_warning("Running without a certificate! This might not be what you want.")
		else:
			push_error(
				"Running without a certificate, exiting! You can get around this by using a debug build."
			)
			get_tree().quit()
			return
	elif x509_cert != null and private_key != null:
		print("We signed up in here :DDDD")
		tlsoptions = TLSOptions.server(private_key, x509_cert)
	else:
		push_error("Only a private key or certificate was set, you need both. Exiting!")
		get_tree().quit()
		return

	print(PORT)
	var err := _tcp_server.listen(PORT)
	if err == OK:
		print("Server started.")
	else:
		push_error("Unable to start server.")
		breakpoint
		set_process(false)


signal text_data(peer_id: int, data: Dictionary)

signal binary_message(
	peer_id: int, event: int, player_id: int, flags: int, details: PackedByteArray
)

signal connected(peer_id: int)

signal closed(peer_id: int, code: int, reason: String)


func peer_ip(peer_id: int) -> String:
	return _peers[peer_id].get_connected_host()


func peer_available(peer_id: int) -> bool:
	if peer_id not in _peers:
		return false
	var peer_state := _peers[peer_id].get_ready_state()
	return peer_state != WebSocketPeer.STATE_CLOSING and peer_state != WebSocketPeer.STATE_CLOSED


func send_text(peer_id: int, message: String) -> Error:
	if not peer_available(peer_id):
		return FAILED
	var peer := _peers[peer_id]
	var error := peer.send_text(message)
	return error


func send_raw_binary(peer_id: int, message: PackedByteArray) -> Error:
	if not peer_available(peer_id):
		return FAILED
	var peer := _peers[peer_id]
	var error := peer.send(message)
	return error


func send_targeted_event(
	peer_id: int, event: String, details: Variant = {}, origin_id := -1
) -> Error:
	if details != null:
		return send_text(
			peer_id, JSON.stringify({"event": event, "player_id": origin_id, "details": details})
		)
	return send_text(peer_id, JSON.stringify({"event": event, "player_id": origin_id}))


func send_targeted_chunk_data(peer_id: int, event: int, message: PackedByteArray) -> int:
	return await _peer_chunk_senders[peer_id].send(event, 0, message)


func send_targeted_compressed_chunk_data(
	peer_id: int, event: int, compressed_data: PackedByteArray, uncompressed_size: int
) -> int:
	return await _peer_chunk_senders[peer_id].send_compressed(
		event, 0, compressed_data, uncompressed_size
	)


func send_targeted_binary(
	peer_id: int, event: int, message: PackedByteArray, compress: bool = true, player_id: int = 0
) -> Error:
	return send_raw_binary(peer_id, ISUtil._create_binary(event, player_id, message, compress))


func send_global_event(event: String, details: Dictionary, origin_id := -1) -> Error:
	var payload := JSON.stringify({"event": event, "player_id": origin_id, "details": details})
	for peer_id: int in _peers:
		var error := send_text(peer_id, payload)
		if error:
			return error
	return OK


func close(peer_id: int, code := 1000, reason := "") -> void:
	if peer_id in _peers:
		_peers[peer_id].close(code, reason)
	elif peer_id in _pending_tls:
		_cleanup_pending_tls(peer_id)


func set_peer_binary_allowed(peer_id: int, allowed: bool) -> void:
	if allowed:
		_binary_allowed[peer_id] = true
	else:
		_binary_allowed.erase(peer_id)


func _accept_connection() -> void:
	last_peer_id += 1
	print("peer %d connected" % last_peer_id)
	if tlsoptions != null:
		_pending_tls[last_peer_id] = StreamPeerTLS.new()
		_pending_tls[last_peer_id].accept_stream(_tcp_server.take_connection(), tlsoptions)
		_pending_tls_timeouts[last_peer_id] = MAX_TIMEOUT
	else:
		var ws := WebSocketPeer.new()
		ws.outbound_buffer_size = BUFFER_SIZE_KB * 1024
		ws.inbound_buffer_size = BUFFER_SIZE_KB * 1024
		ws.accept_stream(_tcp_server.take_connection())
		_setup_ws_peer(last_peer_id, ws)


func _setup_ws_peer(peer_id: int, ws: WebSocketPeer) -> void:
	_peers[peer_id] = ws
	_peer_status[peer_id] = WebSocketPeer.STATE_CONNECTING
	_peer_chunk_senders[peer_id] = ISUtil.ChunkSender.new(
		func(data: PackedByteArray) -> Error: return ws.send(data)
	)
	_peer_chunk_receivers[peer_id] = ISUtil.ChunkReceiver.new()
	_peer_chunk_receivers[peer_id].chunk_received.connect(
		func(id: int) -> void: send_targeted_event(peer_id, "_is2_chunk_received", id)
	)
	_peer_chunk_receivers[peer_id].chunked_message.connect(
		func(event: int, target: int, data: PackedByteArray) -> void:
			binary_message.emit(peer_id, event, target, ISUtil.BinaryFlags.NONE, data)
	)


func _cleanup_peer(peer_id: int) -> void:
	if _peer_chunk_senders.has(peer_id):
		_peer_chunk_senders[peer_id].cancel()
	if _peer_tls.get(peer_id) != null:
		_peer_tls[peer_id].disconnect_from_stream()
	_peers.erase(peer_id)
	_peer_status.erase(peer_id)
	_peer_tls.erase(peer_id)
	_peer_chunk_senders.erase(peer_id)
	_peer_chunk_receivers.erase(peer_id)
	_binary_allowed.erase(peer_id)
	_cleanup_pending_tls(peer_id)


func _exit_tree() -> void:
	_tcp_server.stop()
	for peer_id: int in _peers.keys():
		_cleanup_peer(peer_id)
	for peer_id: int in _pending_tls.keys():
		_cleanup_peer(peer_id)


func _cleanup_pending_tls(peer_id: int, should_disconnect: bool = true) -> void:
	if _pending_tls.get(peer_id) != null and should_disconnect:
		_pending_tls[peer_id].disconnect_from_stream()
	_pending_tls.erase(peer_id)
	_pending_tls_timeouts.erase(peer_id)


func _poll_pending_tls(delta: float) -> void:
	for peer_id: int in _pending_tls.keys():
		var tls: StreamPeerTLS = _pending_tls[peer_id]
		tls.poll()
		var status := tls.get_status()
		match status:
			StreamPeerTLS.STATUS_CONNECTED:
				var ws := WebSocketPeer.new()
				ws.outbound_buffer_size = BUFFER_SIZE_KB * 1024
				ws.inbound_buffer_size = BUFFER_SIZE_KB * 1024
				ws.accept_stream(tls)
				_peer_tls[peer_id] = tls
				_cleanup_pending_tls(peer_id, false)
				_setup_ws_peer(peer_id, ws)
			StreamPeerTLS.STATUS_ERROR, StreamPeerTLS.STATUS_ERROR_HOSTNAME_MISMATCH:
				print("TLS handshake failed for peer %d" % peer_id)
				_cleanup_pending_tls(peer_id)
			StreamPeerTLS.STATUS_DISCONNECTED:
				_cleanup_pending_tls(peer_id)
			StreamPeerTLS.STATUS_HANDSHAKING:
				_pending_tls_timeouts[peer_id] -= delta
				if _pending_tls_timeouts[peer_id] <= 0:
					print("TLS handshake timed out for peer %d" % peer_id)
					_cleanup_pending_tls(peer_id)
					


func _process(delta: float) -> void:
	var accepts_this_frame := 0
	while _tcp_server.is_connection_available() and accepts_this_frame < MAX_ACCEPTS_PER_FRAME:
		_accept_connection()
		accepts_this_frame += 1

	_poll_pending_tls(delta)

	# Iterate over all connected peers using "keys()" so we can erase in the loop
	for peer_id: int in _peers.keys():
		var peer := _peers[peer_id]

		peer.poll()

		var peer_state := peer.get_ready_state()
		if (
			_peer_status[peer_id] != WebSocketPeer.STATE_OPEN
			and peer_state == WebSocketPeer.STATE_OPEN
		):
			connected.emit(peer_id)
		_peer_status[peer_id] = peer_state
		if peer_state == WebSocketPeer.STATE_OPEN:
			while peer.get_available_packet_count() and peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
				var packet := peer.get_packet()
				if peer.was_string_packet():
					var packet_text := packet.get_string_from_utf8()
					var event: Variant = JSON.parse_string(packet_text)
					if event is not Dictionary:
						continue
					var event_dict := event as Dictionary
					if ISUtil.is_event(event_dict) == "_is2_chunk_received":
						var details: Variant = event_dict.get("details")
						if details is int or details is float:
							_peer_chunk_senders[peer_id].chunk_recieved.emit(int(details))
						continue
					if ISUtil.is_event(event_dict) == "_is2_ping":
						send_targeted_event(peer_id, "_is2_pong")
						continue
					text_data.emit(peer_id, event_dict)
				else:
					if not _binary_allowed.get(peer_id, false):
						continue
					if _peer_chunk_receivers[peer_id].handle_potential_chunked_message(packet):
						continue
					var data := ISUtil._parse_binary(packet)
					binary_message.emit(peer_id, data.event, data.uid, data.flags, data.data)
		elif peer_state == WebSocketPeer.STATE_CLOSED:
			var code := peer.get_close_code()
			var reason := peer.get_close_reason()
			print("server close (%d): %s" % [code, reason])
			closed.emit(peer_id, code, reason)
			_cleanup_peer(peer_id)
