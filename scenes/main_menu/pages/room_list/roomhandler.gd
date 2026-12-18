class_name RoomHandler
extends VBoxContainer

const MAPPER_3D_PATH := "res://scenes/mapper/mapper3d.tscn"
const GAME_LOADING := preload("res://scenes/main_menu/pages/room_list/game_loading.tscn")
const PASSWORD_PROMPT := preload("res://libraries/ui/infernosocket/PasswordPrompt.tscn")
const REFRESH_SECONDS := 30.0

@onready var loading_placeholder: CenterContainer = $LoadingPlaceholder
@onready var loading_placeholder_label: Label = $LoadingPlaceholder/Label
@onready var create: HBoxContainer = $Create
@onready var filters: RoomFilters = %Filters
var loading_placeholder_text: String

static var _instance: RoomHandler

var _game_loading := false
var _list_request := 0  # so that only the newest room list request gets shown
var _mapper_load_started := false
var _game_load_finishing := false
var _game_load_detail := ""
var _game_load_progress: Array = []
var _pending_map: MapData
var _loading_prompt: PromptInstance
var _loading_prompt_spinner: Spinner
var _loading_prompt_label: Label
var _password_prompt: PromptInstance
var _password_content: RoomPasswordPrompt

var _buffered_map_data: PackedByteArray = PackedByteArray()
var _mapper_ready := false


func _ready() -> void:
	_instance = self
	loading_placeholder_text = loading_placeholder_label.text
	filters.changed.connect(_load_rooms.bind(true, false))
	filters.descriptions_loaded.connect(_apply_tag_descriptions)
	_load_rooms()
	var refresh := Timer.new()
	refresh.wait_time = REFRESH_SECONDS
	refresh.autostart = true
	refresh.timeout.connect(_load_rooms.bind(true, true))
	add_child(refresh, false, Node.INTERNAL_MODE_FRONT)


func _process(delta: float) -> void:
	if _game_loading:
		_update_game_loading(delta)


## A quiet load keeps the current list on screen until the new one has arrived
func _load_rooms(quiet: bool = false, keep_on_error: bool = false) -> void:
	if _game_loading:
		return
	_list_request += 1
	var request := _list_request
	if not quiet:
		_clear_rooms()
		loading_placeholder_label.text = loading_placeholder_text
		loading_placeholder.show()

	var rooms := await HTTP.request(
		Statics.HEREDITA_URL, "rooms", HTTPClient.METHOD_GET, State.user.token, filters.query()
	)
	if not is_inside_tree() or request != _list_request or _game_loading:
		return
	# Error responses (e.g. rate limiting) are dictionaries too, but their values aren't rooms
	if (
		rooms.is_err()
		or rooms.val() is not Dictionary
		or not rooms.val().values().all(func(room: Variant) -> bool: return room is Dictionary)
	):
		if not keep_on_error:
			_clear_rooms()
			loading_placeholder_label.text = tr("roomlist/loading.failed")
			loading_placeholder.show()
		return
	_clear_rooms()
	if rooms.val().is_empty():
		var empty_key := "roomlist/loading.nomatch" if filters.is_filtering() else "roomlist/loading.empty"
		loading_placeholder_label.text = tr(empty_key)
		loading_placeholder.show()
		return
	for room_id: String in rooms.val():
		var room: Dictionary = rooms.val()[room_id]
		var friends: Array[Player]
		var friends_raw: Variant = room.get("friends")
		if friends_raw is Array:
			for friend: Variant in friends_raw:
				if friend is Dictionary:
					friends.append(Player.from_info(friend as Dictionary))
		var chips: Array[TagChip] = []
		var era_raw: Variant = room.get("era")
		if era_raw is String and not (era_raw as String).is_empty():
			chips.append(TagChip.of(era_raw as String, TagChip.Kind.ERA))
		var year := ""
		var year_raw: Variant = room.get("year")
		if year_raw is float:
			year = Calendar.format_year(int(year_raw as float))
		elif year_raw is int:
			year = Calendar.format_year(year_raw as int)
		var tags_raw: Variant = room.get("tags")
		if tags_raw is Array:
			for tag: Variant in tags_raw:
				if tag is String:
					var tag_str := tag as String
					chips.append(
						TagChip.of(
							tag_str, TagChip.Kind.DEFAULT, false, filters.tag_description(tag_str)
						)
					)
		var custom_raw: Variant = room.get("custom_tags")
		if custom_raw is Array:
			for tag: Variant in custom_raw:
				if tag is String:
					chips.append(TagChip.of(tag as String, TagChip.Kind.CUSTOM))
		add_child(
			RoomTemplate.of(
				self,
				room_id,
				room["name"] as String,
				room["description"] as String,
				room["player_count"] as int,
				room["player_limit"] as int,
				room.get("password_protected", false) as bool,
				year,
				friends,
				chips
			)
		)
	move_child(loading_placeholder, -1)
	move_child(create, -1)
	loading_placeholder.hide()


