extends CanvasLayer
## Optional IPO feedback overlay. The callback returns the current player's access token or "".

var bottom_margin := 24:
	set(value):
		if bottom_margin == value: return
		bottom_margin = value
		if is_node_ready(): _position_buttons()
var collapsed := false:
	set(value):
		collapsed = value
		if is_node_ready(): _update_fold()
const HOLD_MS := 420
const DRAG_DISTANCE := 8.0
var _held: Button
var _pointer := -1
var _held_since := 0
var _press_position := Vector2.ZERO
var _grab_offset := Vector2.ZERO
var _placement := Vector2(-1, -1)
var _dragging := false
var _fold := Button.new()
var game_version := ""
var _session: Callable
var _url: String
var _access := ""
var _generation := 0
## Stable game-scoped IPO player ID, even when the access token rotates.
var player_id: Callable
var _player := ""
var _permissions := {}
var _button := Button.new()
var _form: ColorRect
var _photo: TextureRect
var _resolution: Vector2i
var _original: Image
var _marked: Image
var _last := Vector2(-1, -1)
var _description: TextEdit
var _reply_hint: Label
var _status: Label
var _reset: Button
var _send: Button
var _attach: CheckBox
var _sending := false
var _panel: VBoxContainer
var _preview: VBoxContainer
var _done: Button
var _typing := false
var _keyboard := 0

func _init(session: Callable, origin := "https://indieplayerone.com") -> void:
	_session = session
	_url = origin.trim_suffix("/") + "/api/v1/feedback"

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(DisplayServer.get_name() != "headless")
	layer = 120
	_button.text = tr("Feedback")
	_button.hide()
	_style_button()
	add_child(_button)
	_fold.hide()
	_fold.custom_minimum_size = Vector2(62, 62)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		var style := _button.get_theme_stylebox(state).duplicate() as StyleBoxFlat
		style.content_margin_left = 0
		style.content_margin_right = 0
		_fold.add_theme_stylebox_override(state, style)
	add_child(_fold)
	_fold.draw.connect(_draw_fold)
	_fold.pressed.connect(func(): collapsed = not collapsed)
	get_viewport().size_changed.connect(_position_buttons)
	_update_fold()
	_button.pressed.connect(_open)

func _position_buttons() -> void:
	var viewport := get_viewport().get_visible_rect().size
	_button.reset_size()
	_fold.reset_size()
	var corner := viewport - Vector2(24, bottom_margin)
	if _placement.x >= 0:
		corner = _placement * viewport
	_place(corner)

func _place(corner: Vector2) -> void:
	var viewport := get_viewport().get_visible_rect().size
	var padding := Vector2(8, 8)
	var width := _button.size.x + 6
	var extent := _fold.size + Vector2(0 if collapsed else width, 0)
	corner = corner.clamp(extent + padding, (viewport - padding).max(extent + padding))
	_fold.position = (corner - _fold.size).round()
	_button.position = _fold.position - Vector2(width, 0)

func _cancel_hold() -> void:
	if _held:
		_held.modulate = Color.WHITE
	_held = null
	_dragging = false

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_cancel_hold()

func _input(event: InputEvent) -> void:
	if is_instance_valid(_form):
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			if _typing or _description.has_focus():
				_finish_typing()
			else:
				_close()
		return
	if not _fold.visible: return
	var pointer := -1
	var point: Vector2
	var down := false
	var up := false
	var canceled := false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		point = event.position
		down = event.pressed
		up = not down
		canceled = event.canceled
	elif event is InputEventMouseMotion:
		point = event.position
	elif event is InputEventScreenTouch:
		pointer = event.index
		point = event.position
		down = event.pressed
		up = not down
		canceled = event.canceled
	elif event is InputEventScreenDrag:
		pointer = event.index
		point = event.position
	else:
		return
	if down and not _held:
		for target: Button in [_fold, _button]:
			if target.visible and target.get_global_rect().has_point(point):
				_held = target
				_held_since = Time.get_ticks_msec()
				_pointer = pointer
				_press_position = point
				_grab_offset = _fold.position + _fold.size - point
				break
	if not _held: return
	if pointer != _pointer:
		# Godot can emulate a mouse event from the same touch, or vice versa.
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			get_viewport().set_input_as_handled()
		return
	get_viewport().set_input_as_handled()
	if canceled:
		_cancel_hold()
		return
	if not _dragging and Time.get_ticks_msec() - _held_since >= HOLD_MS:
		_dragging = point.distance_to(_press_position) >= DRAG_DISTANCE
	if _dragging:
		_place(point + _grab_offset)
		_placement = (_fold.position + _fold.size) / get_viewport().get_visible_rect().size
	if up:
		var target := _held
		var tap := not _dragging and target.get_global_rect().has_point(point)
		_cancel_hold()
		if tap: target.pressed.emit()

