class_name ISUtil

const BUFFER_SIZE_KB: int = 2048
const LARGE_PACKET_BUDGET: int = (BUFFER_SIZE_KB * 1024) - 65536
const MAX_CHANNELS: int = 2
const PACKETS_PER_CHANNEL: int = 4
const MAX_UNCOMPRESSED_BYTES: int = 256 * 1024 * 1024
const MAX_COMPRESSED_CHANNEL_BYTES: int = 128 * 1024 * 1024
const CHUNK_ACK_TIMEOUT_MS: int = 30_000
const COMPRESSION_MODE := FileAccess.COMPRESSION_ZSTD

enum BinaryFlags {
	NONE = 0,
	COMPRESSED = 1 << 0,
	CHUNK_START_HEADER = 1 << 1,
	CHUNK_PART = 1 << 2,
	CHUNK_PART_LAST = 1 << 3,
}

enum BinaryEvents {SYNC_MAP = 0x0, FORCE_RESYNC_MAP = 0x1, BRUSH_UPDATE = 0x2, AVATAR_UPDATE = 0x3, OVERLAY_UPDATE = 0x4}

## Application-defined WebSocket close codes (RFC 6455 private-use range 4000-4999).
enum CloseCode {
	REQUEST_REJECTED = 4096,
	TOO_MANY_PASSWORD_ATTEMPTS = 4097,
	INVALID_USERNAME = 4099,
	USERNAME_IN_USE = 4100,
	INVALID_TOKEN = 4101,
	BANNED = 4200,
	KICKED = 4201,
	ROOM_FULL = 4300,
	BANNED_ON_JOIN = 4301,
	ROOM_NOT_FOUND = 4302,
}


static func close_code_translation_key(code: int) -> String:
	match code:
		CloseCode.REQUEST_REJECTED:
			return "network/close.request_rejected"
		CloseCode.TOO_MANY_PASSWORD_ATTEMPTS:
			return "network/close.password_attempts"
		CloseCode.INVALID_USERNAME:
			return "network/close.username_invalid"
		CloseCode.USERNAME_IN_USE:
			return "network/close.username_in_use"
		CloseCode.INVALID_TOKEN:
			return "network/close.token_invalid"
		CloseCode.BANNED, CloseCode.BANNED_ON_JOIN:
			return "network/close.banned"
		CloseCode.KICKED:
			return "network/close.kicked"
		CloseCode.ROOM_FULL:
			return "network/close.capacity"
		CloseCode.ROOM_NOT_FOUND:
			return "network/close.room_not_found"
		_:
			return ""


static func validate_rp_name(name: String) -> bool:  #might be used for more things later idk
	if not name.strip_edges():  #basic whitespace check; maybe use something stronger for weird unicode characters in the future
		return false
	if len(name) == 0:
		return false
	if len(name) > 64:
		return false
	#maybe also an offensive-filter check?
	return true


## Returns "" if not a valid event.
static func is_event(data: Variant) -> String:
	if typeof(data) != TYPE_DICTIONARY:
		return ""
	return data.get("event", "")


static func json_event(dict: Dictionary) -> Variant:
	return dict.get("event")


static func json_event_from_result(result: Result) -> String:
	return ISUtil.json_event(result.val() as Dictionary)


static func valid_event(result: Result) -> bool:
	return result.is_ok() and ISUtil.json_event(result.val() as Dictionary)


static func valid_event_is(result: Result, event: String) -> bool:
	return result.is_ok() and ISUtil.json_event(result.val() as Dictionary) == event


static func from_color(color: Color) -> Array:
	return [color.r, color.g, color.b]


static func to_color(color: Array) -> Color:
	if color.size() >= 3:
		@warning_ignore("unsafe_call_argument")
		return Color(color[0], color[1], color[2], color[3] if color.size() >= 4 else 1.0)
	else:
		assert(false, "Color is too small")
		return Color.WHITE


static func from_vec2(vec: Vector2) -> Array:
	return [vec.x, vec.y]


static func to_vec2(vec: Array) -> Vector2:
	if vec.size() >= 2:
		@warning_ignore("unsafe_call_argument")
		return Vector2(vec[0], vec[1])
	else:
		assert(false, "Vec2 is too small")
		return Vector2.ZERO


static func from_vec3(vec: Vector3) -> Array:
	return [vec.x, vec.y, vec.z]


static func to_vec3(vec: Array) -> Vector3:
	if vec.size() >= 3:
		@warning_ignore("unsafe_call_argument")
		return Vector3(vec[0], vec[1], vec[2])
	else:
		assert(false, "Vec3 is too small")
		return Vector3.ZERO


