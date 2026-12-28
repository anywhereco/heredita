extends GdUnitTestSuite


func test_parse_binary_bounds_and_bomb_guards() -> void:
	# Truncated packets must return invalid sentinel (-1) instead of crashing
	assert_int(int(ISUtil._parse_binary(PackedByteArray())["event"])).is_equal(-1)
	assert_int(int(ISUtil._parse_binary(PackedByteArray([0, 1, 2]))["event"])).is_equal(-1)
	# Truncated compressed header (missing u32 uncompressed size)
	assert_int(
		int(ISUtil._parse_binary(PackedByteArray([ISUtil.BinaryFlags.COMPRESSED, 2, 0, 0, 0, 1]))["event"])
	).is_equal(-1)

	# Oversized uncompressed size header must be rejected before decompress()
	var bomb := PackedByteArray()
	bomb.resize(9)
	bomb.encode_u8(0, ISUtil.BinaryFlags.COMPRESSED)
	bomb.encode_u16(1, ISUtil.BinaryEvents.SYNC_MAP)
	bomb.encode_s16(3, 0)
	bomb.encode_u32(5, ISUtil.MAX_UNCOMPRESSED_BYTES + 1)
	assert_int(int(ISUtil._parse_binary(bomb)["event"])).is_equal(-1)

	# Valid round-trip still succeeds
	var payload := PackedByteArray([10, 20, 30, 40, 50])
	var wire := ISUtil._create_binary(ISUtil.BinaryEvents.BRUSH_UPDATE, 7, payload, true)
	var parsed := ISUtil._parse_binary(wire)
	assert_int(int(parsed["event"])).is_equal(ISUtil.BinaryEvents.BRUSH_UPDATE)
	assert_int(int(parsed["uid"])).is_equal(7)
	assert_bool((parsed["data"] as PackedByteArray) == payload).is_true()


func test_chunk_receiver_bounds_and_cleanup() -> void:
	var rx := ISUtil.ChunkReceiver.new()
	var received: Array = []
	rx.chunked_message.connect(func(ev: int, tgt: int, data: PackedByteArray) -> void:
		received.append([ev, tgt, data])
	)

	# Empty, truncated, dual-flag (0x06), and out-of-range channel packets are ignored
	assert_bool(rx.handle_potential_chunked_message(PackedByteArray())).is_false()
	assert_bool(rx.handle_potential_chunked_message(PackedByteArray([ISUtil.BinaryFlags.CHUNK_START_HEADER]))).is_true()
	assert_bool(rx.handle_potential_chunked_message(PackedByteArray([ISUtil.BinaryFlags.CHUNK_PART]))).is_true()
	assert_bool(rx.handle_potential_chunked_message(
		PackedByteArray([ISUtil.BinaryFlags.CHUNK_START_HEADER | ISUtil.BinaryFlags.CHUNK_PART, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	)).is_true()
	var bad_ch := ISUtil.ChunkSender._create_chunk_header(0, 1, 16, ISUtil.MAX_CHANNELS)
	assert_bool(rx.handle_potential_chunked_message(bad_ch)).is_true()
	assert_int(rx.messages.size()).is_equal(0)

	# Bomb uncompressed size rejected
	var bomb_hdr := ISUtil.ChunkSender._create_chunk_header(0, 1, ISUtil.MAX_UNCOMPRESSED_BYTES + 1, 0)
	assert_bool(rx.handle_potential_chunked_message(bomb_hdr)).is_true()
	assert_int(rx.messages.size()).is_equal(0)

	# Valid chunked transfer clears all channel dicts and ignores stray duplicate last chunk
	var payload := "hello chunked world".to_utf8_buffer()
	var compressed := payload.compress(ISUtil.COMPRESSION_MODE)
	var hdr := ISUtil.ChunkSender._create_chunk_header(ISUtil.BinaryEvents.SYNC_MAP, 3, payload.size(), 0)
	var part := ISUtil.ChunkSender._create_chunk_data(1, 0, compressed, true)
	assert_bool(rx.handle_potential_chunked_message(hdr)).is_true()
	assert_bool(rx.handle_potential_chunked_message(part)).is_true()
	assert_int(received.size()).is_equal(1)
	assert_int(int(received[0][0])).is_equal(ISUtil.BinaryEvents.SYNC_MAP)
	assert_int(int(received[0][1])).is_equal(3)
	assert_bool((received[0][2] as PackedByteArray) == payload).is_true()
	assert_int(rx.messages.size()).is_equal(0)
	assert_int(rx.message_events.size()).is_equal(0)
	assert_int(rx.message_targets.size()).is_equal(0)
	assert_int(rx.message_uncompressed_sizes.size()).is_equal(0)

	# Replaying the final chunk must not re-emit
	assert_bool(rx.handle_potential_chunked_message(part)).is_true()
	assert_int(received.size()).is_equal(1)


func test_chunk_sender_rejects_empty_and_propagates_send_errors() -> void:
	var sender := ISUtil.ChunkSender.new(func(_data: PackedByteArray) -> Error: return OK)
	assert_int(await sender.send_compressed(0, 0, PackedByteArray(), 0)).is_equal(ERR_INVALID_DATA)

	var failing := ISUtil.ChunkSender.new(func(_data: PackedByteArray) -> Error: return ERR_OUT_OF_MEMORY)
	var compressed := PackedByteArray([1, 2, 3, 4]).compress(ISUtil.COMPRESSION_MODE)
	assert_int(await failing.send_compressed(0, 0, compressed, 4)).is_equal(ERR_OUT_OF_MEMORY)
	assert_bool(failing._active_channels[0]).is_false()
	assert_int(await sender.send_compressed(0, 0, compressed, 0)).is_equal(ERR_INVALID_DATA)
