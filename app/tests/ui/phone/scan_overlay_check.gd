extends SceneTree

# 拍摄叠层、提示切换、未闭合确认、诊断页、上传途中清空地址表。无需电脑端。
const Sync = preload("res://ui/capture/capture_sync.gd")
const Flow = preload("res://ui/capture/capture_flow.gd")

class Bridge extends RefCounted:
	signal scan_stage_changed(room, code, walls, openings, closed)
	signal scan_interrupted(room, code)
	signal room_exported(room, json_path, mp4_path)
	signal scan_hint(room, hint)
	signal overlay_action(action)
	var overlay := {}
	var finished := 0
	var aborted := 0
	func check_capability() -> Dictionary:
		return {"supported": true, "code": 0}
	func start_room_scan(_home: String, id: String, _share: bool) -> int:
		scan_stage_changed.emit(id, 1, 0, 0, false)
		return 0
	func pause_and_abort_room() -> int:
		aborted += 1
		overlay = {}
		return 0
	func finish_room_scan() -> Dictionary:
		finished += 1
		return {"code": 0}
	func set_scan_overlay(title: String, message: String, primary: String, enabled: bool, secondary: String) -> void:
		overlay = {"title": title, "message": message, "primary": primary, "enabled": enabled, "secondary": secondary}
	func get_diagnostics() -> Dictionary:
		return {"ios": "18.1", "model": "iPhone15,2", "state": "scanning", "frames": 90, "updates": 7,
			"instructions": 2, "walls": 3, "interruptions": 1, "delegate": "X", "last_error": "无"}

var errors := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, name: String) -> void:
	print(("PASS " if ok else "FAIL ") + name)
	if not ok:
		errors += 1

func text_of(node: Node) -> String:
	var out := ""
	for child in node.find_children("*", "Label", true, false):
		out += child.text + "\n"
	return out

func button(node: Node, text: String) -> Button:
	for child in node.find_children("*", "Button", true, false):
		if child.text == text:
			return child
	return null

class Upload extends Node:
	var ok := true
	var calls := 0
	func upload(_home: String, _id: String, _package: Dictionary) -> Dictionary:
		calls += 1
		return {"stored": true, "preview": {"walls": [[0, 0, 350, 0]]}} if ok else {}

# 成品文件；gap 是最后一面墙缺的厘米数。
func export_room(bridge: Bridge, id: String, gap: int) -> void:
	var walls := [[0, 0, 350, 0], [350, 0, 350, 200], [350, 200, 0, 200], [0, 200, 0, gap]]
	var json := FileAccess.open("user://final.json", FileAccess.WRITE)
	json.store_string(JSON.stringify({"room_id": id, "unit": "cm",
		"walls": walls.map(func(w): return {"a": [w[0], w[1]], "b": [w[2], w[3]]})}))
	json.close()
	var media := FileAccess.open("user://final.mp4", FileAccess.WRITE)
	media.store_buffer(PackedByteArray([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50]))
	media.close()
	bridge.room_exported.emit(id, "user://final.json", "user://final.mp4")

func press(node: Node, caption: String) -> bool:
	var found := button(node, caption)
	if found != null:
		found.pressed.emit()
	return found != null

func scan_to_export(bridge: Bridge, id: String, live_closed: bool) -> void:
	bridge.scan_stage_changed.emit(id, 3 if live_closed else 2, 4, 1, live_closed)
	bridge.overlay_action.emit("primary")
	if not live_closed:
		bridge.overlay_action.emit("primary")

func retake_and_export() -> void:
	var phone: Control = Flow.new()
	root.add_child(phone)
	var bridge := Bridge.new()
	var sync := Upload.new()
	phone.add_child(sync)
	var id := "a" + str(randi())
	var home := "retake" + str(randi())
	phone.enter({"home_id": home, "rooms": {id: "客厅", "other": "书房"}}, bridge, sync)
	# 实时报闭合、成品缺 30 厘米
	phone._start(id)
	scan_to_export(bridge, id, true)
	export_room(bridge, id, 30)
	check(text_of(phone).contains("没有围成一圈"), "open final result is reported despite closed live outline")
	press(phone, "这个房间拍好了")
	check(text_of(phone).contains("轮廓未闭合"), "list matches the final result")
	# 实时没闭合、成品闭合
	check(press(phone, "补拍") and phone._page == "retake", "retake asks first")
	press(phone, "返回")
	check(phone._page == "room_list", "retake can be cancelled")
	press(phone, "补拍")
	press(phone, "确认补拍")
	check(phone._page == "scanning", "confirmed retake starts")
	scan_to_export(bridge, id, false)
	export_room(bridge, id, 0)
	check(phone._page == "preview" and not text_of(phone).contains("没有围成一圈"), "closed final result has no warning")
	press(phone, "这个房间拍好了")
	check(not text_of(phone).contains("轮廓未闭合") and button(phone, "补拍") != null, "good room can still be retaken")
	var archive := "user://capture_queue/%s/%s/room.json" % [home, id]
	var good := FileAccess.get_file_as_string(archive)
	# 补拍暂停、上传失败、新结果没闭合，都不丢上一次
	press(phone, "补拍")
	press(phone, "确认补拍")
	bridge.overlay_action.emit("secondary")
	check(phone.state.room_status(id) == "已拍好", "unfinished retake keeps old result")
	sync.ok = false
	press(phone, "补拍")
	press(phone, "确认补拍")
	scan_to_export(bridge, id, true)
	export_room(bridge, id, 5)
	check(phone.state.room_status(id) == "已拍好" and FileAccess.get_file_as_string(archive) == good, "failed upload keeps old result")
	sync.ok = true
	var calls := sync.calls
	press(phone, "补拍")
	press(phone, "确认补拍")
	scan_to_export(bridge, id, true)
	export_room(bridge, id, 30)
	check(press(phone, "保留原来的结果") and sync.calls == calls and FileAccess.get_file_as_string(archive) == good, "open retake does not silently replace a good result")
	# 保存中：有返回、有超时，迟到结果不串
	phone._start(id)
	scan_to_export(bridge, id, true)
	var aborted := bridge.aborted
	check(press(phone, "不等了，返回清单") and phone._page == "room_list" and bridge.aborted == aborted + 1, "exporting page can be left")
	phone._start(id)
	scan_to_export(bridge, id, true)
	phone.set("_export_wait", 999.0)
	await process_frame
	await process_frame
	check(phone._page == "room_list" and text_of(phone).contains("超时"), "saving times out")
	export_room(bridge, id, 0)
	check(phone._page == "room_list", "late result ignored on list")
	phone._start(id)
	export_room(bridge, id, 0)
	check(phone._page == "scanning", "late result ignored in next scan")
	# 确认框弹出后轮廓闭合
	bridge.scan_stage_changed.emit(id, 2, 3, 0, false)
	bridge.overlay_action.emit("primary")
	bridge.scan_stage_changed.emit(id, 3, 4, 1, true)
	check(bridge.overlay.get("primary") == "完成" and str(bridge.overlay.get("message")).contains("已闭合"), "confirm text follows a closed outline")
	phone.queue_free()

