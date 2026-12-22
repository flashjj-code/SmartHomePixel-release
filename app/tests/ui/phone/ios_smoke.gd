extends Node

const Pair = preload("res://core/sync/lan_pairing.gd")
const OUT := "user://ui-smoke"
const FIX := "user://ui-fixture"

class FixtureBridge extends RefCounted:
	signal scan_stage_changed(room, code, walls, openings, closed)
	signal scan_interrupted(room, code)
	signal room_exported(room, json_path, mp4_path)
	signal capability_changed(code)
	func check_capability() -> Dictionary:
		return {"supported": true, "code": 0}
	func start_room_scan(_home: String, id: String, _share: bool) -> int:
		scan_stage_changed.emit(id, 3, 4, 1, true)
		return 0
	func pause_and_abort_room() -> int:
		return 0
	func finish_room_scan() -> Dictionary:
		return {"code": 0}
	func build_merged_structure(_ids: Array) -> Dictionary:
		return {"code": 1004}

class FixtureKeychain extends RefCounted:
	var data := {}
	func set_secret(_service: String, account: String, value: String) -> int:
		data[account] = value
		return 0
	func get_secret(_service: String, account: String) -> Dictionary:
		return {"ok": data.has(account), "value": str(data.get(account, "")), "err_code": 0 if data.has(account) else 2001}
	func delete_secret(_service: String, account: String) -> int:
		data.erase(account)
		return 0

var lines := PackedStringArray()
var errors: Array[String] = []
var capture: Control
var mode := "launch"
var _draw_seen := false
var _prefix := ""

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_prefix = OS.get_environment("SMARTHOME_UI_SMOKE_PREFIX")
	_run.call_deferred()

func _log(message: String) -> void:
	lines.append(message)
	print("[ui-smoke] " + message)

func _fail(message: String) -> void:
	errors.append(message)
	_log("ERROR: " + message)

func _frames(count := 2) -> void:
	for i in count:
		await get_tree().process_frame

