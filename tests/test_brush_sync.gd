extends GdUnitTestSuite


func _make_server_map(w: int = 32, h: int = 32, fill: Color = Color.WHITE) -> MapData:
	var md := MapData.new()
	md.image = Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	md.image.fill(fill)
	md.map_width = w
	md.map_last_painter.resize(w * h)
	md.map_last_painter.fill(-2)
	md.map_last_color.resize(w * h)
	return md


func _wire_round_trip(
	pos: Vector2, size: int, paint: Color, target: Color, targeted: bool, compress: bool = true
) -> Dictionary:
	var encoded := ISUtil.encode_brush_update(pos, size, paint, target, targeted)
	var packet := ISUtil._create_binary(ISUtil.BinaryEvents.BRUSH_UPDATE, 0, encoded, compress)
	var parsed := ISUtil._parse_binary(packet)
	assert_int(int(parsed["event"])).is_equal(ISUtil.BinaryEvents.BRUSH_UPDATE)
	return ISUtil.decode_brush_update(parsed["data"] as PackedByteArray)


func test_encode_brush_update_matches_rgba8_exact_and_halfway() -> void:
	var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)

	for i: int in range(256):
		var c := Color(i / 255.0, i / 255.0, i / 255.0, 1.0)
		img.set_pixel(0, 0, c)
		var dec := ISUtil.decode_brush_update(
			ISUtil.encode_brush_update(Vector2.ZERO, 1, c, c, true)
		)
		var server_c := ISUtil.to_color(dec["paint_color"] as Array)
		assert_bool(img.get_pixel(0, 0).is_equal_approx(server_c)).is_true()

	for i: int in range(255):
		var f: float = (i + 0.5) / 255.0
		var c := Color(f, f, f, 1.0)
		img.set_pixel(0, 0, c)
		var dec := ISUtil.decode_brush_update(
			ISUtil.encode_brush_update(Vector2.ZERO, 1, c, c, true)
		)
		var server_c := ISUtil.to_color(dec["paint_color"] as Array)
		assert_bool(img.get_pixel(0, 0).is_equal_approx(server_c)).is_true()


func test_encode_brush_update_matches_hsv_colors() -> void:
	var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)

	for step: int in range(100):
		var c := Color.from_hsv(0.75 + step * 0.001, 0.65, 0.85)
		img.set_pixel(0, 0, c)
		var px := img.get_pixel(0, 0)
		var dec := ISUtil.decode_brush_update(
			ISUtil.encode_brush_update(Vector2.ZERO, 1, c, c, true)
		)
		var server_paint := ISUtil.to_color(dec["paint_color"] as Array)
		var server_target := ISUtil.to_color(dec["target_color"] as Array)
		assert_bool(px.is_equal_approx(server_paint)).is_true()
		assert_bool(px.is_equal_approx(server_target)).is_true()


func test_quantize_color_matches_wire_decode_for_picker_target() -> void:
	var base := Color.from_rgba8(146, 76, 217, 255)
	var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	img.set_pixel(0, 0, base)
	var px := img.get_pixel(0, 0)

	# Arbitrary float color from HSV/RGB picker that rounds to (146, 76, 217)
	var raw_target := Color(146.3 / 255.0, 75.8 / 255.0, 216.9 / 255.0, 1.0)
	var q_target := BrushTool._quantize_color(raw_target)
	var dec := _wire_round_trip(Vector2.ZERO, 1, Color.RED, raw_target, true)
	var server_target := ISUtil.to_color(dec["target_color"] as Array)

	assert_bool(q_target.is_equal_approx(server_target)).is_true()
	assert_bool(px.is_equal_approx(q_target)).is_equal(px.is_equal_approx(server_target))
	assert_bool(px.is_equal_approx(q_target)).is_true()


func test_quantize_color_clamps_out_of_range() -> void:
	var clamped := BrushTool._quantize_color(Color(-0.5, 1.5, 2.0, -1.0))
	assert_int(clamped.r8).is_equal(0)
	assert_int(clamped.g8).is_equal(255)
	assert_int(clamped.b8).is_equal(255)
	assert_int(clamped.a8).is_equal(0)


