extends GdUnitTestSuite


func _make_test_image(w: int = 32, h: int = 16) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))  # Water
	img.set_pixel(4, 5, Color(0.2, 0.6, 0.8, 1.0))  # Land
	img.set_pixel(10, 8, Color(0.9, 0.1, 0.3, 1.0))
	return img


func _make_overlay_png(color: Color = Color(1.0, 0.5, 0.0, 0.5)) -> PackedByteArray:
	var img := Image.create(16, 8, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return img.save_png_to_buffer()


func _make_zip_buffer(entries: Dictionary) -> PackedByteArray:
	var tmp := "user://_test_zip_%d.hmp" % Time.get_ticks_usec()
	var packer := ZIPPacker.new()
	assert_int(packer.open(tmp)).is_equal(OK)
	for path: Variant in entries.keys():
		var data: PackedByteArray = entries[path]
		packer.start_file(String(path))
		packer.write_file(data)
		packer.close_file()
	packer.close()
	var bytes := FileAccess.get_file_as_bytes(tmp)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	return bytes


func test_identifier_validation() -> void:
	assert_bool(HmpFile.is_valid_identifier("city_01-A")).is_true()
	assert_bool(HmpFile.is_valid_identifier("global_0123456789abcdef")).is_true()
	assert_bool(HmpFile.is_valid_identifier("a".repeat(128))).is_true()

	assert_bool(HmpFile.is_valid_identifier("")).is_false()
	assert_bool(HmpFile.is_valid_identifier("a".repeat(129))).is_false()
	assert_bool(HmpFile.is_valid_identifier("has space")).is_false()
	assert_bool(HmpFile.is_valid_identifier("../escape")).is_false()
	assert_bool(HmpFile.is_valid_identifier("dot.name")).is_false()
	assert_bool(HmpFile.is_valid_identifier(123)).is_false()


func test_hmp_full_round_trip() -> void:
	var hmp := HmpFile.new()
	hmp.basemap = _make_test_image(64, 32)
	hmp.created_with = "TestTool 1.2"
	hmp.last_edited_with = "Heredita 0.5.4"
	hmp.pixel_size = 0.05
	hmp.h_wrap = false
	hmp.v_wrap = true
	hmp.calendar = {
		"minutes_per_year": 24.5,
		"year": -44,
		"month": 2,
		"day": 15,
		"hour": 14,
		"minute": 30,
		"second": 12.75,
		"paused": true,
	}
	hmp.markings["city"] = [{
		"id": "rome_1",
		"position": [12.5, 8.25],
		"scale": 1.5,
		"rotation": 0.75,
		"color": [0.9, 0.2, 0.1],
		"name": "Rome",
	}]
	hmp.markings["fort"] = [{
		"id": "fort_north",
		"position": [30.0, 10.0],
		"scale": 2.0,
		"rotation": 1.5,
		"color": [0.2, 0.2, 0.2],
		"name": "North Gate",
	}]
	hmp.texts = [{
		"id": "lbl_1",
		"text": "Mare Nostrum",
		"size": 6.5,
		"color": [0.1, 0.2, 0.9],
		"points": [[5.0, 5.0], [15.0, 10.0], [35.0, 10.0], [50.0, 5.0]],
	}]
	var ov_png := _make_overlay_png()
	hmp.overlays = [{
		"id": "global_ov1",
		"name": "Terrain",
		"opacity": 0.4,
		"filtering_mode": "nearest",
		"png": ov_png,
	}]

	var buf := hmp.write_to_buffer()
	assert_bool(HmpFile.is_hmp_buffer(buf)).is_true()

	var res := HmpFile.read_from_buffer(buf)
	assert_bool(res.is_ok()).is_true()
	var loaded := res.file
	assert_int(loaded.version_major).is_equal(1)
	assert_int(loaded.version_minor).is_equal(0)
	assert_str(loaded.created_with).is_equal("TestTool 1.2")
	assert_str(loaded.last_edited_with).is_equal("Heredita 0.5.4")
	assert_float(loaded.pixel_size).is_equal_approx(0.05, 0.0001)
	assert_bool(loaded.h_wrap).is_false()
	assert_bool(loaded.v_wrap).is_true()
	assert_int(int(loaded.calendar["year"])).is_equal(-44)
	assert_int(int(loaded.calendar["month"])).is_equal(2)
	assert_int(int(loaded.calendar["day"])).is_equal(15)
	assert_float(float(loaded.calendar["second"])).is_equal_approx(12.75, 0.0001)
	assert_bool(bool(loaded.calendar["paused"])).is_true()

	assert_vector(loaded.basemap.get_size()).is_equal(Vector2i(64, 32))
	assert_float(loaded.basemap.get_pixel(0, 0).a).is_equal_approx(0.0, 0.01)
	assert_float(loaded.basemap.get_pixel(4, 5).r).is_equal_approx(0.2, 0.01)

	assert_int(loaded.markings["city"].size()).is_equal(1)
	assert_str(String(loaded.markings["city"][0]["name"])).is_equal("Rome")
	assert_int(loaded.markings["fort"].size()).is_equal(1)
	assert_str(String(loaded.markings["fort"][0]["id"])).is_equal("fort_north")

	assert_int(loaded.texts.size()).is_equal(1)
	assert_str(String(loaded.texts[0]["text"])).is_equal("Mare Nostrum")

	assert_int(loaded.overlays.size()).is_equal(1)
	assert_str(String(loaded.overlays[0]["id"])).is_equal("global_ov1")
	assert_str(String(loaded.overlays[0]["name"])).is_equal("Terrain")
	assert_str(String(loaded.overlays[0]["filtering_mode"])).is_equal("nearest")
	assert_float(float(loaded.overlays[0]["opacity"])).is_equal_approx(0.4, 0.0001)


func test_version_handling_and_minor_preservation() -> void:
	var base_png := _make_test_image(16, 16).save_png_to_buffer()
	var data_json := JSON.stringify({
		"created_with": "FutureTool 2.0",
		"last_edited_with": "FutureTool 2.0",
		"pixel_size": 0.1,
		"h_wrap": true,
		"v_wrap": false,
		"calendar": HmpFile.default_calendar(),
		"future_field": {"nested": 42},
	}).to_utf8_buffer()
	var markings_json := JSON.stringify({
		"city": [],
		"port": [{"id": "port_1", "position": [1.0, 2.0]}],
	}).to_utf8_buffer()
	var texts_json := "[]".to_utf8_buffer()
	var extra_bytes := "hello future".to_utf8_buffer()

	# Minor version 1.10 should load and preserve unknown fields/files
	var buf_1_10 := _make_zip_buffer({
		"version.txt": "1.10".to_utf8_buffer(),
		"basemap.png": base_png,
		"data.json": data_json,
		"markings.json": markings_json,
		"texts.json": texts_json,
		"future/meta.txt": extra_bytes,
	})
	var res := HmpFile.read_from_buffer(buf_1_10)
	assert_bool(res.is_ok()).is_true()
	assert_int(res.file.version_major).is_equal(1)
	assert_int(res.file.version_minor).is_equal(10)
	assert_bool(res.file.extra_data_fields.has("future_field")).is_true()
	assert_bool(res.file.extra_marking_types.has("port")).is_true()
	assert_bool(res.file.extra_files.has("future/meta.txt")).is_true()

	# Re-write and re-read: preserved fields and files should still be present
	var res2 := HmpFile.read_from_buffer(res.file.write_to_buffer())
	assert_bool(res2.is_ok()).is_true()
	assert_int(int(res2.file.extra_data_fields["future_field"]["nested"])).is_equal(42)
	assert_bool(res2.file.extra_marking_types.has("port")).is_true()
	assert_str(res2.file.extra_files["future/meta.txt"].get_string_from_utf8()).is_equal("hello future")

	# Major version 2.0 must fail with UNSUPPORTED_VERSION
	var buf_2_0 := _make_zip_buffer({
		"version.txt": "2.0".to_utf8_buffer(),
		"basemap.png": base_png,
		"data.json": data_json,
		"markings.json": markings_json,
		"texts.json": texts_json,
	})
	var res_2 := HmpFile.read_from_buffer(buf_2_0)
	assert_bool(res_2.is_err()).is_true()
	assert_int(res_2.error).is_equal(HmpFile.HmpError.UNSUPPORTED_VERSION)

	# Malformed version.txt must fail with INVALID_VERSION
	var buf_bad_ver := _make_zip_buffer({
		"version.txt": "1.2.3".to_utf8_buffer(),
		"basemap.png": base_png,
		"data.json": data_json,
		"markings.json": markings_json,
		"texts.json": texts_json,
	})
	var res_bad := HmpFile.read_from_buffer(buf_bad_ver)
	assert_bool(res_bad.is_err()).is_true()
	assert_int(res_bad.error).is_equal(HmpFile.HmpError.INVALID_VERSION)


func test_errors_on_missing_files_and_bad_archive() -> void:
	var bad_res := HmpFile.read_from_buffer("not a zip".to_utf8_buffer())
	assert_bool(bad_res.is_err()).is_true()
	assert_int(bad_res.error).is_equal(HmpFile.HmpError.INVALID_ARCHIVE)

	var missing_res := HmpFile.read_from_buffer(_make_zip_buffer({
		"version.txt": "1.0".to_utf8_buffer(),
	}))
	assert_bool(missing_res.is_err()).is_true()
	assert_int(missing_res.error).is_equal(HmpFile.HmpError.MISSING_REQUIRED_FILE)


func test_validation_clamping_and_unmatched_overlays() -> void:
	var base_png := _make_test_image(20, 10).save_png_to_buffer()
	var buf := _make_zip_buffer({
		"version.txt": "1.0".to_utf8_buffer(),
		"basemap.png": base_png,
		"data.json": JSON.stringify({
			"pixel_size": 99.0,
			"calendar": {"minutes_per_year": 0.00001, "year": 2000, "month": 0, "day": 1, "hour": 0, "minute": 0, "second": 0.0, "paused": false},
		}).to_utf8_buffer(),
		"markings.json": JSON.stringify({
			"city": [
				{"id": "dup_id", "position": [1.0, 2.0], "scale": 99.0, "rotation": 0.0, "color": [1.0, 0.5, 0.0, 0.25], "name": "A"},
				{"id": "bad id!", "position": [1.0, 2.0], "scale": 1.0, "rotation": 0.0, "color": [1.0, 1.0, 1.0], "name": "Bad"},
			],
			"fort": [
				{"id": "dup_id", "position": [3.0, 4.0], "scale": 1.0, "rotation": 0.0, "color": [1.0, 1.0, 1.0], "name": "Dup"},
			],
		}).to_utf8_buffer(),
		"texts.json": JSON.stringify([
			{
				"id": "txt_1",
				"text": "Line1\nLine2",
				"size": 50.0,
				"color": [0.5, 0.5, 0.5, 0.5],
				"points": [[-5.0, 0.0], [5.0, 5.0], [10.0, 5.0], [100.0, 100.0]],
			}
		]).to_utf8_buffer(),
		"overlays/orphan_png.png": _make_overlay_png(),
		"overlays/orphan_json.json": JSON.stringify({"name": "Orphan"}).to_utf8_buffer(),
		"overlays/valid_ov.png": _make_overlay_png(),
		"overlays/valid_ov.json": JSON.stringify({"name": "Valid", "opacity": 2.5}).to_utf8_buffer(),
	})

	var res := HmpFile.read_from_buffer(buf)
	assert_bool(res.is_ok()).is_true()
	var f := res.file
	assert_float(f.pixel_size).is_equal_approx(HmpFile.MAX_PIXEL_SIZE, 0.0001)
	assert_float(float(f.calendar["minutes_per_year"])).is_equal_approx(HmpFile.MIN_MINUTES_PER_YEAR, 0.00001)

	# City accepted with clamped scale & RGB; bad id and cross-type duplicate fort dropped
	assert_int(f.markings["city"].size()).is_equal(1)
	assert_float(float(f.markings["city"][0]["scale"])).is_equal_approx(HmpFile.MAX_MARKING_SCALE, 0.0001)
	assert_int((f.markings["city"][0]["color"] as Array).size()).is_equal(3)
	assert_int(f.markings["fort"].size()).is_equal(0)

	# Text sanitized and clamped
	assert_int(f.texts.size()).is_equal(1)
	assert_str(String(f.texts[0]["text"])).is_equal("Line1 Line2")
	assert_float(float(f.texts[0]["size"])).is_equal_approx(HmpFile.MAX_TEXT_SIZE, 0.0001)
	assert_float(float(f.texts[0]["points"][0][0])).is_equal_approx(0.0, 0.0001)
	assert_float(float(f.texts[0]["points"][3][0])).is_equal_approx(20.0, 0.0001)
	assert_float(float(f.texts[0]["points"][3][1])).is_equal_approx(10.0, 0.0001)

	# Only matched overlay kept, opacity clamped, default filter linear
	assert_int(f.overlays.size()).is_equal(1)
	assert_str(String(f.overlays[0]["id"])).is_equal("valid_ov")
	assert_float(float(f.overlays[0]["opacity"])).is_equal_approx(1.0, 0.0001)
	assert_str(String(f.overlays[0]["filtering_mode"])).is_equal("linear")


func test_map_file_io_adapter_and_legacy() -> void:
	var md := MapData.new()
	md.image = _make_test_image(64, 32)
	md.map_width = 64
	md.created_with = "ExternalEditor 2.1"
	md.pixel_size = 0.08
	md.hwrap = false
	md.vwrap = true
	md.calendar = Calendar.new(10.0, 1453)
	md.markings.append({
		"id": "city_a",
		"marking_type": "city",
		"position": [10.0, 12.0],
		"scale": 1.2,
		"rotation": 0.5,
		"color": [0.8, 0.2, 0.2],
		"name": "Alpha",
	})
	md.texts.apply_update({
		"op": "create",
		"id": "t_1",
		"text": "Empire",
		"size": 4.0,
		"color": [0.1, 0.1, 0.1],
		"points": [[5.0, 5.0], [20.0, 5.0], [40.0, 5.0], [55.0, 5.0]],
	}, Vector2(64, 32))
	md.overlays.apply_update({
		"op": "create",
		"id": "global_abc",
		"name": "Borders",
		"opacity": 0.3,
		"filter": "nearest",
		"image": _make_overlay_png(),
	})

	# Save as .hmp and reload via MapFileIO
	var hmp_buf := MapFileIO.save_hmp_buffer(md)
	var hmp_raw := HmpFile.read_from_buffer(hmp_buf)
	assert_bool(hmp_raw.is_ok()).is_true()
	assert_str(hmp_raw.file.created_with).is_equal("ExternalEditor 2.1")
	assert_str(hmp_raw.file.last_edited_with).is_equal(MapFileIO.current_editor_string())

	var loaded_res := MapFileIO.load_from_buffer(hmp_buf, "hmp")
	assert_bool(loaded_res.is_ok()).is_true()
	var loaded: MapData = loaded_res.val()
	assert_str(loaded.created_with).is_equal("ExternalEditor 2.1")
	assert_float(loaded.pixel_size).is_equal_approx(0.08, 0.0001)
	assert_bool(loaded.hwrap).is_false()
	assert_bool(loaded.vwrap).is_true()
	assert_int(loaded.calendar.year).is_equal(1453)
	assert_int(loaded.markings.size()).is_equal(1)
	assert_str(String(loaded.markings[0]["marking_type"])).is_equal("city")
	assert_int(loaded.texts.labels.size()).is_equal(1)
	assert_int(loaded.overlays.overlays.size()).is_equal(1)
	assert_str(String(loaded.overlays.overlays["global_abc"]["filter"])).is_equal("nearest")

	# Legacy .map buffer still loads via MapFileIO
	var legacy_buf := md.serialize_with_header()
	var legacy_res := MapFileIO.load_from_buffer(legacy_buf, "map")
	assert_bool(legacy_res.is_ok()).is_true()
	assert_int((legacy_res.val() as MapData).calendar.year).is_equal(1453)

	# Bundled default map.hmp loads cleanly
	var default_res := MapFileIO.load_from_file("res://assets/map/maps/map.hmp")
	assert_bool(default_res.is_ok()).is_true()
	assert_vector((default_res.val() as MapData).image.get_size()).is_equal(Vector2i(4096, 2048))


func test_extras_survive_full_mapdata_and_network_round_trip() -> void:
	var base_png := _make_test_image(16, 16).save_png_to_buffer()
	var buf := _make_zip_buffer({
		"version.txt": "1.7".to_utf8_buffer(),
		"basemap.png": base_png,
		"data.json": JSON.stringify({
			"created_with": "CustomEditor 3.0",
			"last_edited_with": "CustomEditor 3.0",
			"pixel_size": 0.1,
			"h_wrap": true,
			"v_wrap": false,
			"calendar": HmpFile.default_calendar(),
			"custom_editor_meta": {"grid": true},
		}).to_utf8_buffer(),
		"markings.json": JSON.stringify({
			"city": [],
			"fort": [],
			"lighthouse": [{"id": "lh_1", "position": [2.0, 3.0]}],
		}).to_utf8_buffer(),
		"texts.json": "[]".to_utf8_buffer(),
		"custom_editor/project.txt": "keep me safe".to_utf8_buffer(),
	})

	# Load into MapData, simulate network serialize/deserialize, then save back to .hmp
	var loaded_res := MapFileIO.load_from_buffer(buf, "hmp")
	assert_bool(loaded_res.is_ok()).is_true()
	var synced := MapData.deserialize((loaded_res.val() as MapData).serialize())
	var resaved_buf := MapFileIO.save_hmp_buffer(synced)

	var reread := HmpFile.read_from_buffer(resaved_buf)
	assert_bool(reread.is_ok()).is_true()
	assert_int(reread.file.version_major).is_equal(1)
	assert_int(reread.file.version_minor).is_equal(7)
	assert_str(reread.file.created_with).is_equal("CustomEditor 3.0")
	assert_str(reread.file.last_edited_with).is_equal(MapFileIO.current_editor_string())
	assert_bool(bool(reread.file.extra_data_fields["custom_editor_meta"]["grid"])).is_true()
	assert_bool(reread.file.extra_marking_types.has("lighthouse")).is_true()
	assert_str(reread.file.extra_files["custom_editor/project.txt"].get_string_from_utf8()).is_equal("keep me safe")
