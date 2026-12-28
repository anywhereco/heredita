extends VBoxContainer

@onready var text_box: ChatTextBox = find_child("ChatTextBox")
@onready var send_button: Button = find_child("ChatSendButton")
@onready var scroll: ScrollContainer = find_child("ChatScroll")
@onready var messages: RichTextLabel = find_child("ChatMessages")
var players_listed := []
var text_box_default_placeholder: String
var messages_text_full := ""

var muted := false
var muted_text := ""  #used to restore text if unmuted

const TYPING_TIMER = 4 #seconds typing indicator should last
var typing_timer: float = 0

const MAX_LINES = 500

func _ready() -> void:
	text_box_default_placeholder = text_box.placeholder_text
	scroll.resized.connect(_update_messages_width)
	_update_messages_width()
	if State.room:
		$PanelContainer/MarginContainer/ChatSP.hide()
		text_box.editable = true
		text_box.text_changed.connect(is_typing)
		text_box.text_submitted.connect(send_typed_message.unbind(1))
		send_button.disabled = false
		send_button.pressed.connect(send_typed_message)
		State.client.message_received.connect(receive_message)


func _update_messages_width() -> void:
	messages.custom_minimum_size.x = scroll.size.x - scroll.get_v_scroll_bar().size.x


func _process(delta: float) -> void:
	if typing_timer > 0:
		typing_timer = max(0, typing_timer-delta)
		if typing_timer == 0:
			State.client.send("typing_status", 0)

func is_typing() -> void:
	var text := text_box.text
	if text:
		if typing_timer == 0:
			State.client.send("typing_status", 1)
		typing_timer = TYPING_TIMER
	else:
		typing_timer = 0
		State.client.send("typing_status", 0)

func send_typed_message() -> void:
	if text_box.text.strip_edges():
		send_message(text_box.text)
		text_box.text = ""


func send_message(message: String) -> void:
	State.client.send("chat_message", message)
	typing_timer = 0
	State.client.send("typing_status", 0)
	if Settings.getv("unfocus_on_chat_submission", true):
		text_box.release_focus()
	#TODO put things in chat for system events too (like banning/kicking)


func receive_message(event: String, user_id: int, message: Variant) -> void:
	if event == "chat_message" and message is String:
		add_chat_message(user_id, message as String)
	elif event == "is2_player_join":
		var player: Player = State.room.players.getv(message["player_id"])
		if player == null:
			return
		add_message("[b]%s[/b]" % (tr("mapper/chat.player_joined") % Markdown.bb_escape(player.username)))
		log_message(tr("mapper/chat.player_joined") % player.username)
	elif event == "is2_player_exit":
		var player: Player = State.room.players.getv(message)
		if player == null:
			return
		add_message("[b]%s[/b]" % (tr("mapper/chat.player_left") % Markdown.bb_escape(player.username)))
		log_message(tr("mapper/chat.player_left") % player.username)
	elif event == "is2_player_status_update":
		var is_muted: bool = State.player != null and State.player.status.get("muted", false)
		if is_muted and not muted:
			text_box.editable = false
			text_box.placeholder_text = tr("mapper/chat.muted")
			muted_text = text_box.text
			muted = true
			text_box.text = ""
		elif not is_muted and muted:
			text_box.editable = true
			text_box.placeholder_text = text_box_default_placeholder
			text_box.text = muted_text
			muted_text = ""
			muted = false


func add_chat_message(sender_id: int, message: String) -> void:
	var player: Player = State.room.players.getv(sender_id)
	var main_name: String = player.status.get("rp_name", player.username)
	if player.status.has("rp_name"):
		add_message(
			"[b]%s[/b] (%s): %s" % [Markdown.bb_escape(main_name),
									Markdown.bb_escape(player.username),
									Markdown.bb_escape(TextFilter.filter_text(message))]
		)
		log_message("%s (%s): %s" % [main_name, player.username, message])
	else:
		add_message(
			"[b]%s[/b]: %s" % [Markdown.bb_escape(player.username),
							   Markdown.bb_escape(TextFilter.filter_text(message))]
		)
		log_message("%s: %s" % [player.username, message])

func add_message(message: String) -> void:
	var newline := "\n" if messages.get_total_character_count() > 0 else ""
	messages.append_text(newline + message)
	while messages.get_paragraph_count() > MAX_LINES:
		messages.remove_paragraph(0)
		
func log_message(message: String) -> void:
	var newline := "\n" if messages_text_full else ""
	@warning_ignore("unsafe_call_argument")
	messages_text_full += newline + message

func _unhandled_key_input(event: InputEvent) -> void:
	if text_box.has_focus():
		return
	if event.is_action_pressed("chat_focus"):
		text_box.grab_focus.call_deferred()