func _update_fold() -> void:
	_fold.tooltip_text = tr("Feedback ausklappen") if collapsed else tr("Feedback einklappen")
	_fold.accessibility_name = _fold.tooltip_text
	_button.visible = _fold.visible and not collapsed
	_fold.queue_redraw()
	_position_buttons()

func _show_launcher(enabled: bool) -> void:
	if not enabled: _cancel_hold()
	_fold.visible = enabled
	_button.visible = enabled and not collapsed

func _draw_fold() -> void:
	if collapsed:
		_draw_message_icon(_fold)
	else:
		var center := _fold.size / 2
		_fold.draw_polyline(PackedVector2Array([center + Vector2(-5, -11), center + Vector2(6, 0), center + Vector2(-5, 11)]), INK, 4, true)

const INK := Color("1b1024")

func _style_button() -> void:
	_button.custom_minimum_size = Vector2(0, 62)
	_button.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var bold := FontVariation.new()
	bold.base_font = ThemeDB.fallback_font
	bold.variation_embolden = 0.65
	_button.add_theme_font_override("font", bold)
	_button.add_theme_font_size_override("font_size", 24)
	for state in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		_button.add_theme_color_override(state, INK)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("ffe600")
	normal.set_corner_radius_all(15)
	normal.content_margin_left = 58
	normal.content_margin_right = 23
	normal.shadow_color = Color("100e19aa")
	normal.shadow_offset = Vector2(0, 4)
	normal.shadow_size = 3
	_button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color("fff272")
	_button.add_theme_stylebox_override("hover", hover)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color("f5cb00")
	pressed.shadow_offset = Vector2.ZERO
	_button.add_theme_stylebox_override("pressed", pressed)
	_button.add_theme_stylebox_override("hover_pressed", pressed)
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.set_expand_margin_all(5)
	focus.set_corner_radius_all(19)
	focus.set_border_width_all(4)
	focus.border_color = Color("bf9fff")
	_button.add_theme_stylebox_override("focus", focus)
	_button.draw.connect(_draw_message_icon.bind(_button))

func _draw_message_icon(control: Button) -> void:
	var center := Vector2(31, control.size.y / 2)
	control.draw_set_transform(center)
	var bubble := PackedVector2Array([
		Vector2(-10, -11), Vector2(10, -11), Vector2(13, -8), Vector2(13, 6),
		Vector2(10, 9), Vector2(-4, 9), Vector2(-11, 15), Vector2(-11, 9),
		Vector2(-13, 6), Vector2(-13, -8), Vector2(-10, -11)
	])
	control.draw_polyline(bubble, INK, 3, true)
	for x in [-6, 0, 6]:
		control.draw_circle(Vector2(x, -1), 1.8, INK, true, -1, true)

func _process(_delta: float) -> void:
	if _typing and is_instance_valid(_form):
		var height := maxi(0, DisplayServer.virtual_keyboard_get_height())
		if height != _keyboard:
			_keyboard = height
			_layout_form()
	if _held and Time.get_ticks_msec() - _held_since >= HOLD_MS:
		_held.modulate = Color("dfc8ff")
	_sync_session()

func _sync_session() -> void:
	var token: String = _session.call()
	if token == _access: return
	_access = token
	var player := ""
	if not token.is_empty():
		player = player_id.call() if player_id.is_valid() else token
	if player == _player: return
	_generation += 1
	_player = player
	_close()
	_show_launcher(false)
	# Legacy token-only integrations must not retain old tokens or share access.
	if not player_id.is_valid(): _permissions.clear()
	if player.is_empty(): return
	if _permissions.has(player):
		_show_launcher(_permissions[player])
		return
	_permissions[player] = false
	_check_access(player)

func _check_access(player: String) -> void:
	var profile := await _request()
	var enabled: bool = profile.get("feedback_enabled") == true
	if not _permissions.has(player): return
	_permissions[player] = enabled
	_sync_session()
	if player == _player:
		_show_launcher(enabled and not is_instance_valid(_form))

func _request(payload := {}) -> Dictionary:
	var http := HTTPRequest.new()
	http.timeout = 20
	http.max_redirects = 0
	http.body_size_limit = 16384
	add_child(http)
	var headers := PackedStringArray(["Authorization: Bearer " + _access, "Content-Type: application/json"])
	var method := HTTPClient.METHOD_GET if payload.is_empty() else HTTPClient.METHOD_POST
	var result := {}
	if http.request(_url, headers, method, "" if payload.is_empty() else JSON.stringify(payload)) == OK:
		var response: Array = await http.request_completed
		if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] in [200, 201]:
			var parsed: Variant = JSON.parse_string(response[3].get_string_from_utf8())
			if parsed is Dictionary: result = parsed
	http.queue_free()
	return result

