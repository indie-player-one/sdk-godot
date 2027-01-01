extends Node
## Indie Player One • Godot 4. One interactive device login at a time.
signal challenge(url: String, code: String)
signal authenticated(player_id: String, access_token: String, expires_in: int)
signal failed(reason: String)

signal dismissed

const SDK_VERSION := "0.9.0"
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

func trophy_board(client_id: String, access_token: String, origin := "https://indieplayerone.com", include_guests := false) -> Dictionary:
	return await leaderboard(client_id, "trophies", access_token, origin, include_guests)

## Requires the current player’s IPO access token for this client.
func leaderboard(client_id: String, metric: String, access_token: String, origin := "https://indieplayerone.com", include_guests := false) -> Dictionary:
	if metric.length() > 100 or RegEx.create_from_string("^[A-Za-z0-9_-]+([.][A-Za-z0-9_-]+)*\\z").search(metric) == null:
		return {"error": "invalid_configuration"}
	if client_id.length() != 8 or not client_id.is_valid_hex_number(false) or not (origin.begins_with("https://") or origin.begins_with("http://localhost:") or origin.begins_with("http://127.0.0.1:")):
		return {"error": "invalid_configuration"}
	if access_token.strip_edges().is_empty():
		return {"error": "login_required"}
	var url := origin + "/api/v1/player/" + client_id + "/leaderboards/" + metric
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
	if typeof(row.get("score")) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(row.score):
		return false
	return typeof(row.get("rank")) in [TYPE_INT, TYPE_FLOAT] and is_finite(row.rank) and row.rank >= 1 and row.rank <= 9007199254740991 and row.rank == floor(row.rank)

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

# Snippet IDs are stable across languages and releases.
const CHAT_SNIPPETS := {
	"en": ["Ready!", "Later", "Let’s go!", "Want to play co-op?", "In 5 minutes!", "Well played!"],
	"de": ["Bin bereit!", "Später", "Los geht’s!", "Lust auf Koop?", "In 5 Minuten!", "Gut gespielt!"],
	"es": ["¡Listo!", "Más tarde", "¡Vamos!", "¿Jugamos en equipo?", "¡En 5 minutos!", "¡Bien jugado!"],
}

static func chat_snippets(locale := TranslationServer.get_locale()) -> Array:
	return CHAT_SNIPPETS.get(locale.left(2).to_lower(), CHAT_SNIPPETS.en)

## Email requests may send an invitation. Call only on explicit submission.
func request_friend(access_token: String, contact: String, origin := "https://indieplayerone.com") -> Dictionary:
	return await social_action(access_token, {"action": "request", "username": contact.strip_edges()}, origin)

func friend_messages(access_token: String, id: String, origin := "https://indieplayerone.com") -> Dictionary:
	return await social_action(access_token, {"action": "messages", "id": id}, origin)

func send_snippet(access_token: String, id: String, text: int, origin := "https://indieplayerone.com") -> Dictionary:
	if text < 0 or text >= CHAT_SNIPPETS.en.size():
		return {"error": "invalid_snippet"}
	return await social_action(access_token, {"action": "send", "id": id, "text": text}, origin)

enum { AUTOMATIC, EVENTS_ONLY, MANUAL }

## Create one child per account. The transport must use the current access token.
func notifications(action: Callable, mode := AUTOMATIC, interval := 300.0) -> Notifications:
	var feed := Notifications.new()
	feed.action = action
	feed.mode = mode
	feed.interval = interval
	add_child(feed)
	return feed

class Notifications extends Node:
	signal received(item: Dictionary)
	signal failed(reason: String)
	signal updated(items: Array)
	signal _finished(items: Array)
	var action: Callable
	var mode: int
	var interval: float
	var available := Callable()
	var _seen := {}
	var _busy := false
	var _stopped := false
	var _due := 0
	var _active := true
	var _popup: AcceptDialog
	var _queue: Array = []

	func _ready() -> void:
		set_process(mode != MANUAL)

	func _notification(what: int) -> void:
		if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT]:
			_active = false
		elif what in [NOTIFICATION_APPLICATION_RESUMED, NOTIFICATION_APPLICATION_FOCUS_IN]:
			_active = true
			_due = 0

	func _process(_delta: float) -> void:
		if _active and not _busy and _due >= 0 and Time.get_ticks_msec() >= _due and _allowed():
			fetch()

	func _allowed() -> bool:
		return not _stopped and action.is_valid() and (not available.is_valid() or available.call())

	func fetch() -> Array:
		if not _allowed(): return []
		if _busy: return await _finished
		_busy = true
		var result: Dictionary = await action.call({"action":"list"})
		_due = Time.get_ticks_msec() + int(interval * 1000) if interval > 0 else -1
		var items: Array = []
		if _allowed():
			if result.get("notifications") is Array:
				items = result.notifications
				if mode != MANUAL:
					_present(items)
			else:
				failed.emit(str(result.get("error", "invalid_response")))
		_busy = false
		_finished.emit(items)
		return items

	func _present(items: Array) -> void:
		var unread := {}
		for item in items:
			if item.unread: unread[item.id] = item
		for id in _seen.keys():
			if not unread.has(id): _seen.erase(id)
		for item in unread.values():
			if _stopped or _seen.has(item.id): continue
			_seen[item.id] = true
			received.emit(item)
		if _stopped: return
		updated.emit(items)
		if mode == AUTOMATIC:
			_queue = unread.values()
			_show_next()

	func _show_next() -> void:
		if is_instance_valid(_popup):
			_popup.hide()
			_popup.queue_free()
		if _queue.is_empty() or _stopped: return
		var item: Dictionary = _queue[0]
		_popup = AcceptDialog.new()
		_popup.title = "Indie Player One"
		_popup.dialog_text = ("%s invited you to %s" % [item.nickname,item.name]
			if item.kind == "invite" else "Friend request from %s" % item.nickname)
		_popup.ok_button_text = "Mark as read"
		_popup.confirmed.connect(mark_read.bind([item.id]))
		_popup.canceled.connect(func():
			_queue.pop_front()
			_show_next())
		add_child(_popup)
		_popup.popup_centered()

	func mark_read(ids: Array) -> bool:
		if not _allowed() or ids.is_empty(): return false
		var result: Dictionary = await action.call({"action":"read","ids":ids})
		if _stopped: return false
		if not result.get("notifications") is Array:
			failed.emit(str(result.get("error", "invalid_response")))
			return false
		if mode != MANUAL: _present(result.notifications)
		return true

	func stop() -> void:
		_stopped = true
		set_process(false)
		queue_free()