func _wait_until(cond: Callable, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		if cond.call():
			await _frames(3)
			return true
	return false

func _run() -> void:
	await _frames(3)
	var main := get_parent()
	capture = main.get_node_or_null("Capture") if main != null else null
	mode = OS.get_environment("SMARTHOME_UI_SMOKE")
	if mode.is_empty() or mode == "1":
		mode = "walkthrough"
	var tag := OS.get_environment("SMARTHOME_UI_SMOKE_TAG")
	if tag.is_empty():
		tag = mode
	_log("mode=" + mode)
	_log("tag=" + tag)
	_log("prefix=" + _prefix)
	_log("os=" + OS.get_name() + " mobile=" + str(OS.has_feature("mobile")))
	_log("window=" + str(get_window().size) + " visible=" + str(get_viewport().get_visible_rect().size) + " content_scale=" + str(get_window().content_scale_size) + " scale_factor=" + str(get_window().content_scale_factor))
	_log("screen=" + str(DisplayServer.screen_get_size()) + " safe=" + str(DisplayServer.get_display_safe_area()))
	if capture == null:
		_fail("Capture node missing")
		finish()
		return
	_log("capture_bridge=" + str(capture._bridge != null) + " capture_keychain=" + str(capture._keychain != null) + " capture_scanner=" + str(capture._scanner != null))
	for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge", "QRScannerBridge"]:
		_log("singleton_" + id + "=" + str(Engine.has_singleton(id)))
	if OS.has_feature("mobile"):
		for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge", "QRScannerBridge"]:
			if not Engine.has_singleton(id):
				_fail("native singleton missing: " + id)
		if capture._bridge == null or capture._keychain == null or capture._scanner == null:
			_fail("native bridges not attached to capture UI")
	if capture._keychain is Object:
		var probe_code := int(capture._keychain.set_secret("smoke.probe", "probe", "1"))
		var probe_read: Dictionary = capture._keychain.get_secret("smoke.probe", "probe")
		capture._keychain.delete_secret("smoke.probe", "probe")
		_log("keychain_probe=" + str(probe_code) + " read_ok=" + str(probe_read.get("ok", false)))
		if probe_code != 0 or not bool(probe_read.get("ok", false)):
			_log("keychain_substituted=true")
			capture._keychain = FixtureKeychain.new()
	var font: Font = capture.theme.default_font if capture.theme != null else null
	var font_has_cjk := font != null and font.has_char("房".unicode_at(0))
	var font_is_sans := font is Resource and font.resource_path.ends_with("NotoSansSC-Regular.otf")
	_log("font_class=" + (font.get_class() if font != null else "null") + " font_path=" + (font.resource_path if font is Resource else "") + " font_has_cjk=" + str(font_has_cjk) + " font_is_sans=" + str(font_is_sans))
	_log("font_has_cjk=" + str(font_has_cjk))
	_log("font_is_sans=" + str(font_is_sans))
	if not (font is FontFile):
		_fail("theme default font is not bundled FontFile")
	if not font_has_cjk:
		_fail("bundled font lacks CJK glyph")
	if not font_is_sans:
		_fail("bundled font is not sans-serif NotoSansSC")
	if int(ProjectSettings.get_setting("display/window/handheld/orientation")) != 6:
		_fail("handheld orientation is not sensor (portrait + landscape)")
	var insets: Dictionary = capture._safe_insets()
	_log("safe_margins=" + str(insets))
	if int(insets.get("top", 0)) < 8 or int(insets.get("bottom", 0)) < 8:
		_fail("safe margins too small")
	if mode == "launch":
		var index := OS.get_environment("SMARTHOME_UI_LAUNCH_INDEX")
		if index.is_empty():
			index = "1"
		_log("launch_index=" + index)
		check_entry_screen("entry")
		await shot("launch-" + index + ".png", "launch-" + index)
		if errors.is_empty():
			_log("cold_launch_ok=true")
		finish()
		return
	if mode == "unsupported":
		await _run_unsupported()
		return
	await _run_walkthrough()

func _run_unsupported() -> void:
	if find_label_contains("没有激光雷达") == null:
		capture.enter({"home_id": "smoke-home", "rooms": {"smoke-room": "测试房间"}}, capture._bridge, capture._sync)
		await _frames(3)
	var capability: Dictionary = capture._bridge.check_capability()
	var code := int(capability.get("code", -1))
	_log("capability_code=" + str(code))
	_log("capability_raw=" + str(capability))
	if code != 1001:
		_fail("expected unsupported code 1001, got " + str(code))
	inspect("unsupported")
	check_safe("unsupported")
	check_label(find_label_contains("没有激光雷达"), 15, "unsupported_message")
	check_button(find_button("扫码连接电脑"), "unsupported_scan_button")
	check_button(find_button("手动粘贴配对资料"), "unsupported_manual_button")
	await shot("16-unsupported.png", "unsupported")
	if find_label_contains("没有激光雷达") != null:
		_log("ok_unsupported_message=true")
	finish()

func _run_walkthrough() -> void:
	if not (capture._bridge is Object) or not (capture._sync is Node):
		_fail("native bridge missing")
		finish()
		return
	# 1) Portrait entry.
	check_entry_screen("entry")
	await shot("01-entry.png", "entry")
	# 2) Landscape entry + setup layout.
	if not await _rotate(true):
		_fail("could not rotate to landscape")
	check_entry_screen("landscape_entry")
	await shot("02-landscape-entry.png", "landscape_entry")
	var manual_button := find_button("手动粘贴配对资料")
	if manual_button == null:
		_fail("manual fallback button missing in landscape")
	else:
		await tap(manual_button)
		await _frames(3)
		check_setup_screen("landscape_setup")
		await shot("03-landscape-setup.png", "landscape_setup")
		var back := find_button("返回")
		if back != null:
			await tap(back)
			await _frames(3)
	if not await _rotate(false):
		_fail("could not rotate back to portrait")
	check_entry_screen("entry_after_rotate")
	# 3) Denied camera page via real native scanner.
	var scan_button := find_button("扫码连接电脑")
	if scan_button == null:
		_fail("scan primary button missing")
		finish()
		return
	await tap(scan_button)
	await _frames(4)
	check_label(find_label_contains("相机权限被拒绝"), 15, "camera_denied_message")
	check_label(find_label_contains("设置 > 隐私与安全性 > 相机"), 15, "camera_denied_guide")
	check_button(find_button("重试扫码"), "camera_denied_retry")
	check_button(find_button("手动粘贴配对资料"), "camera_denied_manual")
	check_button(find_button("返回"), "camera_denied_back")
	inspect("camera_denied")
	check_safe("camera_denied")
	await shot("04-camera-denied.png", "camera_denied")
	if find_label_contains("设置 > 隐私与安全性 > 相机") != null:
		_log("ok_camera_denied=true")
	var retry_scan := find_button("重试扫码")
	if retry_scan != null:
		await tap(retry_scan)
		await _frames(4)
		if find_label_contains("设置 > 隐私与安全性 > 相机") == null:
			_fail("retry scan did not stay on denied guidance")
	var manual_from_denied := find_button("手动粘贴配对资料")
	if manual_from_denied == null:
		_fail("manual button missing from denied page")
		finish()
		return
	await tap(manual_from_denied)
	await _frames(3)
	# 4) Manual page: empty and wrong short-code click.
	check_setup_screen("setup")
	var pair_button := find_button("核对短码")
	if pair_button == null:
		_fail("manual pair button missing")
		finish()
		return
	await tap(pair_button)
	await _frames(2)
	check_label(find_label_contains("请先粘贴电脑配对资料"), 14, "setup_empty_message")
	await shot("05-setup-empty.png", "setup_empty")
	var texts := capture.find_children("*", "TextEdit", true, false)
	if texts.is_empty():
		_fail("manual payload TextEdit missing")
	else:
		texts[0].text = "这不是有效的配对资料"
		await _frames(2)
		await tap(pair_button)
		await _frames(2)
		check_label(find_label_contains("配对资料格式不对"), 14, "setup_wrong_message")
		await shot("06-setup-wrong.png", "setup_wrong")
	var back_setup := find_button("返回")
	if back_setup != null:
		await tap(back_setup)
		await _frames(3)
	check_entry_screen("entry_after_setup")
	# 5) Fixture peers for mock PC (Bonjour discovery itself is substituted in simulator smoke).
	var ready_a := _read_fixture_json("readyA.json")
	var ready_c := _read_fixture_json("readyC.json")
	if ready_a.is_empty() or ready_c.is_empty():
		_fail("mock PC ready fixtures missing")
		finish()
		return
	_add_peer("a", ready_a, "127.0.0.1", int(ready_a.get("port", 0)))
	_add_peer("c", ready_c, "127.0.0.1", int(ready_c.get("port", 0)))
	_add_peer("closed", ready_a, "127.0.0.1", 48299)
	# 6) Invalid QR payload decoded by native image scanner.
	await _scan_image("qr-invalid.png")
	await _wait_until(func(): return find_label_contains("二维码无效") != null, 3000)
	check_label(find_label_contains("二维码无效"), 15, "qr_invalid_message")
	check_button(find_button("重新扫码"), "qr_invalid_retry")
	check_button(find_button("手动粘贴配对资料"), "qr_invalid_manual")
	check_button(find_button("返回"), "qr_invalid_back")
	inspect("qr_invalid")
	check_safe("qr_invalid")
	await shot("07-qr-invalid.png", "qr_invalid")
	if find_label_contains("二维码无效") != null:
		_log("ok_qr_invalid=true")
	await _tap_button("返回")
	await _frames(3)
	# 7) Expired QR session rejected by mock PC 403.
	await _scan_image("qr-expired.png")
	await _wait_until(func(): return find_label("二维码已过期") != null, 8000)
	check_label(find_label("二维码已过期"), 20, "qr_expired_title")
	check_label(find_label_contains("重新点「配对手机」"), 15, "qr_expired_message")
	check_button(find_button("重新扫码"), "qr_expired_retry")
	check_button(find_button("手动粘贴配对资料"), "qr_expired_manual")
	check_button(find_button("返回"), "qr_expired_back")
	inspect("qr_expired")
	check_safe("qr_expired")
	await shot("08-qr-expired.png", "qr_expired")
	if find_label("二维码已过期") != null:
		_log("ok_qr_expired=true")
	await _tap_button("返回")
	await _frames(3)
	# 8) Unreachable PC port.
	await _scan_image("qr-closed.png")
	await _wait_until(func(): return find_label("连不上电脑") != null, 10000)
	check_label(find_label("连不上电脑"), 20, "connect_problem_title")
	check_label(find_label_contains("请确认手机和电脑连接同一个 Wi-Fi"), 15, "connect_problem_message")
	check_button(find_button("重试连接"), "connect_problem_retry")
	check_button(find_button("重新扫码"), "connect_problem_scan")
	check_button(find_button("手动粘贴配对资料"), "connect_problem_manual")
	check_button(find_button("返回"), "connect_problem_back")
	inspect("connect_problem")
	check_safe("connect_problem")
	await shot("09-cannot-connect.png", "connect_problem")
	if find_label("连不上电脑") != null:
		_log("ok_cannot_connect=true")
	var retry_connect := find_button("重试连接")
	if retry_connect != null:
		await tap(retry_connect)
		await _frames(5)
		await _wait_until(func(): return find_label("连不上电脑") != null, 10000)
		if find_label("连不上电脑") == null:
			_fail("connect retry did not return to connect problem page")
	await _tap_button("返回")
	await _frames(3)
	# 9) Wrong short code: tampered challenge rejected by mock PC.
	await _scan_image("qr-wrongcode.png")
	var code_button := await _wait_button("短码一致", 8000)
	if code_button == null:
		_fail("wrong-code page missing")
		finish()
		return
	var wrong_code := _code_text()
	_log("wrong_short_code=" + wrong_code)
	await tap(code_button)
	await _wait_until(func(): return find_label("短码核对失败") != null, 10000)
	check_label(find_label("短码核对失败"), 20, "wrong_code_title")
	check_label(find_label_contains("短码不一致或二维码已过期"), 15, "wrong_code_message")
	check_button(find_button("重新扫码"), "wrong_code_retry")
	check_button(find_button("手动粘贴配对资料"), "wrong_code_manual")
	check_button(find_button("返回"), "wrong_code_back")
	inspect("wrong_code")
	check_safe("wrong_code")
	await shot("10-short-code-failed.png", "wrong_code")
	if find_label("短码核对失败") != null:
		_log("ok_wrong_short_code=true")
	await _tap_button("返回")
	await _frames(3)
	# 10) Full mock-PC flow with valid QR image: scan -> short code -> room list -> capture entry.
	await _scan_image("qrA.png")
	var valid_code_button := await _wait_button("短码一致", 8000)
	if valid_code_button == null:
		_fail("scan short-code page missing")
		finish()
		return
	check_code_page("code_page")
	var scan_code := _code_text()
	_log("short_code=" + scan_code)
	await shot("11-short-code.png", "code_page")
	capture._bridge = FixtureBridge.new()
	await tap(valid_code_button)
	await _wait_until(func(): return find_label("房间清单") != null, 12000)
	if find_label("房间清单") == null:
		inspect("confirm_failure")
		await shot("debug-confirm-failure.png", "debug_confirm_failure")
		_fail("scan flow did not reach room list")
		finish()
		return
	check_label(find_label("房间清单"), 20, "room_list_title")
	check_label(find_label_contains("已拍好 0 / 1 间"), 15, "room_list_progress")
	check_label(find_label("客厅"), 15, "room_list_room")
	check_button(find_button("拍摄"), "room_list_shoot_button")
	inspect("room_list")
	check_safe("room_list")
	await shot("12-room-list.png", "room_list")
	if find_button("拍摄") != null:
		_log("ok_room_list=true")
	await tap(find_button("拍摄"))
	await _frames(3)
	check_label(find_label("客厅"), 20, "scanning_title")
	check_label(find_label_contains("房间轮廓已闭合"), 15, "scanning_status")
	check_button(find_button("完成"), "scanning_finish_button")
	check_button(find_button("暂停"), "scanning_pause_button")
	inspect("scanning")
	check_safe("scanning")
	await shot("13-scanning.png", "scanning")
	if find_button("完成") != null:
		_log("ok_scanning_entry=true")
	await tap(find_button("暂停"))
	await _frames(3)
	if find_label("房间清单") == null:
		_fail("pause did not return to room list")
	# 11) Manual valid payload: room list 书房 after pairing with mock PC B.
	await _tap_button("连接电脑")
	await _frames(3)
	check_setup_screen("manual_setup")
	var host_edits := capture.find_children("*", "LineEdit", true, false)
	var payloads := capture.find_children("*", "TextEdit", true, false)
	if host_edits.is_empty() or payloads.is_empty():
		_fail("manual inputs missing")
		finish()
		return
	var manual_payload := FileAccess.get_file_as_string(ProjectSettings.globalize_path(FIX).path_join("manualB.json"))
	host_edits[0].text = "127.0.0.1"
	payloads[0].text = manual_payload
	await _frames(2)
	await _tap_button("核对短码")
	var manual_code_button := await _wait_button("短码一致", 8000)
	if manual_code_button == null:
		_fail("manual valid pairing did not reach short-code page")
		finish()
		return
	check_code_page("manual_code_page")
	_log("manual_short_code=" + _code_text())
	await shot("14-manual-code.png", "manual_code_page")
	await tap(manual_code_button)
	await _wait_until(func(): return find_label("房间清单") != null, 12000)
	if find_label("房间清单") == null:
		inspect("manual_confirm_failure")
		await shot("debug-manual-confirm-failure.png", "debug_manual_confirm_failure")
		_fail("manual valid pairing did not reach room list")
		finish()
		return
	check_label(find_label("房间清单"), 20, "manual_room_list_title")
	check_label(find_label("书房"), 15, "manual_room_list_room")
	check_button(find_button("拍摄"), "manual_room_list_shoot")
	inspect("manual_room_list")
	check_safe("manual_room_list")
	await shot("15-manual-room-list.png", "manual_room_list")
	if find_label("书房") != null:
		_log("ok_manual_valid=true")
	if errors.is_empty():
		_log("ok_walkthrough=true")
	finish()

func check_entry_screen(stage: String) -> void:
	inspect(stage)
	check_safe(stage)
	check_label(find_label("房间采集"), 20, stage + "_title")
	check_label(find_label_contains("扫码并核对6位短码"), 15, stage + "_hint")
	check_button(find_button("扫码连接电脑"), stage + "_scan_button")
	check_button(find_button("手动粘贴配对资料"), stage + "_manual_button")

func check_setup_screen(stage: String) -> void:
	inspect(stage)
	check_safe(stage)
	check_label(find_label("连接电脑"), 20, stage + "_title")
	check_label(find_label_contains("备用方式"), 15, stage + "_hint")
	check_button(find_button("核对短码"), stage + "_pair_button")
	check_button(find_button("返回"), stage + "_back_button")
	var edits := capture.find_children("*", "LineEdit", true, false)
	if edits.is_empty() or edits[0].size.y < 40:
		_fail(stage + " host input missing or too small")
	var texts := capture.find_children("*", "TextEdit", true, false)
	if texts.is_empty() or texts[0].size.y < 40:
		_fail(stage + " payload input missing or too small")

func check_code_page(stage: String) -> void:
	inspect(stage)
	check_safe(stage)
	check_label(find_label("核对电脑短码"), 20, stage + "_title")
	check_label(find_label_contains("请确认电脑屏幕上显示的 6 位短码"), 15, stage + "_hint")
	var code_label := _code_label()
	if code_label == null:
		_fail(stage + " 6-digit code label missing")
	else:
		check_label(code_label, 34, stage + "_code")
		if code_label.text.length() != 6 or not code_label.text.is_valid_int():
			_fail(stage + " code is not 6 digits: " + code_label.text)
	check_button(find_button("短码一致"), stage + "_confirm_button")
	check_button(find_button("重新扫码" if stage == "code_page" else "返回"), stage + "_secondary_button")

func _code_text() -> String:
	var label := _code_label()
	return label.text if label != null else ""

func _code_label() -> Label:
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree():
			var t: String = node.text
			if t.length() == 6 and t.is_valid_int():
				return node
	return null

func _read_fixture_json(name: String) -> Dictionary:
	var path := ProjectSettings.globalize_path(FIX).path_join(name)
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func _add_peer(id: String, ready: Dictionary, host: String, port: int) -> void:
	var cert := Marshalls.base64_to_raw(str(ready.get("cert_der_b64", "")))
	var fingerprint := Pair.cert_fingerprint(cert).substr(0, 32)
	capture._peers[id] = {"host": host, "port": port, "txt": {
		"pc_id": str(ready.get("pc_id", "")), "cert_fp": fingerprint, "proto": "https-tls"}}

func _scan_image(name: String) -> void:
	var path := ProjectSettings.globalize_path(FIX).path_join(name)
	if not FileAccess.file_exists(path):
		_fail("missing QR fixture " + name)
		return
	if capture._scanner == null:
		_fail("QRScannerBridge missing")
		return
	var result: String = str(capture._scanner.scan_image(path))
	_log("scan_image=" + name + " result=" + result)
	if result != "ok":
		_fail("native scan_image failed: " + name)

func _tap_button(text: String) -> void:
	var button := find_button(text)
	if button == null:
		_fail("button missing: " + text)
		return
	await tap(button)

func _wait_button(text: String, ms: int) -> Button:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		var button := find_button(text)
		if button != null:
			await _frames(2)
			return button
	return null

func _is_landscape_window() -> bool:
	var size := get_window().size
	return size.x > size.y

func _is_portrait_window() -> bool:
	var size := get_window().size
	return size.x < size.y

func _rotate(landscape: bool) -> bool:
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_LANDSCAPE if landscape else DisplayServer.SCREEN_PORTRAIT)
	var ok := await _wait_until(_is_landscape_window if landscape else _is_portrait_window, 5000)
	await _frames(6)
	_log("orientation=" + ("landscape" if landscape else "portrait") + " ok=" + str(ok) + " window=" + str(get_window().size) + " visible=" + str(get_viewport().get_visible_rect().size))
	return ok

