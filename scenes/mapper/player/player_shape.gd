extends MeshInstance3D

const TURN_SPEED := 12.0

@onready var player: PlayerMovement = $".."

var last_vel := Vector2.ZERO
var vertical_target := 0.0
var last_vertical_vel := 0.0
var vertical_stretch := 1.0
var _is_ghosted := false
var _ghost_tween: Tween = null


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	mesh = mesh.duplicate_deep() # Make our own copy so transparency works as expected


func ghost(enable: bool) -> void:
	if enable == _is_ghosted:
		return
	_is_ghosted = enable
	if _ghost_tween != null and _ghost_tween.is_valid():
		_ghost_tween.kill()
	_ghost_tween = create_tween()
	var mat := (mesh as PrimitiveMesh).material
	var target_alpha := 0.2 if enable else 1.0
	if mat is ShaderMaterial:
		var color := (mat as ShaderMaterial).get_shader_parameter("albedo_color") as Color
		color.a = target_alpha
		_ghost_tween.tween_property(mat, "shader_parameter/albedo_color", color, 0.5)
	elif mat is BaseMaterial3D:
		(mat as BaseMaterial3D).transparency = (
			BaseMaterial3D.TRANSPARENCY_ALPHA if enable else BaseMaterial3D.TRANSPARENCY_DISABLED
		)
		_ghost_tween.tween_property(mat, "albedo_color:a", target_alpha, 0.5)
	if mat != null and mat.next_pass != null:
		_ghost_tween.parallel().tween_property(mat.next_pass, "albedo_color:a", target_alpha, 0.5)


func _process(delta: float) -> void:
	var vel := Vector2(player.velocity.x, -player.velocity.z)
	var angle := vel.angle()

	if vel.length_squared() > 2:  # if we aren't moving we don't want to rotate
		rotation.y -= deg_to_rad(-90)  # we need to do this so the face location matches up

		rotation.y = fposmod(lerp_angle(rotation.y, angle, TURN_SPEED * delta), TAU)

		rotation.y += deg_to_rad(-90)
	var vertical_stretch_target := 1.0 + (absf(player.velocity.y - vertical_target) * .04)
	vertical_stretch += (vertical_stretch_target - vertical_stretch) * (1 - exp(-10 * delta))
	var vertical_stretch_lesser := 1 + ((vertical_stretch - 1) * 0.5)
	scale.z = (1 + (sqrt(vel.length()) * 0.03)) / vertical_stretch_lesser
	scale.x = 1 / vertical_stretch_lesser
	scale.y = vertical_stretch
	# TODO: we probably need an actual jump start/land animation, but this handles air fluidly
	vertical_target = (vertical_target - player.velocity.y) * .06
	#if player.velocity.y - last_vertical_vel > 3:
	#print("landed", player.velocity.y - last_vertical_vel)
	#last_vertical_vel = player.velocity.y
