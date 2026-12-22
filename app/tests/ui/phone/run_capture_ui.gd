extends SceneTree

class FixtureBridge extends RefCounted:
	signal scan_stage_changed(room, code, walls, openings, closed)
	signal scan_interrupted(room, code)
	signal room_exported(room, json_path, mp4_path)
	var supported := true
	func check_capability() -> Dictionary:
		return {"supported": supported, "code": 0 if supported else 1001}
	func start_room_scan(_home: String, id: String, _share: bool) -> int:
		scan_stage_changed.emit(id, 3, 4, 1, true)
		return 0
	func pause_and_abort_room() -> int:
		return 0
	func finish_room_scan() -> Dictionary:
		room_exported.emit("living", "user://ui-fixture.json", "user://ui-fixture.mp4")
		return {"code": 0}
	func build_merged_structure(_ids: Array) -> Dictionary:
		return {"code": 1004}

class FixtureSync extends Node:
	func upload(_home: String, _id: String, _package: Dictionary) -> Dictionary:
		return {"stored": true, "preview": {"walls": [[0, 0, 350, 0], [350, 0, 350, 200]]}}

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.size = Vector2i(390, 844)
	change_scene_to_file("res://main.tscn")
	await scene_changed
	await process_frame
	var capture := current_scene.get_node_or_null("Capture")
	if capture == null:
		fail("official launch did not attach Capture")
		return
	var config := {"home_id": "ui-" + Crypto.new().generate_random_bytes(8).hex_encode(), "rooms": {"living": "客厅"}}
	var json := FileAccess.open("user://ui-fixture.json", FileAccess.WRITE)
	json.store_string('{"unit":"cm","room_id":"living","walls":[{"a":[0,0],"b":[350,0]}]}')
	json.close()
	var media := FileAccess.open("user://ui-fixture.mp4", FileAccess.WRITE)
	media.store_buffer(PackedByteArray([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50]))
	media.close()
	var sync := FixtureSync.new()
	capture.add_child(sync)
	capture.enter(config, FixtureBridge.new(), sync)
	for button in capture.find_children("*", "Button", true, false):
		if "编辑" in button.text:
			fail("capture exposes an editor action")
			return
	if not await click(capture, "拍摄") or not await click(capture, "暂停") or not await click(capture, "继续采集"):
		fail("room list or interruption controls")
		return
	if not await click(capture, "完成") or not await click(capture, "补拍") or not await click(capture, "完成"):
		fail("single-room preview or retake")
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image.save_png(OS.get_cmdline_user_args()[1]) != OK:
		fail("preview screenshot")
		return
	if not await click(capture, "这个房间拍好了") or not has_label(capture, "全部拍好了，去电脑上核对"):
		fail("completion text")
		return
	var unsupported := FixtureBridge.new()
	unsupported.supported = false
	capture.enter(config, unsupported, sync)
	if not has_label(capture, "此设备没有激光雷达，无法拍摄房间。"):
		fail("unsupported capability message")
		return
	print("PASS: official entry, pause/restart, preview, retake, completion and unsupported capability on ",
		RenderingServer.get_current_rendering_driver_name())
	quit()

func click(parent: Node, caption: String) -> bool:
	for child in parent.find_children("*", "Button", true, false):
		if child.text == caption and not child.disabled and child.is_visible_in_tree():
			child.pressed.emit()
			await process_frame
			return true
	return false

func has_label(parent: Node, caption: String) -> bool:
	for child in parent.find_children("*", "Label", true, false):
		if child.text == caption and child.is_visible_in_tree():
			return true
	return false

func fail(reason: String) -> void:
	print("FAIL: " + reason)
	quit(1)
