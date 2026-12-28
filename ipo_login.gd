extends Node
## Indie Player One • Godot 4. One interactive device login at a time.
signal challenge(url: String, code: String)
signal authenticated(player_id: String, access_token: String, expires_in: int)
signal failed(reason: String)

signal dismissed

const SDK_VERSION := "0.7.0"
const APPLE_LIBRARY := "res://addons/ipo/apple/macos/ipo.gdextension"
var refresh_token := ""
var username := ""
var display_name := ""
var _attempt := 0
var _code := ""
var _view := ""
var _android: Object
var _hosted_forms := false

func _exit_tree() -> void:
	cancel()

func _process(_delta: float) -> void:
	if _view_dismissed():
		cancel()
		dismissed.emit()

func _view_dismissed() -> bool:
	if _android != null:
		return not _android.loginActive()
	return not _view.is_empty() and OS.get_environment("IPO_VIEW_REQUEST") != _view

func _close_view() -> void:
	if _android != null:
		_android.endLogin()
		_android = null
	elif not _view.is_empty() and OS.get_environment("IPO_VIEW_REQUEST") == _view:
		OS.unset_environment("IPO_VIEW_REQUEST")
	_view = ""
	_code = ""
	set_process(false)

func open_in_app(register := false) -> bool:
	if _code.is_empty() or not _view.is_empty() or DisplayServer.get_name() == "headless":
		return false
	var mode := "register" if register else ("login" if _hosted_forms else "device")
	if OS.get_name() == "Android" and Engine.has_singleton("AndroidRuntime"):
		var adapter = JavaClassWrapper.wrap("com.indieplayerone.IpoLogin")
		var request := mode + ":" + _code
		if adapter == null or not adapter.beginLogin(Engine.get_singleton("AndroidRuntime").getActivity(), request):
			return false
		_android = adapter
		_view = request
		set_process(true)
		return true
	if OS.get_name() == "macOS" and not GDExtensionManager.is_extension_loaded(APPLE_LIBRARY):
		if not FileAccess.file_exists(APPLE_LIBRARY) or GDExtensionManager.load_extension(APPLE_LIBRARY) != GDExtensionManager.LOAD_STATUS_OK:
			return false
	if not OS.get_name() in ["macOS", "iOS"] or OS.get_environment("IPO_VIEW_AVAILABLE") != "1":
		return false
	_view = mode + ":" + _code
	OS.set_environment("IPO_VIEW_REQUEST", _view)
	set_process(true)
	return true

func cancel() -> void:
	refresh_token = ""
	_attempt += 1
	_close_view()

func _finish_error(reason: String) -> void:
	_close_view()
	failed.emit(reason)

func login(client_id: String, origin := "https://indieplayerone.com", stats := false, anonymous_id := "", social := false) -> void:
	cancel()
	username = ""
	display_name = ""
	var attempt := _attempt
	if not anonymous_id.is_empty() and (not stats or anonymous_id.length() != 64 or not anonymous_id.is_valid_hex_number(false) or anonymous_id != anonymous_id.to_lower()):
		_finish_error("invalid_configuration")
		return
	if client_id.is_empty() or not (origin.begins_with("https://") or origin.begins_with("http://localhost:") or origin.begins_with("http://127.0.0.1:")):
		_finish_error("invalid_configuration")
		return
	var base := origin + "/oidc/"
	var scope := "openid stats:write offline_access" if stats else "openid"
	if social:
		scope += " friends:manage"
	var device := await _request(base + "device/auth", {"client_id": client_id, "scope": scope})
	if attempt != _attempt:
		return
	var url := str(device.get("verification_uri_complete", ""))
	if not url.begins_with(base) or not device.has("user_code") or not device.has("device_code"):
		_finish_error(device.get("error", "invalid_response"))
		return
	var deadline := Time.get_ticks_msec() + int(device.get("expires_in", 0)) * 1000
	var interval := maxi(1, int(device.get("interval", 5)))
	if origin == "https://indieplayerone.com" and url == base + "device?user_code=" + str(device.user_code):
		_code = str(device.user_code)
		_hosted_forms = device.get("ipo_player_forms", false) == true
	challenge.emit(url, device.user_code)
	while attempt == _attempt:
		await get_tree().create_timer(interval, true, false, true).timeout
		if attempt != _attempt:
			return
		if Time.get_ticks_msec() >= deadline:
			_finish_error("expired_token")
			return
		var token := await _request(base + "token", {
			"client_id": client_id, "device_code": device.device_code,
			"grant_type": "urn:ietf:params:oauth:grant-type:device_code"
		})
		if attempt != _attempt:
			return
		match token.get("error", ""):
			"authorization_pending":
				continue
			"slow_down":
				interval += 5
				continue
		if not token.has("access_token"):
			_finish_error(token.get("error", "invalid_response"))
			return
		var me := await _request(base + "me", {}, token.access_token)
		if attempt != _attempt:
			return
		if not me.has("sub"):
			_finish_error(me.get("error", "invalid_response"))
			return
		if _view_dismissed():
			cancel()
			dismissed.emit()
			return
		_close_view()
		if not anonymous_id.is_empty():
			var merged := await merge_guest(anonymous_id, token.access_token, origin)
			if attempt != _attempt:
				return
			if merged.get("ok", false) != true:
				_finish_error("guest_merge_failed")
				return
		username = me.get("username", "")
		display_name = me.get("displayName", "")
		refresh_token = str(token.get("refresh_token", ""))
		authenticated.emit(me.sub, token.access_token, int(token.get("expires_in", 0)))
		refresh_token = ""
		return