func inspect(stage: String) -> void:
	var label_count := 0
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree():
			label_count += 1
			var font: Font = node.get_theme_font("font")
			_log("label." + stage + "=" + node.text.replace("\n", " ") + " rect=" + str(node.size) + " font=" + (font.get_class() if font != null else "null"))
	var button_count := 0
	for node in capture.find_children("*", "Button", true, false):
		if node is Button and node.is_visible_in_tree():
			button_count += 1
			_log("button." + stage + "=" + node.text + " rect=" + str(node.get_global_rect()) + " disabled=" + str(node.disabled))
	_log("counts_" + stage + "=labels:" + str(label_count) + ",buttons:" + str(button_count))
	if label_count == 0:
		_fail(stage + " has no visible labels")
	if button_count == 0:
		_fail(stage + " has no visible buttons")

func check_safe(stage: String) -> void:
	var canvas := get_viewport().get_visible_rect().size
	var rects: Array = []
	for node in capture.find_children("*", "Control", true, false):
		if node is Label or node is Button or node is PanelContainer or node is LineEdit or node is TextEdit:
			if node.is_visible_in_tree() and node.size.x > 0 and node.size.y > 0:
				rects.append([node.get_class(), node.get_global_rect()])
	if not OS.has_feature("mobile"):
		_log("safe_ok_" + stage + "=true(desktop_unchecked)")
		return
	var screen := Vector2(DisplayServer.screen_get_size())
	var safe := Rect2(DisplayServer.get_display_safe_area())
	var fx := canvas.x / screen.x
	var fy := canvas.y / screen.y
	var safe_top := safe.position.y * fy
	var safe_bottom := canvas.y - (safe.position.y + safe.size.y) * fy
	var safe_left := safe.position.x * fx
	var safe_right := canvas.x - (safe.position.x + safe.size.x) * fx
	_log("safe_logical_" + stage + "=top:" + str(safe_top) + ",bottom:" + str(safe_bottom) + ",left:" + str(safe_left) + ",right:" + str(safe_right))
	var ok := true
	for item in rects:
		var r: Rect2 = item[1]
		if r.position.y < safe_top - 1.0 or r.end.y > canvas.y - safe_bottom + 1.0 or r.position.x < safe_left - 1.0 or r.end.x > canvas.x - safe_right + 1.0:
			_fail(stage + " " + str(item[0]) + " outside safe area rect=" + str(r))
			ok = false
	if ok:
		_log("safe_ok_" + stage + "=true")