func _close() -> void:
	if is_instance_valid(_form):
		_finish_typing()
		_form.hide()
		_form.queue_free()
		_form = null
	_original = null
	_marked = null
	_sending = false
	_show_launcher(true)

func _action(parent: Control, title: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.custom_minimum_size = Vector2(114, 52)
	button.focus_mode = Control.FOCUS_NONE if OS.has_feature("mobile") else Control.FOCUS_ALL
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("443759") if state in ["hover", "pressed"] else Color("30283f")
		style.set_corner_radius_all(10)
		style.content_margin_left = 14
		style.content_margin_right = 14
		button.add_theme_stylebox_override(state, style)
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _layout_form() -> void:
	if not is_instance_valid(_form): return
	var area := Rect2(Vector2.ZERO, _form.size)
	var pixels := Vector2(DisplayServer.window_get_size())
	if pixels.x <= 0 or pixels.y <= 0 or area.size.y <= 0: return
	if OS.has_feature("mobile"):
		var safe := Rect2(DisplayServer.get_display_safe_area())
		if safe.has_area():
			var ratio := area.size / pixels
			area = area.intersection(Rect2(safe.position * ratio, safe.size * ratio))
	var design_height := 460.0 if OS.has_feature("mobile") else 680.0
	var factor := minf(area.size.y / design_height, area.size.x / 680.0)
	if factor <= 0: return
	if _typing:
		# Reserve space immediately, even before iOS reports its keyboard height.
		var top := _form.size.y * (1.0 - _keyboard / pixels.y) if _keyboard > 0 else _form.size.y * 0.41
		area.size.y = clampf(top - area.position.y, 136.0 * factor, area.size.y)
	_panel.scale = Vector2.ONE * factor
	_panel.position = area.position + Vector2(12, 8) * factor
	_panel.size = (area.size / factor - Vector2(24, 16)).floor()

func _begin_typing() -> void:
	if _sending or _typing: return
	if not OS.has_feature("mobile") and not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD): return
	_set_typing(true)

func _set_typing(active: bool) -> void:
	_typing = active
	_keyboard = 0
	_done.visible = active
	_preview.visible = not active
	_status.visible = not active
	_reply_hint.visible = not active
	_send.visible = not active
	_layout_form()
	_layout_form.call_deferred()

func _finish_typing() -> void:
	if _description.has_focus(): _description.release_focus()
	if _typing or DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_hide()
	_set_typing(false)