## For games that must verify a local profile binding after authentication.
func merge_guest(anonymous_id: String, access_token: String, origin := "https://indieplayerone.com") -> Dictionary:
	if anonymous_id.is_empty() or access_token.is_empty() or not (origin.begins_with("https://") or origin.begins_with("http://localhost:") or origin.begins_with("http://127.0.0.1:")):
		return {"error": "invalid_configuration"}
	return await _request(origin + "/api/v1/stats/merge", {"anonymousId": anonymous_id}, access_token)

## Consume a rotating credential only at the original trusted issuer.
func refresh(client_id: String, credential: String, origin := "https://indieplayerone.com") -> Dictionary:
	if credential.is_empty() or client_id.is_empty() or not (origin.begins_with("https://") or origin.begins_with("http://localhost:") or origin.begins_with("http://127.0.0.1:")):
		return {"error": "invalid_configuration"}
	var result := await _request(origin + "/oidc/token", {
		"client_id": client_id, "grant_type": "refresh_token", "refresh_token": credential
	})
	if result.has("error"):
		return {"error": result.error}
	if not result.get("access_token") is String or not result.get("refresh_token") is String or int(result.get("expires_in", 0)) <= 0:
		return {"error": "invalid_response"}
	return result

## Tournament only. Requires the bound player’s IPO access token.
func trophy_board(client_id: String, access_token: String, origin := "https://indieplayerone.com", include_guests := false) -> Dictionary:
	if client_id.length() != 8 or not client_id.is_valid_hex_number(false) or not (origin.begins_with("https://") or origin.begins_with("http://localhost:") or origin.begins_with("http://127.0.0.1:")):
		return {"error": "invalid_configuration"}
	if access_token.strip_edges().is_empty():
		return {"error": "login_required"}
	var url := origin + "/api/v1/player/" + client_id + "/leaderboards/trophies"
	if include_guests:
		url += "?includeGuests=true"
	var board := await _http_request(url, {}, access_token, true)
	if board.has("error"):
		return board
	if not board.get("rows") is Array or board.rows.size() > 100 or not board.has("own"):
		return {"error": "invalid_response"}
	for row in board.rows:
		if not _valid_entry(row) or row.rank > 100:
			return {"error": "invalid_response"}
	if board.own != null and not _valid_entry(board.own):
		return {"error": "invalid_response"}
	return board

static func _valid_entry(row: Variant) -> bool:
	if not row is Dictionary or not row.get("name") is String or row.name.length() > 32:
		return false
	for key in ["rank", "score"]:
		if typeof(row.get(key)) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(row[key]) or row[key] < 0 or row[key] > 9007199254740991 or row[key] != floor(row[key]):
			return false
	return row.rank >= 1

func _request(url: String, fields: Dictionary, bearer := "") -> Dictionary:
	return await _http_request(url, fields, bearer, false)

func _http_request(url: String, fields: Dictionary, bearer: String, board: bool) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 15
	if board:
		http.body_size_limit = 32768
	http.max_redirects = 0
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(http)
	var headers := PackedStringArray()
	var method := HTTPClient.METHOD_GET
	if bearer.is_empty() and not board:
		method = HTTPClient.METHOD_POST
		headers.append("Content-Type: application/x-www-form-urlencoded")
	elif not bearer.is_empty():
		headers.append("Authorization: Bearer " + bearer)
	var body := HTTPClient.new().query_string_from_dict(fields)
	if not bearer.is_empty() and not fields.is_empty():
		method = HTTPClient.METHOD_POST
		headers.append("Content-Type: application/json")
		body = JSON.stringify(fields)
	var status := http.request(url, headers, method, body)
	if status != OK:
		http.queue_free()
		return {"error": "network_error"}
	var response: Array = await http.request_completed
	http.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		return {"error": "network_error"}
	var json := JSON.new()
	if json.parse(response[3].get_string_from_utf8()) != OK:
		return {"error": "invalid_response"}
	if not json.data is Dictionary:
		return {"error": "invalid_response"}
	if response[1] != 200 and not json.data.has("error"):
		return {"error": "http_error"}
	return json.data

## Stamp a new stats snapshot once, before comparing or queuing it.
static func with_game_version(snapshot: Dictionary, game_version: String = ProjectSettings.get_setting("application/config/version", "")) -> Dictionary:
	var result := snapshot.duplicate()
	result["sdk_version"] = SDK_VERSION
	var pattern := RegEx.create_from_string("^[A-Za-z0-9][A-Za-z0-9_.:+-]{0,63}\\z")
	if pattern.search(game_version) != null:
		result["game_version"] = game_version
	else:
		result.erase("game_version")
	return result

## Generate once per consenting guest installation and client ID.
static func create_anonymous_id() -> String:
	return Crypto.new().generate_random_bytes(32).hex_encode()

## Requires friends:manage. Send only actions explicitly chosen by the player.
func social_action(access_token: String, fields: Dictionary, origin := "https://indieplayerone.com") -> Dictionary:
	if access_token.is_empty() or not fields.has("action") or not origin.begins_with("https://"):
		return {"error": "invalid_configuration"}
	return await _request(origin + "/api/v1/social", fields, access_token)
