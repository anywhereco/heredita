extends GdUnitTestSuite


func test_calendar_leap_year_rollover_and_cycles() -> void:
	# March 1, 2023 + 365 days -> Feb 29, 2024 (previously yielded March 0, 2024)
	var c := Calendar.new(Calendar.MPY_TO_SPS, 2023)
	c.month = Calendar.Month.MARCH
	c.day = 1
	c.hour = 0
	c.minute = 0
	c.second = 0.0
	c.process(365.0 * 86400.0)
	assert_int(c.year).is_equal(2024)
	assert_int(c.month).is_equal(Calendar.Month.FEBRUARY)
	assert_int(c.day).is_equal(29)

	# March 1, 2024 + 366 days -> March 2, 2025 (previously dropped a day to March 1, 2025)
	c = Calendar.new(Calendar.MPY_TO_SPS, 2024)
	c.month = Calendar.Month.MARCH
	c.day = 1
	c.hour = 0
	c.minute = 0
	c.second = 0.0
	c.process(366.0 * 86400.0)
	assert_int(c.year).is_equal(2025)
	assert_int(c.month).is_equal(Calendar.Month.MARCH)
	assert_int(c.day).is_equal(2)

	# Feb 29, 2024 + 365 days -> Feb 28, 2025
	c = Calendar.new(Calendar.MPY_TO_SPS, 2024)
	c.month = Calendar.Month.FEBRUARY
	c.day = 29
	c.hour = 0
	c.minute = 0
	c.second = 0.0
	c.process(365.0 * 86400.0)
	assert_int(c.year).is_equal(2025)
	assert_int(c.month).is_equal(Calendar.Month.FEBRUARY)
	assert_int(c.day).is_equal(28)

	# Exact multiple of DAYS_IN_CYCLE (2 * 146097) must never produce day 0
	c = Calendar.new(Calendar.MPY_TO_SPS, 2000)
	c.month = Calendar.Month.JANUARY
	c.day = 1
	c.hour = 0
	c.minute = 0
	c.second = 0.0
	c.process((2 * Calendar.DAYS_IN_CYCLE - 1) * 86400.0)
	assert_int(c.day).is_greater_equal(1)
	assert_int(c.day).is_less_equal(c.days_in_month())
	assert_int(c.year).is_equal(2799)
	assert_int(c.month).is_equal(Calendar.Month.DECEMBER)
	assert_int(c.day).is_equal(31)

	# Crossing BC -> AD skips year 0
	c = Calendar.new(Calendar.MPY_TO_SPS, -1)
	c.month = Calendar.Month.DECEMBER
	c.day = 31
	c.hour = 0
	c.minute = 0
	c.second = 0.0
	c.process(1.0 * 86400.0)
	assert_int(c.year).is_equal(1)
	assert_int(c.month).is_equal(Calendar.Month.JANUARY)
	assert_int(c.day).is_equal(1)


func test_calendar_from_json_safe_rejects_malformed() -> void:
	assert_object(Calendar.from_json_safe({})).is_null()
	var base := Calendar.new(12.0, 2024).to_json()
	assert_object(Calendar.from_json_safe(base)).is_not_null()

	var bad_month := base.duplicate()
	bad_month["month"] = 12
	assert_object(Calendar.from_json_safe(bad_month)).is_null()

	var bad_day := base.duplicate()
	bad_day["day"] = 0
	assert_object(Calendar.from_json_safe(bad_day)).is_null()

	var bad_inf := base.duplicate()
	bad_inf["second"] = INF
	assert_object(Calendar.from_json_safe(bad_inf)).is_null()

	var bad_nan := base.duplicate()
	bad_nan["minutes_per_year"] = NAN
	assert_object(Calendar.from_json_safe(bad_nan)).is_null()

	var bad_huge_sec := base.duplicate()
	bad_huge_sec["second"] = 1e30
	assert_object(Calendar.from_json_safe(bad_huge_sec)).is_null()

	var bad_huge_day := base.duplicate()
	bad_huge_day["day"] = 1_000_000
	assert_object(Calendar.from_json_safe(bad_huge_day)).is_null()

	# Clock skew (negative delta / negative second) must not drift backwards indefinitely
	var skew := Calendar.new(Calendar.MPY_TO_SPS, 2024)
	skew.month = Calendar.Month.JANUARY
	skew.day = 2
	skew.hour = 0
	skew.minute = 0
	skew.second = 1.0
	skew.process(-2.0)
	assert_float(skew.second).is_greater_equal(0.0)
	assert_float(skew.second).is_less(60.0)
	assert_int(skew.minute).is_equal(59)
	assert_int(skew.hour).is_equal(23)
	assert_int(skew.day).is_equal(1)
	skew.process(1.0)
	assert_float(skew.second).is_equal_approx(0.0, 0.001)
	assert_int(skew.minute).is_equal(0)
	assert_int(skew.hour).is_equal(0)
	assert_int(skew.day).is_equal(2)

	# Negative delta crossing the 1st of January must borrow from the previous year
	var year_borrow := Calendar.new(Calendar.MPY_TO_SPS, 2024)
	year_borrow.month = Calendar.Month.JANUARY
	year_borrow.day = 1
	year_borrow.hour = 0
	year_borrow.minute = 0
	year_borrow.second = 0.0
	year_borrow.process(-2.0)
	assert_int(year_borrow.year).is_equal(2023)
	assert_int(year_borrow.month).is_equal(Calendar.Month.DECEMBER)
	assert_int(year_borrow.day).is_equal(31)
	assert_int(year_borrow.hour).is_equal(23)
	assert_int(year_borrow.minute).is_equal(59)
	assert_float(year_borrow.second).is_equal_approx(58.0, 0.001)


