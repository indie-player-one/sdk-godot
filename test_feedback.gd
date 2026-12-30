extends SceneTree

class Overlay extends "ipo_feedback.gd":
	var flags := {}
	var requested := 0
	var submitted := {}
	var submit_result := {"id": "test"}

	func _request(_payload := {}) -> Dictionary:
		if not _payload.is_empty():
			submitted = _payload
			await get_tree().process_frame
			return submit_result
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
	overlay.flags = {"feedback_enabled": true}
	overlay._process(120)
	await process_frame
	assert(not overlay._fold.visible and overlay.requested == 1)
	for flags in [{"tags": ["beta"]}, {"beta_access": true}, {"feedback_enabled": true}]:
		player = str(flags.keys()[0])
		token = "access-" + player
		overlay.flags = flags
		var previous := overlay.requested
		overlay._process(0)
		await process_frame
		if not flags.get("feedback_enabled", false):
			assert(not overlay._button.visible and not overlay._fold.visible)
			continue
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
	var touch := InputEventScreenTouch.new()
	for event in [mouse, touch]:
		event.position = overlay._fold.get_global_rect().get_center()
		event.pressed = true
		root.push_input(event, true)
		overlay._held_since -= 500
		overlay._process(0)
		event.position += Vector2(2, 1)
		event.pressed = false
		root.push_input(event, true)
		assert(overlay.collapsed == (event == mouse))
		assert(overlay._fold.visible and overlay._button.visible != overlay.collapsed)
	mouse.position = overlay._button.get_global_rect().get_center()
	mouse.pressed = true
	overlay._input(mouse)
	overlay._held_since -= 500
	mouse.position = Vector2(-500, -500)
	mouse.pressed = false
	overlay._input(mouse)
	assert(overlay._button.position.x >= 0 and overlay._button.position.y >= 0)
	assert(overlay._button.visible and not overlay._form)
	mouse.position = overlay._fold.get_global_rect().get_center()
	mouse.pressed = true
	root.push_input(mouse, true)
	mouse.pressed = false
	root.push_input(mouse, true)
	assert(overlay.collapsed and not overlay._button.visible)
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
	if DisplayServer.get_name() != "headless":
		await overlay._open()
		overlay._description.text = "Draft"
		var screenshot := overlay._marked
		overlay._set_typing(true)
		overlay._keyboard = roundi(DisplayServer.window_get_size().y * 0.57)
		overlay._layout_form()
		for frame in 5: await process_frame
		var keyboard_top := root.get_visible_rect().size.y * 0.43
		assert(overlay._done.visible and not overlay._preview.visible)
		assert(overlay._description.get_global_rect().end.y <= keyboard_top + 1)
		overlay._done.pressed.emit()
		assert(not overlay._typing and overlay._preview.visible)
		assert(overlay._description.text == "Draft" and overlay._marked == screenshot)
		overlay._set_typing(true)
		overlay._done.get_parent().get_child(1).pressed.emit()
		assert(overlay._form == null and overlay._fold.visible)
		await overlay._open()
		assert(overlay._reply_hint is Label)
		overlay._description.text = "Test"
		overlay._attach.button_pressed = false
		await overlay._submit()
		assert(overlay.submitted.notify and not overlay.submitted.has("screenshot"))
		assert(overlay._form == null and overlay._fold.visible and not overlay._sending)
		await overlay._open()
		overlay._description.text = "Retry"
		overlay._marked.set_pixel(0, 0, Color.RED)
		overlay.submit_result = {}
		await overlay._submit()
		assert(overlay._form.visible and overlay._description.editable and not overlay._send.disabled)
		assert(overlay._description.text == "Retry" and overlay._marked.get_pixel(0, 0).r > 0.99)
		assert(overlay._attach.button_pressed and overlay.submitted.has("screenshot"))
		overlay.submit_result = {"id": "retry"}
		overlay._send.pressed.emit()
		assert(overlay._sending and overlay._form.visible)
		await process_frame
		await process_frame
		assert(overlay._form == null and overlay._fold.visible)
	player = "pending"
	overlay.flags = {"feedback_enabled": true}
	token = "first-account"
	overlay._process(0)
	token = ""
	overlay._process(0)
	await process_frame
	assert(not overlay._button.visible and not overlay._fold.visible)
	print("Feedback access and sign-out checks passed")
	quit()
