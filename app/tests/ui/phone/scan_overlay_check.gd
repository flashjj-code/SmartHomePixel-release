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
			"instructions": 2, "walls": 3, "last_error": "无"}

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
	# 轮廓没闭合就确认的房间，电脑会要求补拍，手机必须还能再拍。
	phone.state.stage = phone.state.Stage.PREVIEW_CONFIRM
	phone._open_outline = true
	phone._confirm()
	phone._back_to_room_list()
	var again := button(phone, "补拍")
	check(again != null, "open room can be retaken")
	if again != null:
		again.pressed.emit()
		check(phone._page == "scanning", "retake of open room starts scanning")
	else:
		phone._start(id)
	bridge.overlay_action.emit("secondary")
	check(bridge.aborted >= 1 and phone._page == "room_list", "overlay pause returns to list")
	var diag := button(phone, "诊断")
	check(diag != null, "diagnostics entry on room list")
	if diag != null:
		diag.pressed.emit()
		var shown := text_of(phone)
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
