class_name ImagePickingCoordinator
extends MarginContainer

const GALLERY_ITEM = preload("uid://bj8dbj28fas7r")
@onready var placeholder: Label = $LoadingPlaceholder
@onready var elements: HBoxContainer = $Gallery/Elements

var pending_loads := 0
var current_picked := "blank"


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	var http_request := HTTPRequest.new()
	add_child(http_request)
	http_request.request_completed.connect(self._initial_request_completed.bind(http_request))
	http_request.request("%s/gallery/" % Statics.HEREDITA_URL)


func _initial_request_completed(
	result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, http_request: HTTPRequest
) -> void:
	if is_instance_valid(http_request):
		http_request.queue_free()
	if result != HTTPRequest.RESULT_SUCCESS:
		placeholder.text = tr("roomcreate/gallery.fail")
		return
	if response_code != 200:
		placeholder.text = tr("roomcreate/gallery.fail")
		return
	var json: Variant = JSON.parse_string(body.get_string_from_utf8())
	if json is not Array:
		placeholder.text = tr("roomcreate/gallery.fail")
		return
	placeholder.hide()
	for entry: Variant in json as Array:
		if entry is not Dictionary:
			continue
		var item_data := entry as Dictionary
		if item_data.get("name") is not String or item_data.get("id") is not String:
			continue
		var attribution: Variant = item_data.get("attribution")
		if attribution != null and attribution is not String:
			attribution = null
		var item := GALLERY_ITEM.instantiate()
		item.setup(self, item_data["name"], attribution, item_data["id"])
		elements.add_child(item)
