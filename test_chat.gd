extends SceneTree

class Client extends "ipo_login.gd":
	var calls := []

	func social_action(_token: String, fields: Dictionary, _origin := "https://indieplayerone.com") -> Dictionary:
		calls.append(fields)
		return {"messages": []}

func _initialize() -> void:
	var sdk := Client.new()
	assert(sdk.chat_snippets("de_DE")[3] == "Lust auf Koop?")
	assert(sdk.chat_snippets("es")[3] == "¿Jugamos en equipo?")
	assert(sdk.chat_snippets("fr")[3] == "Want to play co-op?")
	await sdk.friend_messages("token", "friend")
	await sdk.send_snippet("token", "friend", 0)
	for value in [-1, 6]:
		assert((await sdk.send_snippet("token", "friend", value)).error == "invalid_snippet")
	assert(sdk.calls == [{"action":"messages", "id":"friend"}, {"action":"send", "id":"friend", "text":0}])
	for contact in ["@Player", "player@example.test"]:
		await sdk.request_friend("token", " " + contact + " ")
		assert(sdk.calls.back() == {"action":"request", "username":contact})
	sdk.free()
	print("PASS friend chat")
	quit()
