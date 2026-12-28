extends Node

const SAVE_PATH: String = "user://settings.cfg"

var settings_data: SettingsHolder = preload("res://settings.tres")

var settings: ReactiveDictionary = ReactiveDictionary.new({})


func getv(setting: String, fallback: Variant = null) -> Variant:
	if settings.has(setting):
		return settings.getv(setting).value
	if fallback == null:
		var res := settings_data.gets(setting)
		return res.default if res != null else null
	return fallback


func getv_strict(setting: String) -> Variant:
	return settings.getv(setting).value


func get_reactive(setting: String) -> Reactive:
	return settings.getv(setting)


func _init() -> void:
	settings_data.cache_mappings()
	_load_settings()
	for setting in settings_data.settings:
		if settings.has(setting):
			continue
		
		var res := settings_data.gets(setting)
		if res is SliderSetting:
			@warning_ignore("unsafe_call_argument")
			settings.setv(setting, ReactiveFloat.new(res.default))
		elif res is ToggleSetting:
			@warning_ignore("unsafe_call_argument")
			settings.setv(setting, ReactiveBool.new(res.default))
		elif res is DropdownSetting:
			@warning_ignore("unsafe_call_argument")
			settings.setv(setting, ReactiveInt.new(res.default))
			
	settings.value_changed.connect(_save_settings.unbind(1))

func _ready() -> void:
	pass


func _load_settings() -> Error:
	settings = ReactiveDictionary.new({})
	var config := ConfigFile.new()
	var err := config.load(SAVE_PATH)
	if err:
		return err
	for category in settings_data.categories:
		for setting: StringName in settings_data.category_map[category]:
			var res := settings_data.gets(setting)
			if res == null:
				continue
			var value: Variant = config.get_value(category, setting, null)
			if res is SliderSetting:
				var slider := res as SliderSetting
				var fval: float = float(slider.default)
				if Verify.is_numeric(value):
					@warning_ignore("unsafe_call_argument")
					var raw_f := float(value)
					if is_finite(raw_f):
						fval = clampf(raw_f, slider.min_value, slider.max_value)
				settings.setv(setting, ReactiveFloat.new(fval))
			elif res is ToggleSetting:
				var toggle := res as ToggleSetting
				var bval: bool = bool(toggle.default) if value is not bool else (value as bool)
				settings.setv(setting, ReactiveBool.new(bval))
			elif res is DropdownSetting:
				var dropdown := res as DropdownSetting
				var ival: int = int(dropdown.default)
				if Verify.is_numeric(value):
					@warning_ignore("unsafe_call_argument")
					var raw_i := float(value)
					if is_finite(raw_i):
						ival = clampi(int(raw_i), 0, maxi(0, dropdown.options.size() - 1))
				settings.setv(setting, ReactiveInt.new(ival))
			
	return OK


func _save_settings() -> Error:
	var config := ConfigFile.new()
	for category in settings_data.categories:
		for setting: StringName in settings_data.category_map[category]:
			config.set_value(category, setting, settings.getv(setting).value)
	return config.save(SAVE_PATH)
