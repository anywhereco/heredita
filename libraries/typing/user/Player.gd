class_name Player

var peer_id: int
var username: String
var logged_in: bool
var profile := {}
var rank: UserEnums.Rank
var status: Dictionary
var operator: bool


func _init(peer: int, dict: Dictionary) -> void:
	peer_id = peer
	username = dict["username"]
	logged_in = dict["logged_in"]
	operator = dict.get("operator", false)
	rank = dict.get("rank", UserEnums.Rank.PLAYER)
	#serverside
	status = dict.get("status", {})
	#clientside
	profile = dict.get("profile", {})


func get_info() -> Dictionary:
	return {
		"username": username,
		"logged_in": logged_in,
		"profile": profile,
		"operator": operator,
		"rank": rank
	}


func get_client_info() -> Dictionary:
	var info := get_info()
	info["status"] = status
	return info


func admin_privileged() -> bool:
	return rank >= UserEnums.Rank.ADMIN


func privileged() -> bool:
	return operator or (rank >= UserEnums.Rank.MODERATOR)


func privileged_over(player: Player) -> bool:
	if operator and not player.operator and player.rank < UserEnums.Rank.MODERATOR:
		return true
	else:
		return rank > player.rank


static func from_info(dict: Dictionary) -> Player:
	return Player.new(-2, dict)
