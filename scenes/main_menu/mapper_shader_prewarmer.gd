class_name MapperShaderPrewarmer
extends Node

## Warms mapper shaders inside a tiny hidden SubViewport after the main menu's
## first frame so WebGL2 compiles and caches them before the user enters a room.

const _MAPPER_3D_SHADERS: Array[String] = [
	"res://scenes/mapper/player/player_body.gdshader",
	"res://scenes/mapper/player/typing_indicator.gdshader",
	"res://scenes/mapper/map/brush_preview.gdshader",
	"res://scenes/mapper/map/map_text.gdshader",
]

const _MAPPER_2D_SHADERS: Array[String] = [
	"res://scenes/mapper/ui/toolui/shaders/sv_rect.gdshader",
]

const _MAPPER_MESHES: Array[String] = [
	"res://assets/map/markings/city_mesh.tres",
	"res://assets/map/markings/fort_mesh.tres",
]

var _viewport: SubViewport
var _cam: Camera3D
var _holder_3d: Node3D
var _holder_2d: Control
var _fallback_tex: ImageTexture
var _steps: Array[Callable] = []


func _ready() -> void:
	_build_viewport()
	_queue_steps()
	_run.call_deferred()


func _build_viewport() -> void:
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(4, 4)
	_viewport.transparent_bg = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_viewport.own_world_3d = true
	add_child(_viewport)

	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.38, 0.45, 0.55)
	env_node.environment = env
	_viewport.add_child(env_node)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -90, 0)
	_viewport.add_child(sun)

	_cam = Camera3D.new()
	_cam.position = Vector3(0, 0, 3)
	_viewport.add_child(_cam)

	_holder_3d = Node3D.new()
	_viewport.add_child(_holder_3d)

	_holder_2d = Control.new()
	_holder_2d.size = Vector2(4, 4)
	_viewport.add_child(_holder_2d)

	var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	_fallback_tex = ImageTexture.create_from_image(img)


func _queue_steps() -> void:
	for path: String in _MAPPER_3D_SHADERS:
		_steps.append(_warm_3d_shader.bind(path))
	for path: String in _MAPPER_2D_SHADERS:
		_steps.append(_warm_2d_shader.bind(path))
	for path: String in _MAPPER_MESHES:
		_steps.append(_warm_multimesh.bind(path))
	_steps.append(_warm_sprite3d)


func _run() -> void:
	# Ensure the main menu renders its first frame before compiling mapper shaders.
	await RenderingServer.frame_post_draw
	if not is_inside_tree():
		return
	await get_tree().process_frame
	for step: Callable in _steps:
		if not is_inside_tree():
			return
		_clear_holders()
		step.call()
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
	queue_free()


func _clear_holders() -> void:
	for child: Node in _holder_3d.get_children():
		_holder_3d.remove_child(child)
		child.queue_free()
	for child: Node in _holder_2d.get_children():
		_holder_2d.remove_child(child)
		child.queue_free()


func _warm_3d_shader(path: String) -> void:
	var shader := load(path) as Shader
	if shader == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = shader
	if path.ends_with("brush_preview.gdshader"):
		mat.set_shader_parameter("brush_mask", _fallback_tex)
		mat.set_shader_parameter("map_00", _fallback_tex)
		mat.set_shader_parameter("map_10", _fallback_tex)
		mat.set_shader_parameter("map_01", _fallback_tex)
		mat.set_shader_parameter("map_11", _fallback_tex)
		mat.set_shader_parameter("preview_enabled", true)
	elif path.ends_with("player_body.gdshader"):
		mat.set_shader_parameter("albedo_texture", _fallback_tex)
		mat.set_shader_parameter("face_texture", _fallback_tex)
	elif path.ends_with("typing_indicator.gdshader"):
		mat.set_shader_parameter("spriteTexture", _fallback_tex)
	var mesh_inst := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	mesh_inst.mesh = quad
	mesh_inst.material_override = mat
	_holder_3d.add_child(mesh_inst)


func _warm_2d_shader(path: String) -> void:
	var shader := load(path) as Shader
	if shader == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = shader
	var rect := ColorRect.new()
	rect.size = Vector2(4, 4)
	rect.material = mat
	_holder_2d.add_child(rect)


func _warm_multimesh(mesh_path: String) -> void:
	var mesh := load(mesh_path) as Mesh
	if mesh == null:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = 1
	mm.set_instance_transform(0, Transform3D.IDENTITY)
	mm.set_instance_color(0, Color.WHITE)
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	var marker_mat := StandardMaterial3D.new()
	marker_mat.vertex_color_use_as_albedo = true
	marker_mat.albedo_color = Color.WHITE
	marker_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	inst.material_override = marker_mat
	_holder_3d.add_child(inst)


func _warm_sprite3d() -> void:
	var sprite := Sprite3D.new()
	sprite.texture = _fallback_tex
	sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_holder_3d.add_child(sprite)
