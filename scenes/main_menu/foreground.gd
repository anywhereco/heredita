class_name MainMenuForeground
extends CanvasLayer

@onready var switch_element: Control = $SwitchElement
static var _instance: MainMenuForeground

enum Page { LANDING, ROOM_LIST }

var page: Page = Page.LANDING

# pages
const LANDING = preload("uid://crasgtic6vnmh")
const ROOM_LIST = preload("uid://cww8q0kd7eghb")

func _init() -> void:
	_instance = self

func _ready() -> void:
	TopLevel.ui = self
	var prewarmer := MapperShaderPrewarmer.new()
	add_child(prewarmer)

func swap_page(new_page: Page) -> void:
	var inst: Node
	match new_page:
		Page.LANDING:
			inst = LANDING.instantiate()
		Page.ROOM_LIST:
			inst = ROOM_LIST.instantiate()
	switch_element.add_child(inst)
	switch_element.get_child(0).queue_free()
	switch_element.get_child(0).hide()
