class_name PlayerMovement
extends Node3D

static var _local_inst: PlayerMovement

var local: bool = true

var frame_data: Dictionary = {}  #outgoing if local, incoming if non-local
var requested_update: bool = true  #used to send data if a new player joins

@onready var camera_pivot: Node3D = $CameraPivot
@onready var camera: PlayerCamera3D = $CameraPivot/CameraArm/PlayerCamera
@onready var map: Map = $/root/Mapper3D/Map

var bubbles: Array[ChatBubble] = []

const SPEED = 5.0
const SPRINT_MULT = 5.0
const JUMP_VELOCITY = 4.5

const MAX_NAME_VIEW_DISTANCE = 15
const MAX_BUBBLES = 5

var jump: bool = false
var jump_new: bool = false
var forwards: bool = false
var backwards: bool = false
var left: bool = false
var right: bool = false

var camera_rotation: float = 0.0
var velocity: Vector3 = Vector3.ZERO
var _on_floor: bool = true
var was_on_floor_last_frame: bool = false
var using_rp_name: bool = false
var typing: bool = false


func is_on_floor() -> bool:
	return _on_floor


func _ready() -> void:
	if local:
		if State.client:
			State.client.message_received.connect(received_message_local)
		_local_inst = self
	else:
		State.client.message_received.connect(received_message)
		$CameraPivot.queue_free()
		$Name.show()


func received_message(event: String, _player_id: int, details: Variant) -> void:
	if event == "is2_player_status_update":
		if details.get("player_id") == int(name):
			var player: Player = State.room.players.getv(int(name))
			var real_name: String = player.username
			var rp_name: String = player.status.get("rp_name", "")
			if rp_name:
				using_rp_name = true
				$RealName.show()
				$RealName.text = real_name
				$Name.text = rp_name
			else:
				using_rp_name = false
				$RealName.hide()
				$Name.text = real_name
			if bool(player.status.get("typing", 0)) != typing:
				typing = !typing
				$TypingIndicator.visible = typing

func received_message_local(event: String, _player_id: int, details: Variant) -> void:
	if event == "player_update_request":
		requested_update = true
	if event == "is2_player_status_update":
		if details.get("player_id") == State.client.player_id:
			var player: Player = State.player
			var rp_name: String = player.status.get("rp_name", "")
			if rp_name:
				$Name.show()
				$Name.text = rp_name
			else:
				$Name.hide()

func setup_velocity(direction: Vector3, delta: float) -> void:
	var target_vel := (
		direction * SPEED * (SPRINT_MULT if Input.is_action_pressed("sprint") else 1.0)
	)
	var clock: float
	if direction:
		clock = -60 if is_on_floor() else -40
		direction *= SPEED
	else:
		clock = -25 if is_on_floor() else -15

	var weight: float = 1.0 - exp(clock * delta)

	var horizontal_vel := Vector2(velocity.x, velocity.z)
	var horizontal_target := Vector2(target_vel.x, target_vel.z)
	var dist_sq := horizontal_vel.distance_squared_to(horizontal_target)

	# If we are very close to the target, snap to it to avoid infinite tiny calculations
	if dist_sq < 0.002:
		velocity.x = target_vel.x
		velocity.z = target_vel.z
	else:
		velocity.x = lerp(velocity.x, target_vel.x, weight)
		velocity.z = lerp(velocity.z, target_vel.z, weight)


func _unhandled_input(event: InputEvent) -> void:
	if local:
		if event.is_action_pressed("jump"):
			jump_new = true
		elif event.is_action_released("jump"):
			jump = false
		if event.is_action("move_forwards"):
			forwards = event.is_pressed()
		if event.is_action("move_backwards"):
			backwards = event.is_pressed()
		if event.is_action("move_left"):
			left = event.is_pressed()
		if event.is_action("move_right"):
			right = event.is_pressed()


