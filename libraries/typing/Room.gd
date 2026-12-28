class_name Room

# Keep in sync with the limits in the API server's utils/tags.py
const MAX_DEFAULT_TAGS := 16
const MAX_CUSTOM_TAGS := 5
const MAX_TAG_LENGTH := 24
const MAX_ERA_LENGTH := 48
const MAX_NAME_LENGTH := 64
const MAX_DESCRIPTION_LENGTH := 1000

var name := "Unnamed Room"
var description := ""
var player_limit := 8
var password := ""
var tags: Array[String] = []
var custom_tags: Array[String] = []
var era_override := ""  ## empty means the era follows the calendar

var map: MapData

## ReactiveDictionary[int, Player]
var players: ReactiveDictionary = ReactiveDictionary.new({})
var player_ids_chronological: Array[int] = []
var id_iterator := 0  #next id for use
var close_on_empty := true

var creator_ip: String
var banned_ips := []


## Turns untrusted input into a list of at most `limit` unique, non-empty tags
static func clean_tags(value: Variant, limit: int) -> Array[String]:
	var result: Array[String] = []
	if value is not Array:
		return result
	for item: Variant in value:
		if result.size() >= limit:
			break
		if item is not String:
			continue
		var tag := (item as String).strip_edges().left(MAX_TAG_LENGTH)
		if tag and tag not in result:
			result.append(tag)
	return result


## The details that operators can change in-game
func details() -> Dictionary:
	return {
		"name": name,
		"description": description,
		"tags": tags,
		"custom_tags": custom_tags,
		"era_override": era_override
	}


## Applies untrusted details, keeping the old value of anything missing or malformed
func apply_details(data: Dictionary) -> void:
	if data.get("name") is String:
		var new_name := (data["name"] as String).strip_edges().left(MAX_NAME_LENGTH)
		if new_name:
			name = new_name
	if data.get("description") is String:
		description = (data["description"] as String).left(MAX_DESCRIPTION_LENGTH)
	if data.get("tags") is Array:
		tags = clean_tags(data["tags"], MAX_DEFAULT_TAGS)
	if data.get("custom_tags") is Array:
		custom_tags = clean_tags(data["custom_tags"], MAX_CUSTOM_TAGS)
	if data.get("era_override") is String:
		era_override = (data["era_override"] as String).strip_edges().left(MAX_ERA_LENGTH)


func taken_usernames() -> Array[String]:
	var l: Array[String] = []
	for player_id: int in players.keys():
		if players.getv(player_id).logged_in:
			l.append(players.getv(player_id).username)
	return l


func player_info() -> Dictionary:
	var l := {}
	for player_id: int in players.keys():
		l[player_id] = players.getv(player_id).get_client_info()
	return l


func to_json() -> Dictionary:
	return {
		"name": name,
		"description": description,
		"player_count": players.size(),
		"player_limit": player_limit,
		"password_protected": not password.is_empty()
	}


func to_json_for_server() -> Dictionary:
	var players_json: Array[Dictionary] = []
	for player: Player in players.value.values():
		players_json.append(player.get_info())
	
	return {
		"name": name,
		"description": description,
		"player_count": players.size(),
		"player_limit": player_limit,
		"password_protected": not password.is_empty(),
		"players": players_json,
		"tags": tags,
		"custom_tags": custom_tags,
		"year": map.calendar.year,
		"era_override": era_override
	}
