extends Button


func _pressed() -> void:
	var ui := UIRoot._instance
	var chat: Node = ui.find_child("ChatBox", true, false)
	var buffer: PackedByteArray = (chat.messages_text_full as String).to_utf8_buffer()
	ui.menu_button.pause_menu_open = false
	Prompts.close_top_prompt()
	# The dialog is parented to the UI, as this button goes away with the pause menu
	FilePrompter.save(ui, buffer, "chat_log.txt", "chat_log")
