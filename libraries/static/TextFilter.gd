class_name TextFilter

enum { MODE_NONE, MODE_OFFENSIVE, MODE_FULL }

static var filter_mode := MODE_OFFENSIVE

static var filter_offensive := []
static var filter_other := []

static var _compiled_offensive: Array[RegEx] = []
static var _compiled_full: Array[RegEx] = []


static func _static_init() -> void:
	while not HTTP:
		await RenderingServer.frame_pre_draw
	if HTTP.is_node_ready():
		load_filter_lists()
	else:
		HTTP.ready.connect(load_filter_lists)


static func load_filter_lists() -> void:
	var filters := await HTTP.request(Statics.HEREDITA_URL, "filter")
	if filters.is_err():
		return
	var payload: Variant = filters.val()
	if payload is not Dictionary:
		return
	var payload_dict := payload as Dictionary
	var offensive: Variant = payload_dict.get("offensive", [])
	var other: Variant = payload_dict.get("other", [])
	filter_offensive = offensive if offensive is Array else []
	filter_other = other if other is Array else []
	_compile_filters()


static func _escape_regex(text: String) -> String:
	var special := "\\.^$*+?{}[]()|"
	var out := ""
	for ch: String in text:
		if ch in special:
			out += "\\"
		out += ch
	return out


static func _compile_word_list(words: Array) -> Array[RegEx]:
	var compiled: Array[RegEx] = []
	for entry: Variant in words:
		if entry is not String:
			continue
		var word := entry as String
		if word.is_empty():
			continue
		var regex := RegEx.create_from_string(
			"(?i)(?<![A-Z])%s(?:s?)(?![A-Z])" % _escape_regex(word)
		)
		if regex != null:
			compiled.append(regex)
	return compiled


static func _compile_filters() -> void:
	_compiled_offensive = _compile_word_list(filter_offensive)
	_compiled_full = _compile_word_list(filter_offensive + filter_other)


static func grawlix(text: String) -> String:
	return "-".repeat(text.length())


static func filter_text(text: String) -> String:
	filter_mode = Settings.getv("filter_mode")
	if filter_mode == MODE_NONE:
		return text
	var regexes: Array[RegEx] = (
		_compiled_offensive if filter_mode == MODE_OFFENSIVE else _compiled_full
	)
	for regex: RegEx in regexes:
		for m: RegExMatch in regex.search_all(text):
			text = (
				text.substr(0, m.get_start()) + grawlix(m.get_string()) + text.substr(m.get_end())
			)
	return text
