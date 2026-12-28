extends PanelContainer
class_name PromptInstance

signal prompt_closed

var idx := -1
var closeable := true
var _closed := false

var closing_paused := ReactiveBool.new(false)
var close_queued := ReactiveBool.new(false)

@onready var blur: ColorRect = self.get_parent().get_parent() as ColorRect


func _ready() -> void:
	closing_paused.value_changed.connect(_closing_paused_changed)


func _input(event: InputEvent) -> void:
	var mouseEvent := event as InputEventMouseButton
	if (
		mouseEvent is InputEventMouseButton
		and mouseEvent.is_pressed()
		and mouseEvent.button_index == 1
	):
		var evLocal := make_input_local(mouseEvent) as InputEventMouseButton
		if (
			closeable
			and idx == Prompts.prompts.size() - 1
			and not Prompts.prompt_already_closed
			and not Rect2(Vector2(0, 0), size).has_point(evLocal.position)
		):
			close()


func _unhandled_input(_event: InputEvent) -> void:
	get_viewport().set_input_as_handled()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).keycode == KEY_F3:
		return
	get_viewport().set_input_as_handled()


func _closing_paused_changed(_r: ReactiveBool) -> void:
	if closing_paused.value:
		return
	if not close_queued.value:
		return
	close()


func _unregister() -> void:
	var prompt_idx := Prompts.prompts.find(self)
	if prompt_idx != -1:
		Prompts.prompts.remove_at(prompt_idx)
		Prompts._update_prompt_ids()
	Prompts.in_prompt = not Prompts.prompts.is_empty()


func _enter_tree() -> void:
	if not _closed and idx != -1 and not Prompts.prompts.has(self):
		Prompts.prompts.append(self)
		Prompts._update_prompt_ids()
		Prompts.in_prompt = true


func _exit_tree() -> void:
	_unregister()


func close() -> void:
	if _closed:
		return
	if closing_paused.value:
		close_queued.value = true
		return
	_closed = true
	Prompts.prompt_already_closed = true
	_unregister()
	prompt_closed.emit()
	blur.queue_free()


func make_uncloseable() -> void:
	closeable = false


func hide_prompt() -> void:
	blur.hide()


func show_prompt() -> void:
	blur.show()


func hide_panel() -> void:
	theme_type_variation = &"HiddenPanel"


func show_panel() -> void:
	theme_type_variation = &"Prompt"
