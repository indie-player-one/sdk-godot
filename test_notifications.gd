extends SceneTree
const SDK := preload("ipo_login.gd")
var calls: Array = []
var emitted: Array = []
var item := {"id":"a", "kind":"invite", "nickname":"A", "name":"B", "unread":true, "target":false}

func _initialize() -> void:
	run.call_deferred()

func transport(fields: Dictionary) -> Dictionary:
	calls.append(fields)
	if fields.action == "read": item.unread = false
	return {"notifications":[item.duplicate()]}

func run() -> void:
	var sdk := SDK.new()
	root.add_child(sdk)
	var manual := sdk.notifications(transport, SDK.MANUAL)
	manual.received.connect(emitted.append)
	await process_frame
	await process_frame
	assert(calls.is_empty())
	assert((await manual.fetch()).size() == 1 and emitted.is_empty())
	manual.stop()
	var events := sdk.notifications(transport, SDK.EVENTS_ONLY)
	events.received.connect(emitted.append)
	await process_frame
	await events.fetch()
	assert(emitted.size() == 1 and not is_instance_valid(events._popup))
	assert(await events.mark_read(["a"]))
	assert(not item.unread)
	events.stop()
	item.unread = true
	var automatic := sdk.notifications(transport)
	await automatic.fetch()
	assert(automatic._popup.visible)
	automatic._popup.confirmed.emit()
	assert(not item.unread)
	automatic.stop()
	await process_frame
	print("PASS automatic, events only, manual")
	quit()
