extends SceneTree

class Overlay extends "ipo_feedback.gd":
	var flags := {}
	var requested := 0

	func _request(_payload := {}) -> Dictionary:
		requested += 1
		var response := flags
		await get_tree().process_frame
		return response

var token := ""
var player := "unflagged"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.size = Vector2i(1280, 720)
	var overlay := Overlay.new(func(): return token)
	overlay.player_id = func(): return player
	root.add_child(overlay)
	overlay.set_process(false)
	overlay._process(0)
	assert(not overlay._button.visible and overlay.requested == 0)
	token = "guest-without-flags"
	overlay._process(0)
	await process_frame
	assert(not overlay._button.visible and not overlay._fold.visible)
	assert(overlay.requested == 1)
	token = "renewed"
	overlay.flags = {"tags": ["beta"]}
	overlay._process(120)
	await process_frame
	assert(not overlay._fold.visible and overlay.requested == 1)
	for flags in [{"tags": ["beta"]}, {"feedback_enabled": true}, {"beta_access": true}]:
		player = str(flags.keys()[0])
		token = "access-" + player
		overlay.flags = flags
		var previous := overlay.requested
		overlay._process(0)
		await process_frame
		assert(overlay._button.visible and overlay._fold.visible)
		overlay._fold.pressed.emit()
		overlay.flags = {}
		token += "-renewed"
		overlay._process(120)
		await process_frame
		assert(overlay._fold.visible and not overlay._button.visible)
		overlay._fold.pressed.emit()
		assert(overlay._button.visible)
		token = ""
		overlay._process(0)
		assert(not overlay._button.visible and not overlay._fold.visible)
		token = "round-" + player
		overlay._process(0)
		assert(overlay._button.visible and overlay.requested == previous + 1)
	assert(overlay.requested == 4)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = overlay._button.get_global_rect().get_center()
	mouse.pressed = true
	overlay._input(mouse)
	overlay._held_since -= 500
	mouse.position = Vector2(-500, -500)
	mouse.pressed = false
	overlay._input(mouse)
	assert(overlay._button.position.x >= 0 and overlay._button.position.y >= 0)
	assert(overlay._button.visible and not overlay._form)
	overlay.collapsed = true
	var touch := InputEventScreenTouch.new()
	touch.position = overlay._fold.get_global_rect().get_center()
	touch.pressed = true
	overlay._input(touch)
	overlay._held_since -= 500
	touch.position = Vector2(5000, 5000)
	touch.pressed = false
	overlay._input(touch)
	assert(overlay.collapsed and root.get_visible_rect().encloses(overlay._fold.get_global_rect()))
	var placed := overlay._fold.position
	overlay.bottom_margin = 200
	assert(overlay._fold.position.is_equal_approx(placed))
	player = "pending"
	overlay.flags = {"tags": ["beta"]}
	token = "first-account"
	overlay._process(0)
	token = ""
	overlay._process(0)
	await process_frame
	assert(not overlay._button.visible and not overlay._fold.visible)
	print("Feedback access and sign-out checks passed")
	quit()
