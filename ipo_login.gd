extends Node
## Indie Player One • Godot 4. One interactive device login at a time.
signal challenge(url: String, code: String)
signal authenticated(player_id: String, access_token: String, expires_in: int)
signal failed(reason: String)

var _attempt := 0

func cancel() -> void:
	_attempt += 1

func login(client_id: String, origin := "https://indieplayerone.com") -> void:
	cancel()
	var attempt := _attempt
	if client_id.is_empty() or not (origin.begins_with("https://") or origin.begins_with("http://localhost:") or origin.begins_with("http://127.0.0.1:")):
		failed.emit("invalid_configuration")
		return
	var base := origin + "/oidc/"
	var device := await _request(base + "device/auth", {"client_id": client_id, "scope": "openid"})
	if attempt != _attempt:
		return
	var url := str(device.get("verification_uri_complete", ""))
	if not url.begins_with(base) or not device.has("user_code") or not device.has("device_code"):
		failed.emit(device.get("error", "invalid_response"))
		return
	var deadline := Time.get_ticks_msec() + int(device.get("expires_in", 0)) * 1000
	var interval := maxi(1, int(device.get("interval", 5)))
	challenge.emit(url, device.user_code)
	while attempt == _attempt:
		await get_tree().create_timer(interval, true, false, true).timeout
		if attempt != _attempt:
			return
		if Time.get_ticks_msec() >= deadline:
			failed.emit("expired_token")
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
			failed.emit(token.get("error", "invalid_response"))
			return
		var me := await _request(base + "me", {}, token.access_token)
		if attempt != _attempt:
			return
		if not me.has("sub"):
			failed.emit(me.get("error", "invalid_response"))
			return
		authenticated.emit(me.sub, token.access_token, int(token.get("expires_in", 0)))
		return

func _request(url: String, fields: Dictionary, bearer := "") -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 15
	http.max_redirects = 0
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(http)
	var headers := PackedStringArray()
	var method := HTTPClient.METHOD_GET
	if bearer.is_empty():
		method = HTTPClient.METHOD_POST
		headers.append("Content-Type: application/x-www-form-urlencoded")
	else:
		headers.append("Authorization: Bearer " + bearer)
	var status := http.request(url, headers, method, HTTPClient.new().query_string_from_dict(fields))
	if status != OK:
		http.queue_free()
		return {"error": "network_error"}
	var response: Array = await http.request_completed
	http.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		return {"error": "network_error"}
	var json := JSON.new()
	if json.parse(response[3].get_string_from_utf8()) != OK or not json.data is Dictionary:
		return {"error": "invalid_response"}
	if response[1] != 200 and not json.data.has("error"):
		return {"error": "http_error"}
	return json.data