func _apply_tag_descriptions() -> void:
	for child: Node in get_children():
		if child is RoomTemplate and child.is_node_ready():
			for chip: Node in child.tag_list.get_children():
				if chip is TagChip and chip.kind == TagChip.Kind.DEFAULT:
					chip.set_description(filters.tag_description(chip.text))


func _clear_rooms() -> void:
	for child: Node in get_children():
		if child is RoomTemplate:
			remove_child(child)
			child.queue_free()


func _request_mapper_threaded_load() -> Error:
	var status := ResourceLoader.load_threaded_get_status(MAPPER_3D_PATH)
	if (
		status == ResourceLoader.THREAD_LOAD_IN_PROGRESS
		or status == ResourceLoader.THREAD_LOAD_LOADED
	):
		return OK
	return ResourceLoader.load_threaded_request(MAPPER_3D_PATH, "PackedScene", false)


func enter_mapper(map: MapData = null) -> void:
	if _mapper_load_started:
		return
	_pending_map = map
	_buffered_map_data.clear()
	_mapper_load_started = true
	_game_load_finishing = false
	_game_load_progress.clear()
	_set_game_load_detail(tr("roomlist/loading.mapper.prepare"))

	var err := _request_mapper_threaded_load()
	if err != OK:
		_fail_game_load(tr("roomlist/loading.mapper.start_failed"))


func _update_game_loading(delta: float) -> void:
	if not _mapper_load_started:
		return

	if not _game_load_finishing:
		var status := ResourceLoader.load_threaded_get_status(
			MAPPER_3D_PATH,
			_game_load_progress
		)
		match status:
			ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				var percent := 0
				if not _game_load_progress.is_empty():
					percent = roundi((_game_load_progress[0] as float) * 100.0)
					_set_spinner_progress(percent)
				_game_load_detail = tr("roomlist/loading.mapper.resources") % percent
			ResourceLoader.THREAD_LOAD_LOADED:
				_game_load_finishing = true
				_set_spinner_indeterminate()
				_game_load_detail = tr("roomlist/loading.mapper.starting")
				_finish_mapper_load.call_deferred()
			ResourceLoader.THREAD_LOAD_FAILED:
				_fail_game_load(tr("roomlist/loading.mapper.failed"))
				return
			ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				_fail_game_load(tr("roomlist/loading.mapper.not_found"))
				return

	_set_game_loading_text()


func _set_game_loading_text() -> void:
	if is_instance_valid(_loading_prompt_label):
		_loading_prompt_label.text = _game_load_detail
	else:
		loading_placeholder_label.text = _game_load_detail


static func _close_prompt_after_frame(prompt: PromptInstance) -> void:
	if is_instance_valid(prompt):
		Prompts.close_prompt(prompt.idx)


func _finish_mapper_load() -> void:
	var mapper_scene := ResourceLoader.load_threaded_get(MAPPER_3D_PATH) as PackedScene
	if mapper_scene == null:
		_fail_game_load(tr("roomlist/loading.mapper.failed"))
		return
	var mapper := mapper_scene.instantiate() as MapperRoot
	if mapper == null:
		_fail_game_load(tr("roomlist/loading.mapper.create_failed"))
		return
	var loading_prompt := _loading_prompt
	_loading_prompt = null
	_loading_prompt_spinner = null
	_loading_prompt_label = null
	if not _buffered_map_data.is_empty():
		Map._instance.set_data(MapData.deserialize(_buffered_map_data))
		Map._instance.finish_resync()
	elif _pending_map != null:
		Map._instance.set_data(_pending_map)
	var old_scene := get_tree().current_scene
	get_tree().root.add_child(mapper)
	get_tree().current_scene = mapper
	if is_instance_valid(loading_prompt) and TopLevel.ui != null:
		var prompt_root := loading_prompt.get_parent().get_parent()
		if is_instance_valid(prompt_root):
			prompt_root.reparent(TopLevel.ui, false)
			RenderingServer.frame_post_draw.connect(
				_close_prompt_after_frame.bind(loading_prompt), CONNECT_ONE_SHOT
			)
		else:
			Prompts.close_prompt(loading_prompt.idx)
	elif is_instance_valid(loading_prompt):
		Prompts.close_prompt(loading_prompt.idx)
	if old_scene != null:
		old_scene.queue_free()
	_mapper_ready = true


func _fail_game_load(message: String) -> void:
	_game_loading = false
	_mapper_load_started = false
	_game_load_finishing = false
	_pending_map = null
	_close_game_loading_prompt()
	loading_placeholder.show()
	loading_placeholder_label.text = message


func _begin_game_loading(message: String) -> void:
	_game_loading = true
	_mapper_load_started = false
	_game_load_finishing = false
	_game_load_progress.clear()
	_show_game_loading_prompt()
	_set_spinner_indeterminate()
	_set_game_load_detail(message)


func _show_game_loading_prompt() -> void:
	if is_instance_valid(_loading_prompt):
		return
	var prompt_res := Prompts.new_fullscreen_prompt()
	if prompt_res.is_err():
		loading_placeholder.show()
		return
	_loading_prompt = prompt_res.val()
	_loading_prompt.make_uncloseable()

	var content := GAME_LOADING.instantiate()
	_loading_prompt_spinner = content.get_node("Content/Spinner")
	_loading_prompt_label = content.get_node("Content/Status")
	_loading_prompt.add_child(content)


