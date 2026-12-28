extends Button

func _pressed() -> void:
	close()

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause_menu"):
		var my_prompt := Prompts.get_prompt_in(self)
		if my_prompt != null and not Prompts.prompts.is_empty() and Prompts.prompts.back() == my_prompt:
			get_viewport().set_input_as_handled()
			close.call_deferred()
			# We call this deferred so close is only called at the end
			# of the frame, i.e. after the UI's menu button tries to open the menu

func close() -> void:
	UIRoot._instance.menu_button.pause_menu_open = false
	Prompts.close_top_prompt()