## layout: pos_x(f32) + pos_y(f32) + size(u8) + paint_rgb(3*u8) + target_rgb(3*u8)
## + targeted(u8) + paint_alpha(u8) + target_alpha(u8)
static func encode_brush_update(
	pos: Vector2, size: int, paint_color: Color, target_color: Color, targeted: bool
) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(18)
	bytes.encode_float(0, pos.x)
	bytes.encode_float(4, pos.y)
	bytes.encode_u8(8, size)
	bytes.encode_u8(9, clampi(paint_color.r8, 0, 255))
	bytes.encode_u8(10, clampi(paint_color.g8, 0, 255))
	bytes.encode_u8(11, clampi(paint_color.b8, 0, 255))
	bytes.encode_u8(12, clampi(target_color.r8, 0, 255))
	bytes.encode_u8(13, clampi(target_color.g8, 0, 255))
	bytes.encode_u8(14, clampi(target_color.b8, 0, 255))
	bytes.encode_u8(15, 1 if targeted else 0)
	bytes.encode_u8(16, clampi(paint_color.a8, 0, 255))
	bytes.encode_u8(17, clampi(target_color.a8, 0, 255))
	return bytes


## Returns a dictionary matching the json map_update format
static func decode_brush_update(data: PackedByteArray) -> Dictionary:
	if data.size() < 16:
		return {}
	return {
		"type": "brush",
		"pos": [data.decode_float(0), data.decode_float(4)],
		"size": float(data.decode_u8(8)),
		"paint_color":
		[
			data.decode_u8(9) / 255.0, data.decode_u8(10) / 255.0, data.decode_u8(11) / 255.0,
			data.decode_u8(16) / 255.0 if data.size() >= 18 else 1.0
		],
		"target_color":
		[
			data.decode_u8(12) / 255.0, data.decode_u8(13) / 255.0, data.decode_u8(14) / 255.0,
			data.decode_u8(17) / 255.0 if data.size() >= 18 else 1.0
		],
		"targeted": data.decode_u8(15) != 0
	}


## layout: pos(3*f32) + rot(3*f32) + vel(3*f32) + cam_rot(f32) + jump(u8)
static func encode_avatar_update(
	pos: Vector3, rot: Vector3, vel: Vector3, cam_rot: float, jump: bool
) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(41)
	bytes.encode_float(0, pos.x)
	bytes.encode_float(4, pos.y)
	bytes.encode_float(8, pos.z)
	bytes.encode_float(12, rot.x)
	bytes.encode_float(16, rot.y)
	bytes.encode_float(20, rot.z)
	bytes.encode_float(24, vel.x)
	bytes.encode_float(28, vel.y)
	bytes.encode_float(32, vel.z)
	bytes.encode_float(36, cam_rot)
	bytes.encode_u8(40, 1 if jump else 0)
	return bytes


## Decode an avatar update from a binary message.
static func decode_avatar_update(data: PackedByteArray) -> Dictionary:
	if data.size() < 41:
		return {}
	return {
		"position": [data.decode_float(0), data.decode_float(4), data.decode_float(8)],
		"rotation": [data.decode_float(12), data.decode_float(16), data.decode_float(20)],
		"velocity": [data.decode_float(24), data.decode_float(28), data.decode_float(32)],
		"camera_rotation": data.decode_float(36),
		"jump": data.decode_u8(40) != 0
	}


static func debug_print_array(arr: PackedByteArray, pre: Variant = "") -> void:
	if arr.size() < 12:
		print(pre, arr)
	else:
		print(
			pre,
			"%08x" % arr.decode_u32(0),
			"... [",
			arr.size(),
			" bytes] ...",
			"%08x" % arr.decode_u32(arr.size() - 4)
		)


static func test_flags(flags: int, test: int) -> bool:
	return flags & test


static func message_is_chunking_related(message: PackedByteArray) -> bool:
	if message.is_empty():
		return false
	var flags := message.decode_u8(0)
	return bool(flags & (BinaryFlags.CHUNK_START_HEADER | BinaryFlags.CHUNK_PART))


static func _invalid_binary_packet() -> Dictionary:
	return {"event": -1, "uid": -1, "flags": 0, "data": PackedByteArray()}


static func _parse_binary(message: PackedByteArray) -> Dictionary:
	if message.size() < 5:
		return _invalid_binary_packet()
	var flags := message.decode_u8(0)
	var event := message.decode_u16(1)
	var uid := message.decode_s16(3)
	var is_compressed := test_flags(flags, BinaryFlags.COMPRESSED)
	var header_size := 5 + (4 if is_compressed else 0)
	if message.size() < header_size:
		return _invalid_binary_packet()
	var data := message.slice(header_size)
	if is_compressed:
		var compression_size := message.decode_u32(5)
		if compression_size > MAX_UNCOMPRESSED_BYTES:
			return _invalid_binary_packet()
		if compression_size == 0:
			data = PackedByteArray()
		else:
			data = data.decompress(compression_size, COMPRESSION_MODE)
			if data.size() != compression_size:
				return _invalid_binary_packet()
	return {"event": event, "uid": uid, "flags": flags, "data": data}


