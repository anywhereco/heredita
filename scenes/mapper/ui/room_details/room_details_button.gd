extends Button


## Operator status can change at any point, so this is checked continually
func _process(_delta: float) -> void:
	visible = State.room != null and State.player != null and State.player.privileged()


func _pressed() -> void:
	var prompt_res := Prompts.new_fullscreen_prompt()
	if prompt_res.is_ok():
		var prompt: PromptInstance = prompt_res.val()
		prompt.add_child(preload("res://scenes/mapper/ui/room_details/room_details.tscn").instantiate())