func _open() -> void:
	_show_launcher(false)
	var generation := _generation
	await RenderingServer.frame_post_draw
	_sync_session()
	if generation != _generation: return
	_original = get_viewport().get_texture().get_image()
	_resolution = get_viewport().get_window().size
	if _original and not _original.is_empty():
		_resolution = _original.get_size()
		var scale_factor := 1600.0 / maxi(_original.get_width(), _original.get_height())
		if scale_factor < 1:
			_original.resize(maxi(1, roundi(_original.get_width() * scale_factor)), maxi(1, roundi(_original.get_height() * scale_factor)))
	_typing = false
	_keyboard = 0
	_form = ColorRect.new()
	_form.color = Color("15111f")
	var theme := Theme.new()
	theme.default_font_size = 19
	_form.theme = theme
	add_child(_form)
	_form.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel = VBoxContainer.new()
	_panel.add_theme_constant_override("separation", 10)
	_form.add_child(_panel)
	_form.resized.connect(_layout_form)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	_panel.add_child(header)
	var title := Label.new()
	title.text = tr("Feedback")
	title.add_theme_font_size_override("font_size", 25)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_action(header, tr("Schließen"), _close)
	_done = _action(header, tr("Fertig"), _finish_typing)
	_done.hide()
	_send = _action(header, tr("Senden"), _submit)
	for button in [_done, _send]:
		for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
			var style := _button.get_theme_stylebox(state).duplicate() as StyleBoxFlat
			style.content_margin_left = 16
			style.content_margin_right = 16
			button.add_theme_stylebox_override(state, style)
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			button.add_theme_color_override(state, INK)
	var layout := HBoxContainer.new()
	layout.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_theme_constant_override("separation", 16)
	_panel.add_child(layout)
	_preview = VBoxContainer.new()
	_preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.add_child(_preview)
	_photo = TextureRect.new()
	_photo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_photo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_photo.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_photo.mouse_filter = Control.MOUSE_FILTER_STOP
	_photo.gui_input.connect(_draw_input)
	_preview.add_child(_photo)
	var tools := HFlowContainer.new()
	tools.add_theme_constant_override("h_separation", 12)
	_preview.add_child(tools)
	_attach = CheckBox.new()
	_attach.text = tr("Screenshot mitsenden")
	_attach.button_pressed = _original != null and not _original.is_empty()
	_attach.disabled = not _attach.button_pressed
	_attach.custom_minimum_size.y = 52
	var toggle_bg := StyleBoxFlat.new()
	toggle_bg.bg_color = Color("30283f")
	toggle_bg.set_corner_radius_all(10)
	toggle_bg.content_margin_left = 10
	toggle_bg.content_margin_right = 10
	_attach.add_theme_constant_override("h_separation", 16)
	_attach.add_theme_stylebox_override("normal", toggle_bg)
	tools.add_child(_attach)
	_reset = _action(tools, tr("Markierungen löschen"), _reset_photo)
	_reset.disabled = _attach.disabled
	if _attach.button_pressed: _reset_photo()
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 0.8
	right.add_theme_constant_override("separation", 10)
	layout.add_child(right)
	_description = TextEdit.new()
	_description.placeholder_text = tr("Fehler oder Vorschlag beschreiben …")
	_description.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_description.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_description.focus_entered.connect(_begin_typing)
	_description.add_theme_font_size_override("font_size", 21)
	right.add_child(_description)
	_reply_hint = Label.new()
	_reply_hint.text = tr("Antworten findest du im IPO-Posteingang.")
	_reply_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reply_hint.add_theme_color_override("font_color", Color("d8c3ff"))
	right.add_child(_reply_hint)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.text = tr("Zeichne direkt im Bild. Mitgesendet werden Spielversion, System, Godot-Version und Auflösung.")
	_status.add_theme_font_size_override("font_size", 16)
	_status.add_theme_color_override("font_color", Color("c7bed7"))
	right.add_child(_status)
	_layout_form()
	_layout_form.call_deferred()

func _reset_photo() -> void:
	_marked = _original.duplicate()
	_photo.texture = ImageTexture.create_from_image(_marked)
	_last = Vector2(-1, -1)

func _draw_input(event: InputEvent) -> void:
	if not _marked or _sending: return
	var point: Vector2
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_last = Vector2(-1, -1)
		if not event.pressed: return
		point = event.position
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		point = event.position
	elif event is InputEventScreenTouch:
		_last = Vector2(-1, -1)
		if not event.pressed: return
		point = event.position
	elif event is InputEventScreenDrag:
		point = event.position
	else: return
	var size := Vector2(_marked.get_size())
	var factor := minf(_photo.size.x / size.x, _photo.size.y / size.y)
	point = (point - (_photo.size - size * factor) / 2) / factor
	if not Rect2(Vector2.ZERO, size).has_point(point):
		_last = Vector2(-1, -1)
		return
	if _last.x < 0: _last = point
	var steps := maxi(1, ceili(point.distance_to(_last)))
	for i in range(steps + 1):
		var pixel := Vector2i(_last.lerp(point, float(i) / steps))
		_marked.fill_rect(Rect2i(pixel - Vector2i(3,3), Vector2i(7,7)), Color("ff2452"))
	_last = point
	(_photo.texture as ImageTexture).update(_marked)
	_attach.button_pressed = true

func _submit() -> void:
	if _sending or _access != _session.call(): return
	var text := _description.text.strip_edges()
	if text.is_empty() or text.length() > 4000:
		_status.text = tr("Bitte 1 bis 4000 Zeichen eingeben.")
		return
	var version := game_version if game_version != "" else str(ProjectSettings.get_setting("application/config/version", ""))
	var payload := {"description": text, "notify": true,
		"technical": {"version": version if version != "" else "development", "os": OS.get_name(),
		"godot": Engine.get_version_info().string, "resolution": "%dx%d" % [_resolution.x, _resolution.y]}}
	if _attach.button_pressed:
		payload.screenshot = Marshalls.raw_to_base64(_marked.save_jpg_to_buffer(0.82))
	var form := _form
	_sending = true
	_send.disabled = true
	_description.editable = false
	_reset.disabled = true
	_attach.disabled = true
	_status.text = tr("Wird gesendet …")
	var result := await _request(payload)
	if not is_instance_valid(form) or form != _form: return
	if result.has("id"):
		_close()
	else:
		_sending = false
		_send.disabled = false
		_description.editable = true
		_attach.disabled = _marked == null
		_reset.disabled = _attach.disabled
		_status.text = tr("Senden fehlgeschlagen. Bitte erneut versuchen.")