func tap(control: Control) -> void:
	var pos := control.get_global_rect().get_center()
	pos = pos * Vector2(get_window().size) / get_viewport().get_visible_rect().size
	_log("tap=" + control.text + " at=" + str(pos) + " rect=" + str(control.get_global_rect()))
	for pressed in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = pos
		event.pressed = pressed
		Input.parse_input_event(event)
		await get_tree().process_frame

func shot(name: String, stage: String) -> void:
	_draw_seen = false
	RenderingServer.frame_post_draw.connect(_on_frame_post_draw, CONNECT_ONE_SHOT)
	var started := Time.get_ticks_msec()
	while not _draw_seen and Time.get_ticks_msec() - started < 3000:
		await get_tree().process_frame
	if RenderingServer.frame_post_draw.is_connected(_on_frame_post_draw):
		RenderingServer.frame_post_draw.disconnect(_on_frame_post_draw)
	if not _draw_seen:
		_fail("frame_post_draw timeout " + name)
		return
	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		_fail("empty screenshot " + name)
		return
	var file_name := _prefix + name
	var path := ProjectSettings.globalize_path(OUT).path_join(file_name)
	var result := image.save_png(path)
	_log("shot=" + file_name + " size=" + str(image.get_size()) + " result=" + str(result))
	check_text_pixels(image, stage)