func test_mapdata_deserialize_and_header_validation() -> void:
	assert_object(MapData.deserialize(PackedByteArray())).is_null()
	assert_object(MapData.deserialize(PackedByteArray([6, 0]))).is_null()

	var bad_dict := var_to_bytes({"image_size": Vector2i(100000, 100000), "image": PackedByteArray()})
	bad_dict.insert(0, MapData.PACKAGE_VERSION)
	assert_object(MapData.deserialize(bad_dict)).is_null()

	var bad_size := var_to_bytes({"image_size": Vector2i(4, 4), "image": PackedByteArray([1, 2, 3])})
	bad_size.insert(0, MapData.PACKAGE_VERSION)
	assert_object(MapData.deserialize(bad_size)).is_null()

	var bomb := PackedByteArray()
	bomb.resize(16)
	bomb.encode_u64(0, MapData._MAGIC_FILE_HEADER)
	bomb.encode_u64(8, 0x7FFFFFFF)
	bomb.append_array(PackedByteArray([0x28, 0xB5, 0x2F, 0xFD]))
	var bomb_res := MapData.read_from_buffer(bomb)
	assert_bool(bomb_res.is_err()).is_true()

	assert_bool(MapData.read_from_file("res://does_not_exist.map").is_err()).is_true()

	# Non-positive / non-finite pixel_size falls back to DEFAULT_PIXEL_SIZE
	for bad_ps: Variant in [0.0, -1.0, NAN, INF]:
		var ps_bytes := var_to_bytes({
			"image_size": Vector2i(1, 1),
			"image": PackedByteArray([255, 255, 255, 255]),
			"pixel_size": bad_ps,
		})
		ps_bytes.insert(0, MapData.PACKAGE_VERSION)
		var ps_md := MapData.deserialize(ps_bytes)
		assert_object(ps_md).is_not_null()
		assert_float(ps_md.pixel_size).is_equal(MapData.DEFAULT_PIXEL_SIZE)

	# New MapData instances must not alias the static DEFAULT_CALENDAR
	var md_a := MapData.new()
	var md_b := MapData.new()
	assert_bool(md_a.calendar != MapData.DEFAULT_CALENDAR).is_true()
	assert_bool(md_a.calendar != md_b.calendar).is_true()

	# Plain-image import rejects oversized PNG dimensions before decompressing
	var huge_png := PackedByteArray()
	huge_png.resize(24)
	huge_png[0] = 0x89
	huge_png[1] = 0x50
	huge_png[2] = 0x4E
	huge_png[3] = 0x47
	huge_png[4] = 0x0D
	huge_png[5] = 0x0A
	huge_png[6] = 0x1A
	huge_png[7] = 0x0A
	huge_png[11] = 13
	huge_png[12] = 0x49
	huge_png[13] = 0x48
	huge_png[14] = 0x44
	huge_png[15] = 0x52
	huge_png.encode_u32(16, 0)
	huge_png[18] = 0x4E
	huge_png[19] = 0x20
	huge_png[22] = 0x4E
	huge_png[23] = 0x20
	assert_bool(MapFileIO.load_from_buffer(huge_png, "png").is_err()).is_true()


func test_hmp_rejects_oversized_png_dimensions() -> void:
	var fake_png := PackedByteArray()
	fake_png.resize(24)
	fake_png[0] = 0x89
	fake_png[1] = 0x50
	fake_png[2] = 0x4E
	fake_png[3] = 0x47
	fake_png[4] = 0x0D
	fake_png[5] = 0x0A
	fake_png[6] = 0x1A
	fake_png[7] = 0x0A
	# Bad chunk type (not IHDR)
	fake_png[11] = 13
	fake_png[12] = 0x49
	fake_png[13] = 0x44
	fake_png[14] = 0x41
	fake_png[15] = 0x54
	fake_png[19] = 16
	fake_png[23] = 16
	assert_vector(HmpFile._read_png_dimensions(fake_png)).is_equal(Vector2i.ZERO)

	# Valid IHDR with high bit set (would overflow signed 32-bit Vector2i)
	fake_png[13] = 0x48
	fake_png[14] = 0x44
	fake_png[15] = 0x52
	fake_png[16] = 0x80
	fake_png[19] = 1
	assert_vector(HmpFile._read_png_dimensions(fake_png)).is_equal(Vector2i.ZERO)