func _close_game_loading_prompt() -> void:
	if is_instance_valid(_loading_prompt):
		Prompts.close_prompt(_loading_prompt.idx)
	_loading_prompt = null
	_loading_prompt_spinner = null
	_loading_prompt_label = null


func _set_spinner_indeterminate() -> void:
	if not is_instance_valid(_loading_prompt_spinner):
		return
	_loading_prompt_spinner.status = Spinner.Status.SPINNING


func _set_spinner_progress(percent: int) -> void:
	if not is_instance_valid(_loading_prompt_spinner):
		return
	_loading_prompt_spinner.min_value = 0
	_loading_prompt_spinner.max_value = 100
	_loading_prompt_spinner.set_progressing(percent)


func _set_game_load_detail(message: String) -> void:
	_game_load_detail = message
	_set_game_loading_text()


func _client_loading_status_updated(details: Dictionary) -> void:
	var message := details.get("message", "") as String
	if message.is_empty():
		return
	if details.get("failed", false):
		_fail_game_load(message)
		return
	if details.has("map_size"):
		var map_size_kb := ceili((details["map_size"] as int) / 1024.0)
		message = tr("network/status.map_size").format({
			"message": message,
			"size": "%d" % map_size_kb,
		})
	_set_game_load_detail(message)


func _request_password() -> void:
	if is_instance_valid(_password_prompt):
		return
	var result := Prompts.new_fullscreen_prompt()
	if result.is_err():
		State.client.close(1000, "Could not create login prompt")
		return
	_password_prompt = result.val()
	_password_content = PASSWORD_PROMPT.instantiate()
	_password_content.password_submitted.connect(State.client.submit_password)
	_password_prompt.prompt_closed.connect(_password_prompt_closed)
	_password_prompt.add_child(_password_content)


func _password_rejected(attempts_remaining: int) -> void:
	if attempts_remaining <= 0:
		_close_password_prompt()
		State.client.close()
	elif is_instance_valid(_password_content):
		_password_content.show_attempts(attempts_remaining)
	else:
		_fail_game_load(tr("network/password.rejected"))
		State.client.close()


func _password_prompt_closed() -> void:
	_password_prompt = null
	_password_content = null
	State.client.close()


func _close_password_prompt() -> void:
	if is_instance_valid(_password_prompt):
		_password_prompt.prompt_closed.disconnect(_password_prompt_closed)
		_password_prompt.close()
	_password_prompt = null
	_password_content = null


func join_room(_id: String, creation: Dictionary = {}, map: MapData = null) -> void:
	if _game_loading:
		return
	_begin_game_loading(tr("network/status.connecting"))
	_request_mapper_threaded_load()
	if creation:
		assert(map != null, "Attempted to create room with no map")
		State.client = InfernoSocketClient.new(Statics.SERVER_URL, 0, creation, map.serialize())
	else:
		State.client = InfernoSocketClient.new(Statics.SERVER_URL, int(_id))
	State.client.connected_to_server.connect(
		_set_game_load_detail.bind(tr("network/status.connected_waiting"))
	)
	State.client.loading_status_updated.connect(_client_loading_status_updated)
	State.client.password_requested.connect(_request_password)
	State.client.password_rejected.connect(_password_rejected)
	State.client.password_accepted.connect(_close_password_prompt)
	State.client.connection_closed.connect(premature_close)
	State.client.handshake_complete.connect(enter_mapper.bind(map))
	State.client.binary_message_received.connect(_buffer_binary_data)
	get_tree().root.add_child(State.client)


func _buffer_binary_data(event: int, _player_id: int, _flags: int, details: PackedByteArray) -> void:
	if event != ISUtil.BinaryEvents.SYNC_MAP or _mapper_ready:
		return
	_buffered_map_data = details


func premature_close() -> void:
	_close_password_prompt()
	var reason := State.client.socket.get_close_code()
	var reason_text := State.client.socket.get_close_reason()
	print("Failed to join room: %d" % reason)
	if _game_loading and not _mapper_load_started:
		var message := tr("roomlist/join.failed") % reason
		var localized_reason := ""
		match reason:
			4096:
				localized_reason = tr("network/close.request_rejected")
			4097:
				localized_reason = tr("network/close.password_attempts")
			4099:
				localized_reason = tr("network/close.username_invalid")
			4100:
				localized_reason = tr("network/close.username_in_use")
			4101:
				localized_reason = tr("network/close.token_invalid")
			5000, 6145:
				localized_reason = tr("network/close.banned")
			5001:
				localized_reason = tr("network/close.kicked")
			6144:
				localized_reason = tr("network/close.capacity")
			6146:
				localized_reason = tr("network/close.room_not_found")
		if localized_reason.is_empty():
			localized_reason = reason_text
		if not localized_reason.is_empty():
			message = tr("roomlist/join.failed.reason") % [message, localized_reason]
		_fail_game_load(message)