func _on_frame_post_draw() -> void:
	_draw_seen = true

func check_text_pixels(image: Image, stage: String) -> void:
	var canvas := get_viewport().get_visible_rect().size
	var sx := float(image.get_width()) / canvas.x
	var sy := float(image.get_height()) / canvas.y
	var label_index := 0
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree() and not node.text.is_empty():
			var r: Rect2 = node.get_global_rect()
			var count := count_pixels(image, r, sx, sy, "dark")
			_log("text_pixels_" + stage + "_label" + str(label_index) + "=" + str(count))
			if count < 12:
				_fail(stage + " label text pixels missing: " + node.text.substr(0, 12))
			label_index += 1
	var button_index := 0
	for node in capture.find_children("*", "Button", true, false):
		if node is Button and node.is_visible_in_tree() and not node.text.is_empty():
			var r: Rect2 = node.get_global_rect().grow(-4.0)
			var kind := "bright" if str(node.theme_type_variation) == "PrimaryButton" else "dark"
			var count := count_pixels(image, r, sx, sy, kind)
			_log("text_pixels_" + stage + "_button" + str(button_index) + "=" + str(count))
			if count < 12:
				_fail(stage + " button text pixels missing: " + node.text)
			button_index += 1
	var input_index := 0
	for node in capture.find_children("*", "LineEdit", true, false):
		if node is LineEdit and node.is_visible_in_tree():
			var r: Rect2 = node.get_global_rect().grow(-4.0)
			var count := count_pixels(image, r, sx, sy, "dark")
			_log("text_pixels_" + stage + "_lineedit" + str(input_index) + "=" + str(count))
			if count < 8:
				_fail(stage + " LineEdit text/placeholder pixels missing")
			input_index += 1
	for node in capture.find_children("*", "TextEdit", true, false):
		if node is TextEdit and node.is_visible_in_tree():
			var r: Rect2 = node.get_global_rect().grow(-4.0)
			var count := count_pixels(image, r, sx, sy, "dark")
			_log("text_pixels_" + stage + "_textedit=" + str(count))
			if count < 8:
				_fail(stage + " TextEdit text/placeholder pixels missing")
	var nonbg := 0
	var total := 0
	var step := 12
	for y in range(0, image.get_height(), step):
		for x in range(0, image.get_width(), step):
			total += 1
			var c := image.get_pixel(x, y)
			if absf(c.r - 0.086) + absf(c.g - 0.106) + absf(c.b - 0.153) > 0.25:
				nonbg += 1
	_log("nonblank_" + stage + "=" + str(nonbg) + "/" + str(total))
	if total > 0 and float(nonbg) / float(total) < 0.05:
		_fail(stage + " screenshot looks blank")

