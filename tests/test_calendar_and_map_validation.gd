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