func test_targeted_two_stroke_client_server_parity() -> void:
	var client_img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	client_img.fill(Color.WHITE)
	var server_map := _make_server_map(8, 8, Color.WHITE)

	# Stroke 1: paint HSV purple over white
	var purple := Color.from_hsv(0.75, 0.65, 0.85)
	var q_purple := BrushTool._quantize_color(purple)
	var q_white := BrushTool._quantize_color(Color.WHITE)
	var dec1 := _wire_round_trip(Vector2(4, 4), 2, purple, Color.WHITE, true)
	var applied1 := server_map.apply_update(dec1, 2)
	assert_bool(applied1.is_empty()).is_false()
	for offset: Vector2 in BrushShapes.circle(2):
		var p := Vector2i(Vector2(4, 4) + offset)
		if client_img.get_pixelv(p).is_equal_approx(q_white):
			client_img.set_pixelv(p, q_purple)

	var client_px := client_img.get_pixel(4, 4)
	var server_px := server_map.image.get_pixel(4, 4)
	assert_bool(client_px.is_equal_approx(server_px)).is_true()

	# Stroke 2: eyedropper painted purple from client and paint magenta on top
	var magenta := Color.from_hsv(0.83, 1.0, 1.0)
	var q_magenta := BrushTool._quantize_color(magenta)
	var q_picked := BrushTool._quantize_color(client_px)
	var dec2 := _wire_round_trip(Vector2(4, 4), 1, magenta, client_px, true)
	var applied2 := server_map.apply_update(dec2, 2)
	assert_bool(applied2.is_empty()).is_false()
	if client_img.get_pixel(4, 4).is_equal_approx(q_picked):
		client_img.set_pixel(4, 4, q_magenta)

	assert_bool(client_img.get_pixel(4, 4).is_equal_approx(server_map.image.get_pixel(4, 4))).is_true()
	assert_bool(client_img.get_data() == server_map.image.get_data()).is_true()


func test_zstd_brush_update_batch_round_trip() -> void:
	var server_map := _make_server_map(64, 64, Color.WHITE)
	for i: int in range(100):
		var c := Color.from_hsv(i / 100.0, 0.7, 0.85)
		var pos := Vector2(10 + (i % 40), 10 + int(i / 40.0) * 10)
		var dec := _wire_round_trip(pos, 5, c, Color.WHITE, true, true)
		var applied := server_map.apply_update(dec, 2)
		assert_bool(applied.is_empty()).is_false()


func _apply_local_brush(
	img: Image, pos: Vector2, size: int, paint: Color, target: Color, targeted: bool
) -> void:
	var q_paint := BrushTool._quantize_color(paint)
	var q_target := BrushTool._quantize_color(target)
	var max_x := img.get_width() - 1
	var max_y := img.get_height() - 1
	var offset := Vector2(Vector2i(pos.floor()))
	for delta: Vector2 in BrushShapes.circle(size):
		var p := Vector2i(delta + offset)
		if p.x < 0 or p.y < 0 or p.x > max_x or p.y > max_y:
			continue
		var current := img.get_pixelv(p)
		if targeted:
			if (q_target.a == 0.0 and current.a == 0.0) or current.is_equal_approx(q_target):
				img.set_pixelv(p, q_paint)
		elif current.a > 0.0:
			img.set_pixelv(p, q_paint)


func test_seeded_chaotic_overlapping_lines_parity() -> void:
	var w := 64
	var h := 64
	var client_img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	client_img.fill(Color.WHITE)

	# Carve a small water pocket so land/water edge checks are exercised too.
	for y: int in range(0, 10):
		for x: int in range(0, 10):
			client_img.set_pixel(x, y, Color(0, 0, 0, 0))

	var server_map := _make_server_map(w, h, Color.WHITE)
	server_map.image = client_img.duplicate() as Image

	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5EED1234

	var palette: Array[Color] = []
	for i: int in range(12):
		palette.append(Color.from_hsv(rng.randf(), rng.randf_range(0.3, 1.0), rng.randf_range(0.3, 1.0)))

	for stroke: int in range(50):
		var start := Vector2(rng.randf_range(-3.0, float(w) + 2.0), rng.randf_range(-3.0, float(h) + 2.0))
		var finish := Vector2(rng.randf_range(-3.0, float(w) + 2.0), rng.randf_range(-3.0, float(h) + 2.0))
		var steps := rng.randi_range(6, 20)
		var size := rng.randi_range(1, 10)
		var targeted := rng.randf() < 0.75
		var paint := palette[rng.randi() % palette.size()]
		# Mix eyedroppered pixels (land-only), palette HSV floats, and Color.WHITE.
		var target := Color.WHITE
		var pick_mode := rng.randi() % 3
		if pick_mode == 0:
			var sx := rng.randi_range(0, w - 1)
			var sy := rng.randi_range(0, h - 1)
			var sampled := client_img.get_pixel(sx, sy)
			if sampled.a == 1.0:
				target = sampled
		elif pick_mode == 1:
			target = palette[rng.randi() % palette.size()]

		for s: int in range(steps + 1):
			var t := float(s) / float(steps)
			var raw_pos := start.lerp(finish, t)
			var cur_pos := Vector2(Vector2i(raw_pos.floor()))
			# Occasionally switch paint color/size mid-line.
			if s > 0 and rng.randf() < 0.2:
				paint = palette[rng.randi() % palette.size()]
				size = rng.randi_range(1, 10)

			_apply_local_brush(client_img, raw_pos, size, paint, target, targeted)
			var dec := _wire_round_trip(cur_pos, size, paint, target, targeted, true)
			var applied := server_map.apply_update(dec, 2)
			assert_bool(applied.is_empty()).is_false()

		assert_bool(client_img.get_data() == server_map.image.get_data()).is_true()