func count_pixels(image: Image, rect: Rect2, sx: float, sy: float, kind: String) -> int:
	var x0 := maxi(0, int(rect.position.x * sx))
	var y0 := maxi(0, int(rect.position.y * sy))
	var x1 := mini(image.get_width(), int(rect.end.x * sx))
	var y1 := mini(image.get_height(), int(rect.end.y * sy))
	var count := 0
	for y in range(y0, y1, 2):
		for x in range(x0, x1, 2):
			var c := image.get_pixel(x, y)
			if kind == "dark":
				var lum := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
				if lum < 0.65:
					count += 1
			else:
				if c.r > 0.80 and c.g > 0.72 and c.b > 0.62:
					count += 1
	return count

func find_label(caption: String) -> Label:
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.text == caption and node.is_visible_in_tree():
			return node
	return null

func find_label_contains(part: String) -> Label:
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and part in node.text and node.is_visible_in_tree():
			return node
	return null

func find_button(caption: String) -> Button:
	for node in capture.find_children("*", "Button", true, false):
		if node is Button and node.text == caption and node.is_visible_in_tree():
			return node
	return null

func check_label(label: Label, font_size: int, what: String) -> void:
	if label == null:
		_fail(what + " missing")
		return
	if label.size.x < 10 or label.size.y < float(font_size):
		_fail(what + " bad size " + str(label.size))
	var font: Font = label.get_theme_font("font")
	if font == null or label.text.is_empty() or not font.has_char(label.text.unicode_at(0)):
		_fail(what + " font missing glyph")
	var minimum := label.get_minimum_size()
	if minimum.x > label.size.x + 1.0 or minimum.y > label.size.y + 2.0:
		_fail(what + " clipped min=" + str(minimum) + " size=" + str(label.size))
	_log("ok_" + what + "=true")

