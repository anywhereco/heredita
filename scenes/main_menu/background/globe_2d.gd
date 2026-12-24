extends ColorRect

var _mat: ShaderMaterial
var _spin := 0.0
var _time := 0.0


func _ready() -> void:
	_mat = material as ShaderMaterial


func _process(delta: float) -> void:
	_spin += 0.125 * delta
	_time += delta
	if _mat != null:
		_mat.set_shader_parameter("spin_angle", _spin)
		_mat.set_shader_parameter("time_sec", _time)