func run() -> void:
	var phone: Control = Flow.new()
	root.add_child(phone)
	var bridge := Bridge.new()
	var id := "r" + str(randi())
	phone.enter({"home_id": "overlay" + str(randi()), "rooms": {id: "卧室"}}, bridge, phone._client)
	phone._start(id)
	var o := bridge.overlay
	check(o.get("title") == "卧室" and o.get("primary") == "完成" and o.get("secondary") == "暂停", "overlay shown on start %s" % [o])
	check(o.get("enabled") == false, "finish disabled without walls")
	var seen := {}
	for hint in range(1, 8):
		bridge.scan_hint.emit(id, hint)
		seen[bridge.overlay.get("message", "")] = true
	check(seen.size() == 7, "seven distinct hints (got %d)" % seen.size())
	check(Flow.HINTS.size() == 8, "no hint depends on ARSession callbacks")
	bridge.scan_hint.emit(id, 7)
	var stalled := str(bridge.overlay.get("message"))
	check(stalled.contains("来电") and stalled.contains("恢复") and stalled.contains("暂停"), "stall hint covers interruptions (%s)" % stalled)
	bridge.scan_hint.emit(id, 0)
	var waiting: String = bridge.overlay.get("message", "")
	if phone.get("_scan_started_ms") != null:
		phone.set("_scan_started_ms", Time.get_ticks_msec() - 60000)
	await process_frame
	await process_frame
	var stuck: String = bridge.overlay.get("message", "")
	check(stuck != waiting and stuck.contains("暂停"), "long no-wall gives a way out (%s)" % stuck)
	bridge.scan_stage_changed.emit(id, 2, 3, 0, false)
	check(bridge.overlay.get("enabled") == true and str(bridge.overlay.get("message")).contains("3 面墙"), "walls grow and finish enabled")
	bridge.overlay_action.emit("primary")
	check(bridge.finished == 0 and bridge.overlay.get("primary") == "仍然完成" and bridge.overlay.get("secondary") == "继续扫", "open outline asks first")
	bridge.overlay_action.emit("secondary")
	check(bridge.overlay.get("primary") == "完成" and bridge.aborted == 0, "continue returns to scanning")
	bridge.overlay_action.emit("primary")
	bridge.overlay_action.emit("primary")
	check(bridge.finished == 1 and phone._page == "exporting", "confirmed open outline finishes")
	bridge.scan_interrupted.emit(id, 1101)
	check(phone._page == "room_list" and text_of(phone).contains("太热"), "session error shown in plain words")
	phone._start(id)
	await retake_and_export()
	phone._start(id)
	bridge.overlay_action.emit("secondary")
	check(bridge.aborted >= 1 and phone._page == "room_list", "overlay pause returns to list")
	var diag := button(phone, "诊断")
	check(diag != null, "diagnostics entry on room list")
	if diag != null:
		diag.pressed.emit()
		var shown := text_of(phone)
		check(not shown.contains("原会话代理") and shown.contains("相机中断次数"), "diagnostics drop the delegate line")
		check(shown.contains("iPhone15,2") and shown.contains("18.1") and shown.contains("90") and not shown.contains("overlay"), "diagnostics page")
	phone.queue_free()
	# 上传途中后台检查清空地址表，剩下的地址仍要试完。
	var client := Sync.new()
	root.add_child(client)
	var crypto := Crypto.new()
	var certificate := crypto.generate_self_signed_certificate(crypto.generate_rsa(2048), "CN=localhost")
	var pem := certificate.save_to_string().replace("-----BEGIN CERTIFICATE-----", "").replace("-----END CERTIFICATE-----", "")
	var der := pem.replace("\n", "").replace("\r", "").strip_edges()
	client.configure_addresses(["127.0.0.1", "127.0.0.2"], {"port": 1, "cert_der_b64": der}, "overlay-phone", "localhost")
	client.attempt.connect(func(_a, index, _t):
		if index == 1:
			client.reset_endpoints())
	await client._post("/pair/start", PackedByteArray(), 200, false)
	check(client.last_attempts == 2 and client.last_error == "unreachable", "reset during request keeps trying (attempts=%d err=%s)" % [client.last_attempts, client.last_error])
	print("SCAN_OVERLAY: " + ("PASS" if errors == 0 else "FAIL %d" % errors))
	quit(1 if errors else 0)
