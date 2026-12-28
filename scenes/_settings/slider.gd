extends HBoxContainer

var setting: ReactiveFloat

var percent := false
var log10 := false
var _dragging := false

@onready var slider: HSlider = $Slider


func _ready() -> void:
	setting.value_changed.connect(_setting_changed)
	_setting_changed(setting)  #initial update
	_set_label(setting.value)


func _get_value() -> float:
	if log10:
		return Math.exp10(slider.value)
	else:
		return slider.value


func _set_label(value: float) -> void:
	if percent:
		$Value.text = "%d%%" % roundi(value * 100.0)
	else:
		$Value.text = "%.2f" % value


func _slider_drag_started() -> void:
	_dragging = true


func _slider_changed(_value: float) -> void:
	_set_label(_get_value())
	if not _dragging:
		setting.value = _get_value()


func _slider_let_go(_value_changed: bool) -> void:
	_dragging = false
	setting.value = _get_value()


func _setting_changed(_setting: ReactiveFloat) -> void:
	if log10:
		slider.set_value_no_signal(Math.log10(setting.value))
	else:
		slider.set_value_no_signal(setting.value)
	_set_label(setting.value)