func _physics_process(delta: float) -> void:
	if not local and frame_data:
		@warning_ignore("unsafe_call_argument")
		position = ISUtil.to_vec3(frame_data["position"])
		@warning_ignore("unsafe_call_argument")
		rotation = ISUtil.to_vec3(frame_data["rotation"])
		@warning_ignore("unsafe_call_argument")
		velocity = ISUtil.to_vec3(frame_data["velocity"])
		camera_rotation = frame_data["camera_rotation"]
		jump = frame_data["jump"]
		frame_data = {}
	else:
		if jump:
			jump_new = false
		if jump_new:
			jump = true
		# Add the gravity.
		if not is_on_floor():
			velocity.y -= 9.8 * delta

		# Handle jump.
		if (jump_new and is_on_floor()) or (jump and is_on_floor() and not was_on_floor_last_frame):
			velocity.y = JUMP_VELOCITY

		# Get the input direction and handle the movement/deceleration.
		var input_dir := Vector2(right, backwards) - Vector2(left, forwards)
		var direction := transform.basis * Vector3(input_dir.x, 0, input_dir.y)
		if local:
			camera_rotation = camera_pivot.rotation.y
		direction = direction.rotated(Vector3.UP, camera_rotation).normalized()

		setup_velocity(direction, delta)

		var pos2: Vector2 = Vector2(position.x, position.z)

		if map.loaded and map.map_world_bounds.has_area() and not map.map_world_bounds.has_point(pos2):
			var map_size := map.map_world_bounds.size
			if map.hwrap and map_size.x > 0.0 and not map.map_world_bounds.has_point(Vector2(position.x, map.map_world_bounds.position.y)):
				var old_position := position
				position.x = fposmod(position.x + map_size.x / 2.0, map_size.x) - map_size.x / 2.0 #wrap position
				if local:
					camera_pivot.move_with(old_position, position)
			if map.vwrap and map_size.y > 0.0 and not map.map_world_bounds.has_point(Vector2(map.map_world_bounds.position.x, position.z)):
				var old_position := position
				position.z = fposmod(position.z + map_size.y / 2.0, map_size.y) - map_size.y / 2.0 #wrap position
				if local:
					camera_pivot.move_with(old_position, position)

		was_on_floor_last_frame = _on_floor
		position += velocity * delta
		if position.y <= 0.0:
			position.y = 0.0
			if velocity.y < 0.0:
				velocity.y = 0.0
			_on_floor = true
		else:
			_on_floor = false
		if local:
			var old_frame_data := frame_data
			frame_data = {
				"position": [position.x, position.y, position.z],
				"rotation": [rotation.x, rotation.y, rotation.z],
				"velocity": [velocity.x, velocity.y, velocity.z],
				"camera_rotation": camera_rotation,
				"jump": jump
			}
			if State.client:
				if old_frame_data != frame_data or requested_update:
					State.client.send_binary(
						ISUtil.BinaryEvents.AVATAR_UPDATE,
						0,
						ISUtil.encode_avatar_update(
							position, rotation, velocity, camera_rotation, jump
						)
					)
					requested_update = false


func add_bubble(message: String) -> void:
	var bubble := ChatBubble.create(TextFilter.filter_text(message))
	bubbles.insert(0, bubble)
	for idx in bubbles.size():
		bubbles[idx].root_position = $BubbleAnchor.position
		bubbles[idx].bubble_position = idx
		if idx >= MAX_BUBBLES:
			bubbles[idx].queue_free()
	if len(bubbles) > MAX_BUBBLES:
		bubbles.resize(MAX_BUBBLES)
	bubble.fading.connect(bubbles.erase.bind(bubble))
	add_child(bubble)


func sort_bubbles() -> void:
	var total_offset := ChatBubble.BUBBLE_ASCENSION
	for b in bubbles:
		b.root_position = $BubbleAnchor.position
		if $Name.visible:
			b.root_position.y += $Name.pixel_size * $Name.font_size
		if $TypingIndicator.visible:
			b.root_position.y += $TypingIndicator.pixel_size * $TypingIndicator.texture.get_height()
		b.position_offset = total_offset
		if b.is_node_ready():
			total_offset += b.get_height() + ChatBubble.BUBBLE_EXTRA_ASCENSION


func mouse_pos_on_map() -> Vector2:
	var mouse_position := get_viewport().get_mouse_position()  #VirtualMouse._instance.position
	var _camera: Camera3D = camera_pivot.get_node("CameraArm/PlayerCamera")
	# The map is at zero on the Y axis
	var intersect: Variant = Plane.PLANE_XZ.intersects_ray(
		_camera.project_ray_origin(mouse_position), _camera.project_ray_normal(mouse_position)
	)
	if intersect is not Vector3:
		return -Vector2.INF
	@warning_ignore("unsafe_call_argument")
	var intersect_pos: Vector2 = Vector2(intersect.x, intersect.z)
	return intersect_pos


func _process(_delta: float) -> void:
	if not local:
		if PlayerMovement._local_inst != null:
			$PlayerShape.ghost(
				position.distance_squared_to(PlayerMovement._local_inst.position) < 0.81
			)
		@warning_ignore("unsafe_call_argument")
		var name_distance: float = get_tree().root.get_camera_3d().global_position.distance_to(
			$Name.global_position
		)
		$Name.pixel_size = 0.0025 * sqrt(name_distance)
		$Name.visible = name_distance < MAX_NAME_VIEW_DISTANCE
		$RealName.pixel_size = 0.0015 * sqrt(name_distance)
		$RealName.visible = using_rp_name and name_distance < MAX_NAME_VIEW_DISTANCE
	else:
		@warning_ignore("unsafe_call_argument")
		var name_distance: float = get_tree().root.get_camera_3d().global_position.distance_to(
			$Name.global_position
		)
		$Name.pixel_size = 0.0025 * sqrt(name_distance)
	sort_bubbles()
