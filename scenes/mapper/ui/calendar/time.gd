class_name TimekeepingUI
extends HBoxContainer

@onready var pause: Button = $PauseMargin/Pause
@onready var configure: Button = $ConfMargin/Configure

@onready var date: Label = $TimeInner/Date
@onready var year: Label = $TimeInner/Year
@onready var time: Label = $TimeInner/Time

const PAUSE_IMG = preload("uid://5530a3jumjn0")
const PLAY_IMG = preload("uid://bnp8cynxn3io4")

const CALENDAR_MODIFY = preload("uid://o1ehxmubcjv8")


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if not State.player.privileged():
		pause.hide()
		configure.hide()
	State.client.message_received.connect(message_received)

func message_received(event: String, _player_id: int, details: Variant) -> void:
	if event == "is2_player_operator_status_update":
		var player_id: int = details.get("player_id")
		if player_id == State.client.player_id:
			var priv := State.player != null and State.player.privileged()
			pause.visible = priv
			configure.visible = priv

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta: float) -> void:
	var calendar := Map._instance.calendar
	date.text = calendar.date_string()
	year.text = calendar.year_string()
	time.text = calendar.time_string(Settings.getv("enable_seconds", true))
	pause.icon = PLAY_IMG if calendar.paused else PAUSE_IMG


func _on_pause_pressed() -> void:
	if not State.player.privileged():
		return

	var calendar := Map._instance.calendar
	calendar.paused = not calendar.paused

	if calendar.paused:
		pause.icon = PLAY_IMG
	else:
		pause.icon = PAUSE_IMG

	State.client.send("calendar_sync", calendar.to_json())


func _on_configure_pressed() -> void:
	if not State.player.privileged():
		return

	var promptres := Prompts.new_fullscreen_prompt()
	if promptres.is_err():
		return
	var prompt: PromptInstance = promptres.val()

	var ui := CALENDAR_MODIFY.instantiate()

	prompt.add_child(ui)
