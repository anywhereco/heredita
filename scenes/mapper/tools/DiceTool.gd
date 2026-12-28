class_name DiceTool
extends Resource

const COOLDOWN: float = 0.5

var min_roll: int = 1
var max_roll: int = 6
var cooldown: float = 0
var _client: InfernoSocketClient


func _init() -> void:
	if State.client:
		_client = State.client
		_client.message_received.connect(message_received)


func disconnect_client() -> void:
	if is_instance_valid(_client) and _client.message_received.is_connected(message_received):
		_client.message_received.disconnect(message_received)
	_client = null


func _map_ready() -> void:
	UIRoot._instance.dice_ui.size_controller.value_changed.connect(_size_changed.unbind(1))
	_size_changed()


func _size_changed() -> void:
	max_roll = int(UIRoot._instance.dice_ui.size_controller.value)


func dice_events(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if cooldown > 0:
			return
		var settings: Dictionary = {"max": max_roll, "min": min_roll}
		var position_2: Vector2 = MapperRoot._instance.get_node("LocalPlayer").mouse_pos_on_map()
		if not position_2.is_finite():
			return
		var position: Vector3 = Vector3(position_2.x, DiceBubble.HOVER, position_2.y)
		if State.client:
			State.client.send(
				"dice", {"position": ISUtil.from_vec3(position), "settings": settings}
			)
			cooldown = COOLDOWN
		else:
			display_result(position, -2, Dice.roll(settings))


func message_received(event: String, player_id: int, details: Variant) -> void:
	if event == "dice_result" and player_id == -1:
		@warning_ignore("unsafe_call_argument")
		display_result(
			ISUtil.to_vec3(details["position"]),
			details["player_id"],
			DiceResult.from_data(details["result"] as Dictionary)
		)


func display_result(position: Vector3, player_id: int, result: DiceResult) -> void:
	if not is_instance_valid(MapperRoot._instance):
		return
	var result_string: String
	if result["outcome"] is float or result["outcome"] is int:
		@warning_ignore("unsafe_call_argument")
		result_string = str(int(result["outcome"]))
	elif result["outcome"] is Array:
		pass  #this doesnt happen yet so we dont have to deal with it
	var roller := ""
	if State.client and State.room and State.room.players.has(player_id):
		roller = tr("mapper/dice.roller") % State.room.players.getv(player_id).username
	var dice_bubble := DiceBubble.create(result["die_string"] as String, result_string, roller)
	MapperRoot._instance.add_child(dice_bubble)
	dice_bubble.position = position


func _process(delta: float) -> void:
	cooldown = maxf(0.0, cooldown - delta)