func check_button(button: Button, what: String) -> void:
	if button == null:
		_fail(what + " missing")
		return
	if button.disabled:
		_fail(what + " disabled")
	if button.size.x < 44 or button.size.y < 44:
		_fail(what + " touch area too small " + str(button.size))
	var font: Font = button.get_theme_font("font")
	if font == null or not font.has_char(button.text.unicode_at(0)):
		_fail(what + " font missing glyph")
	var text_width := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	if text_width > button.size.x - 8.0:
		_fail(what + " text clipped width=" + str(text_width) + " button=" + str(button.size.x))
	_log("ok_" + what + "=true")

func finish() -> void:
	var tag := OS.get_environment("SMARTHOME_UI_SMOKE_TAG")
	if tag.is_empty():
		tag = mode
	var report := PackedStringArray()
	report.append_array(lines)
	if errors.is_empty():
		report.append("SMOKE_RESULT: PASS")
	else:
		for item in errors:
			report.append("ERROR: " + item)
		report.append("SMOKE_RESULT: FAIL")
	var base := ProjectSettings.globalize_path(OUT)
	var final_name := "report-" + tag + ".txt"
	var tmp := base.path_join(final_name + ".tmp")
	var text := "\n".join(report) + "\n"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()
		DirAccess.rename_absolute(tmp, base.path_join(final_name))
	print(text)