static func _create_binary(
	event: int, target: int, message: PackedByteArray, compress: bool
) -> PackedByteArray:
	assert(event >= 0 and event <= 65535, "The event value should fit within a 16-bit int")
	assert(
		target >= -32768 and target <= 32767,
		"The target value should fit within a 16-bit signed int"
	)
	var size := 5 + (4 if compress else 0)
	var flags := 0
	var compression_size: int
	if compress:
		@warning_ignore("int_as_enum_without_cast")
		flags = ISUtil.BinaryFlags.COMPRESSED
		compression_size = len(message)
		message = message.compress(COMPRESSION_MODE)
	var bytes := PackedByteArray()
	bytes.resize(size)
	bytes.encode_u8(0, flags)
	bytes.encode_u16(1, event)
	bytes.encode_s16(3, target)
	if compress:
		bytes.encode_u32(5, compression_size)
	bytes.append_array(message)
	return bytes


class ChunkSender:
	extends RefCounted

	signal chunk_recieved(id: int)

	var _active_channels: Array[bool] = []
	var _cancelled: bool = false

	var chunk_id: int = 0

	## The expected format for the send callable is a one-parameter function that takes in a PackedByteArray.
	var send_to_socket: Callable

	static func _create_chunk_header(
		event: int, target: int, uncompressed_size: int, channel: int
	) -> PackedByteArray:
		var bytes := PackedByteArray()
		bytes.resize(10)
		bytes.encode_u8(0, BinaryFlags.CHUNK_START_HEADER)
		bytes.encode_u16(1, event)
		bytes.encode_s16(3, target)
		bytes.encode_u32(5, uncompressed_size)
		bytes.encode_u8(9, channel)
		return bytes

	static func _create_chunk_data(
		_chunk_id: int, channel: int, chunk_data: PackedByteArray, last: bool
	) -> PackedByteArray:
		var bytes := PackedByteArray()
		bytes.resize(6)
		bytes.encode_u8(0, BinaryFlags.CHUNK_PART | (BinaryFlags.CHUNK_PART_LAST if last else 0))
		bytes.encode_u16(1, (_chunk_id >> 8) & 0xFFFF)
		bytes.encode_u8(3, (_chunk_id) & 0xFF)
		bytes.encode_u8(4, channel)
		bytes.append_array(chunk_data)
		return bytes

	func _init(_send: Callable) -> void:
		send_to_socket = _send
		_active_channels.resize(MAX_CHANNELS)
		_active_channels.fill(false)

	func cancel() -> void:
		_cancelled = true
		chunk_recieved.emit(-1)

	func _acquire_channel() -> int:
		for ch in MAX_CHANNELS:
			if not _active_channels[ch]:
				_active_channels[ch] = true
				return ch
		return -1

	func increment_chunk_id() -> int:
		chunk_id += 1
		chunk_id &= 0xFFFFFF
		return chunk_id

	func send(event: int, target: int, message: PackedByteArray) -> Error:
		return await send_compressed(
			event, target, message.compress(COMPRESSION_MODE), message.size()
		)

	func send_compressed(
		event: int, target: int, compressed_data: PackedByteArray, uncompressed_size: int
	) -> Error:
		if _cancelled:
			return ERR_CONNECTION_ERROR
		if compressed_data.is_empty() or uncompressed_size <= 0 or uncompressed_size > MAX_UNCOMPRESSED_BYTES:
			return ERR_INVALID_DATA
		var channel := _acquire_channel()
		if channel == -1:
			return ERR_BUSY

		var size := compressed_data.size()

		@warning_ignore("integer_division")
		var chunk_size := LARGE_PACKET_BUDGET / (PACKETS_PER_CHANNEL * MAX_CHANNELS)

		var total_chunk_count := ceili(size / (chunk_size as float))
		var chunk_ids: Array[int] = []
		var last_ack_ms: Array[int] = [Time.get_ticks_msec()]

		var acknowledge_chunk := func(id: int) -> void:
			if id in chunk_ids:
				chunk_ids.erase(id)
				last_ack_ms[0] = Time.get_ticks_msec()
		chunk_recieved.connect(acknowledge_chunk)

		var header_err: Variant = send_to_socket.call(
			_create_chunk_header(event, target, uncompressed_size, channel)
		)
		if header_err is int and header_err != OK:
			chunk_recieved.disconnect(acknowledge_chunk)
			_active_channels[channel] = false
			return header_err as Error

		var tree := Engine.get_main_loop() as SceneTree
		for chunk_count in range(total_chunk_count):
			while chunk_ids.size() >= PACKETS_PER_CHANNEL and not _cancelled:
				var elapsed := Time.get_ticks_msec() - last_ack_ms[0]
				if elapsed >= CHUNK_ACK_TIMEOUT_MS:
					chunk_recieved.disconnect(acknowledge_chunk)
					_active_channels[channel] = false
					return ERR_TIMEOUT
				if tree != null:
					var remaining_sec := maxf(0.01, (CHUNK_ACK_TIMEOUT_MS - elapsed) / 1000.0)
					var timer := tree.create_timer(remaining_sec)
					var timed_out: Array[bool] = [false]
					var on_timeout := func() -> void:
						timed_out[0] = true
						chunk_recieved.emit(-1)
					timer.timeout.connect(on_timeout)
					await chunk_recieved
					if timer.timeout.is_connected(on_timeout):
						timer.timeout.disconnect(on_timeout)
					if timed_out[0] and chunk_ids.size() >= PACKETS_PER_CHANNEL:
						chunk_recieved.disconnect(acknowledge_chunk)
						_active_channels[channel] = false
						return ERR_TIMEOUT
				else:
					await chunk_recieved
			if _cancelled:
				chunk_recieved.disconnect(acknowledge_chunk)
				_active_channels[channel] = false
				return ERR_CONNECTION_ERROR
			chunk_ids.append(chunk_id)

			var chunk_data := compressed_data.slice(
				chunk_count * chunk_size, mini((chunk_count + 1) * chunk_size, size)
			)
			var part_err: Variant = send_to_socket.call(
				_create_chunk_data(
					chunk_id, channel, chunk_data, chunk_count == (total_chunk_count - 1)
				)
			)
			if part_err is int and part_err != OK:
				chunk_recieved.disconnect(acknowledge_chunk)
				_active_channels[channel] = false
				return part_err as Error
			increment_chunk_id()

		chunk_recieved.disconnect(acknowledge_chunk)
		_active_channels[channel] = false
		return OK


