extends Resource
class_name PrimaryUser

signal user_initialized
signal failed(response_code: int)

var initialized: bool = false

var token: String = ""
var id: int
var rank: UserEnums.Rank
var username: String
## Will be empty if there is no email.
var email: String
var friends: Array[UserPartial]
var friend_requests_sent: Array[UserPartial]
var friend_requests_received: Array[UserPartial]

var http: HTTPRequest
var _signup_callback: Callable


func _init(_http: HTTPRequest = null, _token: String = "") -> void:
	token = _token
	http = _http


func is_request_in_flight() -> bool:
	return (
		http != null
		and (
			(_signup_callback.is_valid() and http.request_completed.is_connected(_signup_callback))
			or http.request_completed.is_connected(_set_token)
			or http.request_completed.is_connected(_set_details)
		)
	)


func signup(_username: String, password: String, _email: String) -> void:
	if is_request_in_flight():
		return
	_signup_callback = _signup_complete.bind(_username, password)
	http.request_completed.connect(_signup_callback, CONNECT_ONE_SHOT)
	var body := "username=%s&password=%s" % [_username.uri_encode(), password.uri_encode()]
	if _email:
		body += "&email=%s" % _email.uri_encode()
	var request_error := http.request(
		Statics.HEREDITA_URL + "/auth/users/new",
		["Content-Type: application/x-www-form-urlencoded"],
		HTTPClient.METHOD_POST,
		body
	)
	if request_error != OK:
		if http.request_completed.is_connected(_signup_callback):
			http.request_completed.disconnect(_signup_callback)
		_signup_callback = Callable()
		failed.emit(request_error)


@warning_ignore("unused_parameter")
func _signup_complete(
	result: int,
	response_code: int,
	headers: PackedStringArray,
	body: PackedByteArray,
	_username: String,
	_password: String
) -> void:
	if http.request_completed.is_connected(_signup_callback):
		http.request_completed.disconnect(_signup_callback)
	_signup_callback = Callable()
	if response_code >= 300:
		failed.emit(response_code)
		return
	login(_username, _password)


func login(_username: String, _password: String) -> void:
	if http.request_completed.is_connected(_set_token):
		return
	http.request_completed.connect(_set_token)
	var request_error := http.request(
		Statics.HEREDITA_URL + "/auth/token",
		["Content-Type: application/x-www-form-urlencoded"],
		HTTPClient.METHOD_POST,
		"grant_type=password&username=%s&password=%s" % [_username.uri_encode(), _password.uri_encode()]
	)
	if request_error != OK:
		if http.request_completed.is_connected(_set_token):
			http.request_completed.disconnect(_set_token)
		failed.emit(request_error)


@warning_ignore("unused_parameter")
func _set_token(
	result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray
) -> void:
	if http.request_completed.is_connected(_set_token):
		http.request_completed.disconnect(_set_token)
	if response_code >= 300:
		failed.emit(response_code)
		return
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or json.get_data() is not Dictionary:
		failed.emit(response_code)
		return
	var response: Dictionary = json.get_data()
	if not response.has("access_token"):
		failed.emit(response_code)
		return
	token = response.access_token
	initialize()


func initialize() -> void:
	if not token:
		username = ""
		email = ""
		friends = []
		friend_requests_received = []
		friend_requests_sent = []
		id = -1
		rank = UserEnums.Rank.PLAYER
		initialized = false
		failed.emit(-1) 
		return
	if http.request_completed.is_connected(_set_details):
		return
	http.request_completed.connect(_set_details)
	var request_error := http.request(
		Statics.HEREDITA_URL + "/users/me", ["Authorization: Bearer " + token.strip_edges()]
	)
	if request_error != OK:
		if http.request_completed.is_connected(_set_details):
			http.request_completed.disconnect(_set_details)
		failed.emit(request_error)


@warning_ignore("unused_parameter")
func _set_details(
	result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray
) -> void:
	if http.request_completed.is_connected(_set_details):
		http.request_completed.disconnect(_set_details)
	if result == HTTPRequest.RESULT_CANT_CONNECT:
		push_warning("Cannot connect to server (is your testing server set up?)")
		failed.emit(response_code)
		return

	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or json.get_data() is not Dictionary:
		failed.emit(response_code)
		return
	var full_response: Dictionary = json.get_data()
	
	if response_code == HTTPClient.RESPONSE_UNAUTHORIZED:
		if full_response.get("detail") == "These credentials have expired":
			for header: String in headers:
				var header_split := header.split(": ", false, 1)
				if header_split.size() >= 2 and header_split[0].to_lower() == "x-username":
					username = header_split[1]
			failed.emit(HTTPClient.RESPONSE_IM_A_TEAPOT)
			return
		failed.emit(HTTPClient.RESPONSE_UNAUTHORIZED)
		return
	
	if response_code >= 300 or not full_response.has("user") or not full_response.has("new_token"):
		failed.emit(response_code)
		return
	var response: Dictionary = full_response["user"]
	
	id = response.id
	username = response.username
	@warning_ignore("unsafe_call_argument")
	rank = UserEnums.string_to_rank(response.rank)
	email = response.email if response.email != null else ""

	friends.clear()
	for friend: Dictionary in response.friends:
		@warning_ignore("unsafe_call_argument")
		friends.append(
			UserPartial.new(friend.id, friend.username, UserEnums.string_to_rank(friend.rank))
		)

	friend_requests_sent.clear()
	for friend: Dictionary in response.sent_friend_requests:
		@warning_ignore("unsafe_call_argument")
		friend_requests_sent.append(
			UserPartial.new(friend.id, friend.username, UserEnums.string_to_rank(friend.rank))
		)

	friend_requests_received.clear()
	for friend: Dictionary in response.received_friend_requests:
		@warning_ignore("unsafe_call_argument")
		friend_requests_received.append(
			UserPartial.new(friend.id, friend.username, UserEnums.string_to_rank(friend.rank))
		)
	
	token = full_response["new_token"]["access_token"]
	
	initialized = true
	user_initialized.emit()
