extends SceneTree
class Client extends "ipo_login.gd":
	var calls := []
	func _http_request(url: String, _fields: Dictionary, bearer: String, board: bool) -> Dictionary:
		assert(board and bearer == "test")
		calls.append(url)
		return {"rows":[{"rank":1, "name":"Player", "score":-0.5}], "own":null}

func _initialize() -> void:
	var sdk := Client.new()
	var invalid := await sdk.leaderboard("abcd1234", "../other", "test")
	assert(invalid.error == "invalid_configuration")
	var result := await sdk.leaderboard("abcd1234", "race.time", "test")
	assert(result.rows[0].score == -0.5)
	await sdk.trophy_board("abcd1234", "test")
	assert(sdk.calls.size() == 2 and sdk.calls[0].ends_with("/race.time") and sdk.calls[1].ends_with("/trophies"))
	sdk.free()
	print("Leaderboard SDK OK")
	quit()