class ChunkReceiver:
	extends RefCounted

	signal chunked_message(event: int, target: int, data: PackedByteArray)

	signal chunk_received(id: int)

	## The int key is the channel of the message, since there cannot be two messages at once in the same channel.
	var messages: Dictionary[int, PackedByteArray]
	var message_uncompressed_sizes: Dictionary[int, int]
	var message_targets: Dictionary[int, int]
	var message_events: Dictionary[int, int]

	func _clear_channel(channel: int) -> void:
		messages.erase(channel)
		message_events.erase(channel)
		message_targets.erase(channel)
		message_uncompressed_sizes.erase(channel)

	## Returns whether the message is chunking related [i.e. if it has been handled by the chunking system]
	func handle_potential_chunked_message(message: PackedByteArray) -> bool:
		if message.is_empty():
			return false
		var flags := message.decode_u8(0)
		var is_start := bool(flags & BinaryFlags.CHUNK_START_HEADER)
		var is_part := bool(flags & BinaryFlags.CHUNK_PART)
		if not is_start and not is_part:
			return false  # if this isn't chunking related we want to fast path this
		if is_start and is_part:
			return true
		if is_start:
			if message.size() < 10:
				return true
			var event := message.decode_u16(1)
			var target := message.decode_s16(3)
			var uncompressed_size := message.decode_u32(5)
			var channel := message.decode_u8(9)
			if channel >= MAX_CHANNELS:
				return true
			if uncompressed_size == 0 or uncompressed_size > MAX_UNCOMPRESSED_BYTES:
				_clear_channel(channel)
				return true
			message_events[channel] = event
			message_targets[channel] = target
			message_uncompressed_sizes[channel] = uncompressed_size
			messages[channel] = PackedByteArray()
		elif is_part:
			if message.size() < 6:
				return true
			var chunk_id := (message.decode_u16(1) << 8) | message.decode_u8(3)
			var channel := message.decode_u8(4)
			if channel >= MAX_CHANNELS or not messages.has(channel):
				return true
			var payload_len := message.size() - 6
			if messages[channel].size() + payload_len > MAX_COMPRESSED_CHANNEL_BYTES:
				_clear_channel(channel)
				return true
			messages[channel].append_array(message.slice(6))
			chunk_received.emit(chunk_id)
			if flags & BinaryFlags.CHUNK_PART_LAST:
				var event: int = message_events[channel]
				var target: int = message_targets[channel]
				var expected_size: int = message_uncompressed_sizes[channel]
				var compressed: PackedByteArray = messages[channel]
				_clear_channel(channel)
				var decompressed := compressed.decompress(expected_size, COMPRESSION_MODE)
				if decompressed.size() == expected_size:
					chunked_message.emit(event, target, decompressed)
		return true
