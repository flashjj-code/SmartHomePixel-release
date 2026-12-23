extends SceneTree

# 旧结果丢弃、解析不卡界面、空地址不缓存、连接页可取消。无需电脑端。
const Sync = preload("res://ui/capture/capture_sync.gd")
const Flow = preload("res://ui/capture/capture_flow.gd")

class Bridge extends RefCounted:
	signal scan_stage_changed(room, code, walls, openings, closed)
	signal scan_interrupted(room, code)
	signal room_exported(room, json_path, mp4_path)
	func check_capability() -> Dictionary:
		return {"supported": true, "code": 0}

class Scanner extends RefCounted:
	func start_scan() -> int:
		return 0

class SlowClient extends Node:
	signal release
	var _token := PackedByteArray()
	var last_status := 0
	var last_error := ""
	func check_connection() -> bool:
		await release
		return false
	func start_pairing() -> bool:
		await release
		return true
	func reset_endpoints() -> void:
		pass

var errors := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, name: String) -> void:
	print(("PASS " if ok else "FAIL ") + name)
	if not ok:
		errors += 1

func shows(node: Node, text: String) -> bool:
	for child in node.find_children("*", "Label", true, false):
		if child.text == text:
			return true
	return false

func button(node: Node, text: String) -> Button:
	for child in node.find_children("*", "Button", true, false):
		if child.text == text:
			return child
	return null

func phone_with(client: SlowClient) -> Control:
	var phone: Control = Flow.new()
	root.add_child(phone)
	phone._scanner = Scanner.new()
	client._token.resize(32)
	phone.add_child(client)
	phone._client = client
	phone.enter({"home_id": "stale", "rooms": {"living": "客厅"}}, Bridge.new(), client)
	return phone

func run() -> void:
	# 1: 旧的后台检查不能换掉短码页 / 相机底下的页面
	for entry in ["_check_saved_connection", "_retry_saved_connection"]:
		for target in ["code", "scan_camera"]:
			var old := SlowClient.new()
			var phone := phone_with(old)
			phone.call(entry)
			phone._start_scan_flow(true)
			if target == "code":
				phone._show_code_verify("123456")
			old.release.emit()
			await process_frame
			check(phone._page == target, "%s keeps %s page (got %s)" % [entry, target, phone._page])
			check(phone.get("_pairing") != null and phone.get("_pairing") != old, "%s scan uses its own client (%s)" % [entry, target])
			phone.queue_free()
	# cancel: 连接页能取消，旧结果丢弃
	var current := SlowClient.new()
	var phone := phone_with(current)
	phone._start_scan_flow(true)
	var pairing := SlowClient.new()
	phone.add_child(pairing)
	if phone.get("_pairing") == null:
		phone._client = pairing
	else:
		phone.set("_pairing", pairing)
	phone._start_pairing_scan()
	var cancel := button(phone, "取消")
	check(cancel != null, "connecting page has cancel")
	if cancel != null:
		cancel.pressed.emit()
		pairing.release.emit()
		await process_frame
		check(phone._page == "room_list" and shows(phone, "房间清单"), "cancelled result discarded (got %s)" % phone._page)
	phone.queue_free()
	# 2: 解析失败的主机名不能卡住界面线程
	var client := Sync.new()
	root.add_child(client)
	var gap := {"last": Time.get_ticks_msec(), "max": 0}
	var tick := func():
		var now := Time.get_ticks_msec()
		gap.max = maxi(gap.max, now - gap.last)
		gap.last = now
	await process_frame
	gap.last = Time.get_ticks_msec()
	process_frame.connect(tick)
	await client._resolve_host_async("no-such-host-%d.local" % randi())
	await process_frame
	await process_frame
	process_frame.disconnect(tick)
	check(gap.max < 500, "resolve keeps frames moving (max gap %d ms)" % gap.max)
	# 3: 空地址列表不能一直沿用
	var crypto := Crypto.new()
	var certificate := crypto.generate_self_signed_certificate(crypto.generate_rsa(2048), "CN=localhost")
	var pem := certificate.save_to_string().replace("-----BEGIN CERTIFICATE-----", "").replace("-----END CERTIFICATE-----", "")
	var der := pem.replace("\n", "").replace("\r", "").strip_edges()
	check(client.configure_hosts(["no-such-host-%d.local" % randi()], {"port": 8443, "cert_der_b64": der}, "stale-phone"), "configure")
	await client._ensure_endpoints()
	check(client._endpoints.is_empty(), "offline resolve is empty")
	var back: Array[String] = ["127.0.0.1"]
	client._host_candidates = back
	await client._ensure_endpoints()
	check(client._endpoints.size() == 1, "next request resolves again")
	print("STALE_SESSION: " + ("PASS" if errors == 0 else "FAIL %d" % errors))
	quit(1 if errors else 0)
