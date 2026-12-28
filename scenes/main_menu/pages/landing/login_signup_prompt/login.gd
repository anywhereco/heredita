extends VBoxContainer

const error_color = Color(0.91, 0.38, 0.38)

var tween: Tween

var error_label: ErrorLabelForLogin

@onready var username: LineEdit = $Username
@onready var password: LineEdit = $Password
@onready var button: Button = $Button


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	error_label = find_parent("LoginSignupPrompt").find_child("ErrorLabel")
	if State.user.username != "":
		username.text = State.user.username
		password.grab_focus()

	State.user.failed.connect(callback)


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	pass


func _login_btn() -> void:
	if State.user.is_request_in_flight():
		return
	if tween:
		tween.kill()
	tween = create_tween().set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)
	for i in 10:
		tween.tween_property(button, "modulate", Color(.8, .8, .8), .5)
		tween.tween_property(button, "modulate", Color.WHITE, .5)
	tween.tween_callback(func() -> void: error_label.err(tr("login/error.timeout")))
	tween.set_parallel(true)
	tween.tween_callback(func() -> void: button.modulate = error_color)
	tween.tween_property(button, "modulate", Color.WHITE, 2)

	if not State.user.user_initialized.is_connected(close):
		State.user.user_initialized.connect(close)
	if not State.user.failed.is_connected(callback):
		State.user.failed.connect(callback)

	State.user.login(username.text, password.text)


func close() -> void:
	if State.user.user_initialized.is_connected(close):
		State.user.user_initialized.disconnect(close)
	if State.user.failed.is_connected(callback):
		State.user.failed.disconnect(callback)
	find_parent("LoginSignupPrompt").get_parent().close()


func callback(response_code: int) -> void:
	if tween:
		tween.kill()
	if response_code == 401:
		button.modulate = error_color
		username.modulate = error_color
		password.modulate = error_color
		error_label.err(tr("login/error.invalidcredentials"))
		tween = (
			create_tween()
			.set_ease(Tween.EASE_IN)
			.set_trans(Tween.TRANS_QUINT)
			.set_parallel(true)
		)
		tween.tween_property(button, "modulate", Color.WHITE, 2)
		tween.tween_property(username, "modulate", Color.WHITE, 2)
		tween.tween_property(password, "modulate", Color.WHITE, 2)
	else:
		button.modulate = error_color
		error_label.err(tr("login/error.servererror.short"))
		tween = create_tween().set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUINT)
		tween.tween_property(button, "modulate", Color.WHITE, 2)
