extends Node

const OUT := "user://ui-smoke"
const FIX := "user://ui-fixture"
const ROOT := "user://capture_queue"
const SETTINGS := "user://capture_connection.json"

class UploadStub extends Node:
	func upload(_home: String, _id: String, _package: Dictionary) -> Dictionary:
		return {"stored": true, "preview": {"walls": [[0, 0, 350, 0], [350, 0, 350, 200]]}}

class StubClient extends Node:
	func fetch_homes() -> Dictionary:
		return {"h1": 1, "h2": 1}
	func fetch_home_meta(id: String) -> Dictionary:
		return {"name": "一号家庭" if id == "h1" else "二号家庭", "rooms": {"living": "客厅"}}
	func fetch_rooms(_id: String) -> Dictionary:
		return {"living": "客厅"}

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

func _wait_button(text: String, ms: int) -> Button:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		var button := find_button(text)
		if button != null:
			await _frames(2)
			return button
	return null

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
	_log("window=" + str(get_window().size) + " visible=" + str(get_viewport().get_visible_rect().size) + " content_scale=" + str(get_window().content_scale_size))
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
	if mode.begins_with("restore_") and OS.get_environment("SMARTHOME_UI_SMOKE_KEYCHAIN") != "1":
		if not Engine.has_singleton("KeychainBridge") or capture._keychain != Engine.get_singleton("KeychainBridge") or FileAccess.file_exists("user://smoke_keychain.json"):
			_fail("native restore requires isolated system keychain")
			finish()
			return
		_log("native_keychain=true")
	if mode == "restore_pair":
		await _run_restore_pair()
		return
	if mode == "restore_online":
		await _run_restore_online()
		return
	if mode == "restore_offline":
		await _run_restore_offline()
		return
	if mode == "scan":
		await _run_scan()
		return
	await _run_walkthrough()

# 原生桥接和叠层是真的，只有相机画面是仅模拟器编译的替身。
func _scan_state() -> Dictionary:
	await _frames(6)
	return capture._bridge.debug_scan("state", 0)

func _drive(command: String, value := 0) -> Dictionary:
	var result: Dictionary = capture._bridge.debug_scan(command, value)
	await _frames(6)
	return result

func _expect(ok: bool, key: String, _detail: Variant = "") -> void:
	_log("check=" + key + " passed=" + str(ok))
	if ok:
		_log(key + "=true")
	else:
		_fail(key)

# 原生视图不在 Godot 画布里，请工作流用 simctl 截整屏。
func _native_shot(name: String) -> void:
	await get_tree().create_timer(0.6).timeout
	var marker := ProjectSettings.globalize_path(OUT).path_join("need_shot_" + _prefix + name)
	FileAccess.open(marker, FileAccess.WRITE).close()
	var started := Time.get_ticks_msec()
	# CI 上 simctl 截屏有时超过 20 秒；页面必须停住等它。
	var done := await _wait_until(func(): return not FileAccess.file_exists(marker), 90000)
	_expect(done, "ok_shot_" + name, "%d ms" % (Time.get_ticks_msec() - started))

func _overlay_ok(s: Dictionary) -> bool:
	return s.get("overlay", false) and s.get("camera", "") == "RoomScanStandIn" and s.get("full", false) \
		and int(s.get("overlays", 0)) == 1 and s.get("panel_safe", false) \
		and s.primary.hit and s.primary.safe and s.secondary.hit and s.secondary.safe \
		and int(s.primary.height) >= 44 and int(s.secondary.height) >= 44 \
		and int(s.get("font", 0)) == 17 and s.get("fits", false) and s.get("clear", false)

func _overlay_gone(s: Dictionary) -> bool:
	return not s.get("overlay", true) and not s.get("scanning", true) and not s.get("ticking", true)

func _begin_scan(id: String) -> void:
	capture._start(id)
	await _frames(6)

func _run_scan() -> void:
	var sync := UploadStub.new()
	capture.add_child(sync)
	var rooms := {"bed": "卧室", "living": "客厅", "study": "书房"}
	capture.enter({"home_id": "scan-" + str(randi()), "rooms": rooms}, capture._bridge, sync)
	await _frames(4)
	_expect(find_button("拍摄") != null, "ok_scan_room_list", _visible_text())
	await tap(find_button("拍摄"))
	var s := await _scan_state()
	_expect(_overlay_ok(s) and not s.primary.enabled and s.secondary.title == "暂停", "ok_overlay_shown", s)
	await _native_shot("18-scan-start.png")
	var messages := {}
	for hint in range(1, 8):
		await _drive("hint", hint)
		s = await _scan_state()
		messages[s.get("message", "")] = true
		_expect(_overlay_ok(s), "ok_hint_%d_portrait" % hint, s)
		if hint == 4:
			await _native_shot("19-scan-hint-light.png")
	_expect(messages.size() == 7, "ok_hints_switch", messages.keys())
	await _drive("hint", 0)
	capture._scan_started_ms -= 60000
	s = await _scan_state()
	_expect("一直没认出墙" in s.get("message", ""), "ok_stuck_advice", s.get("message"))
	await _native_shot("20-scan-no-wall.png")
	await _drive("walls", 3)
	s = await _scan_state()
	_expect("3 面墙" in s.message and s.primary.enabled and _overlay_ok(s), "ok_walls_grow", s)
	await _native_shot("21-scan-walls.png")
	var tapped := await _drive("tap_primary")
	s = await _scan_state()
	_expect(tapped.hit and s.primary.title == "仍然完成" and s.secondary.title == "继续扫", "ok_confirm_open_outline", s)
	await _native_shot("22-scan-confirm.png")
	await _drive("tap_secondary")
	s = await _scan_state()
	_expect(s.primary.title == "完成" and s.scanning, "ok_continue_scanning", s)
	_expect(await _rotate(true), "ok_scan_rotate")
	s = await _scan_state()
	_expect(_overlay_ok(s) and s.landscape, "ok_overlay_landscape", s)
	await _native_shot("23-scan-landscape.png")
	# 最长的文字在横屏也不能截断、不能压住按钮。
	capture._stuck = true
	for hint in [5, 6, 7]:
		await _drive("hint", hint)
		s = await _scan_state()
		_expect(_overlay_ok(s), "ok_hint_%d_landscape" % hint, s)
	await _native_shot("27-scan-landscape-long.png")
	await _drive("hint", 0)
	await _rotate(false)
	s = await _scan_state()
	_expect(_overlay_ok(s) and not s.landscape, "ok_overlay_portrait_again", s)
	await _drive("tap_secondary")
	s = await _scan_state()
	_expect(_overlay_gone(s) and find_label("房间清单") != null, "ok_pause_closes", s)
	await _begin_scan("bed")
	s = await _scan_state()
	_expect(_overlay_ok(s), "ok_reopen_after_pause", s)
	await _drive("resign")
	s = await _scan_state()
	_expect(_overlay_ok(s) and s.scanning, "ok_focus_loss_keeps_scan", s)
	await _drive("freeze", 1)
	await get_tree().create_timer(5.5).timeout
	s = await _scan_state()
	_expect(s.scanning and "画面停住" in s.message and _overlay_ok(s), "ok_interruption_keeps_scan", s)
	await _native_shot("28-scan-interrupted.png")
	_expect(int(capture._bridge.get_diagnostics().get("interruptions", 0)) == 1, "ok_stall_counted", capture._bridge.get_diagnostics())
	await _drive("freeze", 0)
	s = await _scan_state()
	_expect(s.scanning and not "画面停住" in s.message, "ok_interruption_ended", s)
	await _drive("background")
	s = await _scan_state()
	_expect(_overlay_gone(s) and find_label("房间清单") != null, "ok_background_closes", s)
	await _begin_scan("bed")
	await _drive("error", 1101)
	s = await _scan_state()
	_expect(_overlay_gone(s) and find_label_contains("太热") != null, "ok_session_error", s)
	await shot("24-scan-error-list.png", "scan_error")
	# 保存迟迟不回：可以离开，迟到的结果不进下一次。
	await _begin_scan("bed")
	await _drive("slow_export", 4)
	await _drive("closed", 4)
	await _drive("tap_primary")
	_expect(find_button("不等了，返回清单") != null, "ok_saving_has_exit", _visible_text())
	await shot("29-saving.png", "saving")
	await tap(find_button("不等了，返回清单"))
	await _begin_scan("bed")
	await get_tree().create_timer(5.0).timeout
	s = await _scan_state()
	_expect(_overlay_ok(s) and s.scanning and capture._page == "scanning", "ok_late_result_ignored", s)
	await _drive("closed", 4)
	await _drive("tap_primary")
	_expect(await _wait_until(func(): return find_button("这个房间拍好了") != null, 6000), "ok_finish_preview", _visible_text())
	_expect(_overlay_gone(await _scan_state()), "ok_finish_closes")
	await _begin_scan("bed")
	s = await _scan_state()
	_expect(_overlay_ok(s), "ok_retake_reopens", s)
	await _drive("closed", 4)
	await _drive("tap_primary")
	await _wait_until(func(): return find_button("这个房间拍好了") != null, 6000)
	await tap(find_button("这个房间拍好了"))
	await _frames(4)
	await tap(find_button("补拍"))
	await _frames(4)
	_expect(find_button("确认补拍") != null, "ok_retake_asks", _visible_text())
	await shot("30-retake-confirm.png", "retake_confirm")
	await tap(find_button("返回"))
	await _frames(4)
	await _begin_scan("living")
	s = await _scan_state()
	_expect(_overlay_ok(s) and "客厅" in s.message, "ok_second_room", s)
	await _drive("walls", 2)
	await _drive("tap_primary")
	await _drive("tap_primary")
	_expect(await _wait_until(func(): return find_label_contains("没有围成一圈") != null, 6000), "ok_open_outline_finish", _visible_text())
	await shot("25-scan-open-preview.png", "scan_open_preview")
	await tap(find_button("这个房间拍好了"))
	_expect(await _wait_until(func(): return find_button("诊断") != null, 6000), "ok_diag_entry", _visible_text())
	_expect(find_label("轮廓未闭合") != null, "ok_open_marked", _visible_text())
	await shot("31-room-list-open.png", "room_list_open")
	var scroll: ScrollContainer = capture._scroll
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await _frames(3)
	await tap(find_button("诊断"))
	await _frames(4)
	var text := _visible_text()
	_expect("iOS：" in text and "机型：" in text and "墙：2" in text and "scan-" not in text, "ok_diagnostics", text)
	check_safe("diagnostics")
	await shot("26-diagnostics.png", "diagnostics")
	finish()

func _run_unsupported() -> void:
	if find_label_contains("没有激光雷达") == null:
		capture.enter({"home_id": "smoke-home", "rooms": {"smoke-room": "测试房间"}}, capture._bridge, capture._sync)
		await _frames(3)
	var capability: Dictionary = capture._bridge.check_capability()
	var code := int(capability.get("code", -1))
	_log("capability_code=" + str(code))
	if code != 1001:
		_fail("expected unsupported code 1001, got " + str(code))
	inspect("unsupported")
	check_safe("unsupported")
	check_label(find_label_contains("没有激光雷达"), 15, "unsupported_message")
	check_button(find_button("扫码连接电脑"), "unsupported_scan_button")
	if "手动粘贴" in _visible_text():
		_fail("unsupported page still shows manual paste text")
	await shot("17-unsupported.png", "unsupported")
	if find_label_contains("没有激光雷达") != null:
		_log("ok_unsupported_message=true")
	finish()

func _run_restore_pair() -> void:
	if FileAccess.file_exists(SETTINGS):
		_fail("pair fixture inherited settings")
		finish()
		return
	await _wait_until(func(): return find_button("扫码连接电脑") != null, 3000)
	await _scan_image("qr_restore.png")
	var code_button := await _wait_button("短码一致", 15000)
	_log_pc_result("restore_start")
	if code_button == null:
		_fail("restore_pair did not reach short-code page")
		finish()
		return
	_comparison("restore")
	await _frames(2)
	await tap(code_button)
	var list_ready := await _wait_until(func(): return find_label("房间清单") != null, 12000)
	if not list_ready:
		_fail("restore_pair did not save token and reach room list")
		finish()
		return
	await _frames(3)
	var room_count := _count_room_labels()
	_log("restore_pair_rooms=" + str(room_count) + " settings_exists=" + str(FileAccess.file_exists(SETTINGS)))
	if room_count != 15:
		_fail("restore_pair room count " + str(room_count))
	if not FileAccess.file_exists(SETTINGS):
		_fail("restore_pair settings not saved")
	inspect("restore_pair")
	check_safe("restore_pair")
	await shot("restore-pair-room-list.png", "restore_pair")
	if room_count == 15 and FileAccess.file_exists(SETTINGS):
		_log("ok_restore_pair=true")
	finish()

func _run_restore_online() -> void:
	var list_ready := await _wait_until(func(): return find_label("房间清单") != null, 8000)
	var rooms := _count_room_labels()
	var done := await _wait_until(func(): return not capture._connection_checking, 16000)
	await _frames(3)
	var offline_text := find_label_contains("暂时没连上电脑") != null
	_log("restore_online list=" + str(list_ready) + " rooms=" + str(rooms) + " check_done=" + str(done) + " failed=" + str(capture._connection_failed) + " offline_text=" + str(offline_text) + " restored=" + str(capture._client._token.size() == 32))
	_log("debug_restore_online=" + _client_debug())
	if not list_ready or rooms != 15 or not done or capture._connection_failed or offline_text or capture._client._token.size() != 32:
		_fail("restore_online did not restore 15-room list with online PC")
	inspect("restore_online")
	check_safe("restore_online")
	await shot("restore-online-room-list.png", "restore_online")
	if not offline_text and rooms == 15:
		_log("ok_restore_online=true")
	finish()

func _run_restore_offline() -> void:
	var list_ready := await _wait_until(func(): return find_label("房间清单") != null, 8000)
	var rooms := _count_room_labels()
	await _wait_until(func(): return not capture._connection_checking and capture._connection_failed, 15000)
	await _frames(3)
	var notice := find_label_contains("暂时没连上电脑") != null
	var retry := find_button("重试连接")
	var entry_visible := find_button("扫码连接电脑") != null
	log_line_extra("restore_offline", "list=%s rooms=%d failed=%s notice=%s retry=%s entry=%s" % [str(list_ready), rooms, str(capture._connection_failed), str(notice), str(retry != null), str(entry_visible)])
	inspect("restore_offline")
	check_safe("restore_offline")
	await shot("restore-offline-room-list.png", "restore_offline")
	var ok := list_ready and rooms == 15 and notice and retry != null and not entry_visible
	if not ok:
		_fail("restore_offline did not keep room list with retry")
	if retry != null:
		await tap(retry)
		var retry_done := await _wait_until(func(): return not capture._connection_checking, 14000)
		var still_ok: bool = capture._connection_failed and find_label("房间清单") != null and _count_room_labels() == 15 and find_button("重试连接") != null and find_button("扫码连接电脑") == null
		_log("restore_offline_retry_done=" + str(retry_done) + " still_room_list=" + str(still_ok))
		if not still_ok:
			_fail("restore_offline retry lost room list")
		else:
			ok = true
	if ok:
		_log("ok_restore_offline=true")
	finish()

func log_line_extra(stage: String, message: String) -> void:
	_log("detail_" + stage + "=" + message)

func _count_room_labels() -> int:
	var count := 0
	for i in range(1, 16):
		if find_label("房间%02d" % i) != null:
			count += 1
	return count

func _run_walkthrough() -> void:
	if capture._scanner == null:
		_fail("scanner singleton missing")
		finish()
		return
	# 1) Entry portrait + landscape (scan-only entry, no manual paste).
	check_entry_screen("entry")
	await shot("01-entry.png", "entry")
	if not await _rotate(true):
		_fail("could not rotate to landscape")
	check_entry_screen("landscape_entry")
	await shot("02-landscape-entry.png", "landscape_entry")
	if not await _rotate(false):
		_fail("could not rotate back to portrait")
	check_entry_screen("entry_after_rotate")
	# 2) Camera denied page (real native startScan returns 1002).
	await _tap_button("扫码连接电脑")
	var denied_ready := await _wait_until(func(): return find_label("需要相机权限") != null, 4000)
	check_label(find_label_contains("相机权限被拒绝"), 15, "camera_denied_message")
	check_label(find_label_contains("设置 > 隐私与安全性 > 相机"), 15, "camera_denied_guide")
	check_button(find_button("重试扫码"), "camera_denied_retry")
	check_button(find_button("返回"), "camera_denied_back")
	if "手动粘贴" in _visible_text():
		_fail("camera denied page still shows manual paste text")
	inspect("camera_denied")
	check_safe("camera_denied")
	await shot("03-camera-denied.png", "camera_denied")
	if denied_ready and find_label_contains("设置 > 隐私与安全性 > 相机") != null:
		_log("ok_camera_denied=true")
	await _tap_button("返回")
	await _wait_until(func(): return find_button("扫码连接电脑") != null, 3000)
	# 3) Invalid QR.
	await _scan_image("qr-invalid.png")
	await _wait_until(func(): return find_label_contains("二维码无效") != null, 4000)
	check_label(find_label_contains("二维码无效"), 15, "qr_invalid_message")
	if "手动粘贴" in _visible_text():
		_fail("qr invalid page still shows manual paste text")
	inspect("qr_invalid")
	check_safe("qr_invalid")
	await shot("04-qr-invalid.png", "qr_invalid")
	if find_label_contains("二维码无效") != null:
		_log("ok_qr_invalid=true")
	await _tap_button("返回")
	await _wait_until(func(): return find_button("扫码连接电脑") != null, 3000)
	# 4) Expired QR (old actual PC QR from the real PC service).
	await _scan_image("qr_expired.png")
	var expired_arrived := await _wait_until(func(): return find_label("二维码已过期") != null, 10000)
	if not expired_arrived:
		_log("debug_qr_expired=" + _client_debug())
	_log_pc_result("expired")
	check_label(find_label("二维码已过期"), 20, "qr_expired_title")
	check_label(find_label_contains("重新点「配对手机」"), 15, "qr_expired_message")
	if "手动粘贴" in _visible_text():
		_fail("qr expired page still shows manual paste text")
	inspect("qr_expired")
	check_safe("qr_expired")
	await shot("05-qr-expired.png", "qr_expired")
	if find_label("二维码已过期") != null:
		_log("ok_qr_expired=true")
	await _tap_button("返回")
	await _wait_until(func(): return find_button("扫码连接电脑") != null, 3000)
	# 5) Wrong short code (derived from real PC QR by tampering challenge).
	await _scan_fresh("wrong", "qr_wrongcode.png")
	var wrong_button := await _wait_button("短码一致", 12000)
	_log_pc_result("wrong_start")
	if wrong_button == null:
		_fail("wrong-code page missing")
		_log("debug_wrong=" + _client_debug())
	else:
		_comparison("wrong")
		await _tap_button("短码一致")
		await _wait_until(func(): return find_label("短码核对失败") != null, 10000)
		check_label(find_label("短码核对失败"), 20, "wrong_code_title")
		if "手动粘贴" in _visible_text():
			_fail("short code failure page still shows manual paste text")
		inspect("wrong_code")
		check_safe("wrong_code")
		await shot("06-short-code-failed.png", "wrong_code")
		if find_label("短码核对失败") != null:
			_log("ok_wrong_short_code=true")
		await _tap_button("返回")
		await _wait_until(func(): return find_button("扫码连接电脑") != null, 3000)
	# 6) Rescan the same QR while pending -> PC returns 400 -> ask to create a new QR (no Wi-Fi).
	await _scan_fresh("rescan", "qr_rescan.png")
	var rescan_button := await _wait_button("短码一致", 12000)
	_log_pc_result("rescan_start")
	if rescan_button == null:
		_fail("rescan first code page missing")
		_log("debug_rescan=" + _client_debug())
	else:
		_comparison("rescan")
		await _scan_image("qr_rescan.png")
		var repair_ready := await _wait_until(func(): return find_label("需要重新生成二维码") != null, 10000)
		var repair_text := _visible_text()
		if not repair_ready or "重新点「配对手机」" not in repair_text or "Wi-Fi" in repair_text or "手动粘贴" in repair_text:
			_fail("rescan 400 did not show repair-QR guidance without Wi-Fi/manual")
		inspect("repair_qr")
		check_safe("repair_qr")
		await shot("07-repair-qr.png", "repair_qr")
		if repair_ready and "重新点「配对手机」" in repair_text:
			_log("ok_rescan_400_pair_again=true")
		await _tap_button("返回")
		await _wait_until(func(): return find_button("扫码连接电脑") != null, 3000)
	# 7) Valid QR from real PC: short code -> local net event keeps code page -> keychain failure -> continue.
	await _scan_fresh("valid", "qr_valid.png")
	var valid_button := await _wait_button("短码一致", 15000)
	_log_pc_result("valid_start")
	if valid_button == null:
		_fail("valid QR did not reach short-code page")
		_log("debug_valid=" + _client_debug())
		finish()
		return
	check_code_page("code_page")
	_comparison("valid")
	await shot("08-short-code.png", "code_page")
	capture._local_net_denied(3001)
	await _frames(3)
	var code_still := find_button("短码一致") != null and find_label("核对电脑短码") != null and find_button("扫码连接电脑") == null and "本地网络" in _visible_text()
	_log("local_net_on_code_keeps_page=" + str(code_still))
	check_safe("code_local_net")
	await shot("09-code-local-net.png", "code_local_net")
	if not code_still:
		_fail("local network denied kicked the short-code page")
	else:
		_log("ok_local_net_code_page=true")
	capture._bridge = load("res://tests/ui/phone/smoke_bridge.gd").new()
	await _tap_button("短码一致")
	var key_page := await _wait_until(func(): return find_label("无法保存配对信息") != null, 12000)
	if not key_page:
		_fail("keychain failure page not shown")
		_log("debug_keychain_missing=" + _client_debug())
		inspect("keychain_missing")
		finish()
		return
	var key_texts := _visible_text()
	if not "错误码 -34018" in key_texts or FileAccess.file_exists(SETTINGS):
		_fail("expected unsaved pairing after injected keychain failure")
	check_label(find_label_contains("错误码"), 15, "keychain_error_code_hint")
	check_label(find_label_contains("重新签名"), 15, "keychain_resign_hint")
	check_button(find_button("本次先用，不保存"), "keychain_continue_button")
	check_button(find_button("重试保存"), "keychain_retry_button")
	if "手动粘贴" in key_texts:
		_fail("keychain failure page still shows manual paste text")
	inspect("keychain_failure")
	check_safe("keychain_failure")
	await shot("10-keychain-failure.png", "keychain_failure")
	if key_page and "重新签名" in key_texts and "本次先用，不保存" in key_texts:
		_log("ok_keychain_failure_page=true")
	await _tap_button("本次先用，不保存")
	var list_ready := await _wait_until(func(): return find_label("房间清单") != null, 12000)
	if not list_ready:
		_fail("continue without keychain did not reach room list")
		finish()
		return
	await _frames(4)
	var rooms := _count_room_labels()
	log_line_extra("walkthrough", "rooms=" + str(rooms))
	if rooms != 15:
		_fail("expected 15 rooms from real PC QR, got " + str(rooms))
	else:
		_log("ok_15_rooms=true")
	check_label(find_label("房间清单"), 20, "room_list_title")
	check_label(find_label_contains("已拍好 0 / 15 间"), 15, "room_list_progress")
	inspect("room_list")
	check_safe("room_list")
	await shot("11-room-list-top.png", "room_list_top")
	# 8) 15-room drag scrolling portrait.
	await _run_room_list_drag_tests("portrait")
	# 9) Scroll bottom -> last room + bottom button visible -> tap shoot normally.
	var scroll: ScrollContainer = capture._scroll
	var bar := scroll.get_v_scroll_bar()
	scroll.scroll_vertical = int(bar.max_value)
	await _frames(3)
	var last_label := find_label("房间15")
	var bottom_btn := find_button("连接电脑")
	var safe_rect := _safe_bounds()
	var bottom_ok := last_label != null and bottom_btn != null and _rect_in_rect(last_label.get_global_rect(), safe_rect) and _rect_in_rect(bottom_btn.get_global_rect(), safe_rect)
	_log("portrait_bottom last_room=" + str(last_label != null) + " last_rect=" + str(last_label.get_global_rect() if last_label != null else Rect2()) + " bottom_button=" + str(bottom_btn != null) + " bottom_rect=" + str(bottom_btn.get_global_rect() if bottom_btn != null else Rect2()) + " in_safe=" + str(bottom_ok))
	check_safe("room_list_bottom")
	await shot("12-room-list-bottom.png", "room_list_bottom")
	if not bottom_ok:
		_fail("portrait bottom room/button not visible in safe area")
	else:
		_log("ok_room_list_bottom=true")
	scroll.scroll_vertical = 0
	await _frames(2)
	var shoot := _find_onscreen_button("拍摄")
	if shoot == null:
		_fail("no onscreen shoot button")
	else:
		await tap(shoot)
		var scanning := await _wait_until(func(): return find_button("完成") != null, 4000)
		check_button(find_button("完成"), "scanning_finish_button")
		check_button(find_button("暂停"), "scanning_pause_button")
		check_label(find_label_contains("房间轮廓已闭合"), 15, "scanning_status")
		inspect("scanning")
		check_safe("scanning")
		await shot("13-scanning.png", "scanning")
		if scanning:
			_log("ok_capture_entry=true")
			await _tap_button("暂停")
			await _wait_until(func(): return find_label("房间清单") != null, 4000)
	# 10) Landscape 15-room list dragging and bottom visibility.
	if not await _rotate(true):
		_fail("could not rotate to landscape for room list")
	await _frames(4)
	if find_label("房间清单") == null:
		_fail("room list missing after landscape rotate")
	else:
		await _run_room_list_drag_tests("landscape")
		scroll = capture._scroll
		bar = scroll.get_v_scroll_bar()
		scroll.scroll_vertical = int(bar.max_value)
		await _frames(3)
		last_label = find_label("房间15")
		bottom_btn = find_button("连接电脑")
		safe_rect = _safe_bounds()
		var land_ok := last_label != null and bottom_btn != null and _rect_in_rect(last_label.get_global_rect(), safe_rect) and _rect_in_rect(bottom_btn.get_global_rect(), safe_rect)
		_log("landscape_bottom last_room=" + str(last_label != null) + " last_rect=" + str(last_label.get_global_rect() if last_label != null else Rect2()) + " bottom_button=" + str(bottom_btn != null) + " bottom_rect=" + str(bottom_btn.get_global_rect() if bottom_btn != null else Rect2()) + " in_safe=" + str(land_ok))
		check_safe("room_list_landscape_bottom")
		await shot("14-room-list-landscape-bottom.png", "room_list_landscape_bottom")
		if not land_ok:
			_fail("landscape bottom room/button not visible in safe area")
		else:
			_log("ok_landscape_room_list=true")
	if not await _rotate(false):
		_fail("could not rotate back to portrait after room list")
	await _frames(4)
	# 11) Room list 连接电脑 enters scan, 返回 returns to room list.
	if find_label("房间清单") != null:
		scroll = capture._scroll
		bar = scroll.get_v_scroll_bar()
		scroll.scroll_vertical = int(bar.max_value)
		await _frames(2)
		var connect_btn := _find_onscreen_button("连接电脑")
		if connect_btn == null:
			_fail("no onscreen connect button in room list")
		else:
			await tap(connect_btn)
			var denied_from_list := await _wait_until(func(): return find_label("需要相机权限") != null, 4000)
			await _tap_button("返回")
			var returned := await _wait_until(func(): return find_label("房间清单") != null, 4000)
			var entry_visible := find_button("扫码连接电脑") != null
			_log("roomlist_connect_scan=" + str(denied_from_list) + " back_to_roomlist=" + str(returned) + " entry_visible=" + str(entry_visible))
			if not denied_from_list or not returned or entry_visible:
				_fail("room list connect/back dead end")
			else:
				_log("ok_roomlist_connect_back=true")
	# 12) All done page has usable button returning to room list.
	if find_label("房间清单") != null:
		var home_id := str(capture.state.home_id)
		var progress_dir := ProjectSettings.globalize_path(ROOT).path_join(home_id)
		DirAccess.make_dir_recursive_absolute(progress_dir)
		var progress := {}
		for id in capture.state.rooms:
			progress[id] = {"confirmed": true, "capture_id": "done-" + str(id)}
		var pf := FileAccess.open(progress_dir.path_join("progress.json"), FileAccess.WRITE)
		pf.store_string(JSON.stringify(progress))
		pf.close()
		capture.enter(capture._config, capture._bridge, capture._client)
		var done_ready := await _wait_until(func(): return find_label("全部拍好了，去电脑上核对") != null, 4000)
		var back_room := find_button("返回房间清单")
		await shot("15-all-done.png", "all_done")
		var back_ok := false
		if done_ready and back_room != null:
			await tap(back_room)
			back_ok = await _wait_until(func(): return find_label("房间清单") != null, 4000)
		log_line_extra("all_done", "page=%s button=%s back_to_list=%s" % [str(done_ready), str(back_room != null), str(back_ok)])
		if not back_ok:
			_fail("all done page dead end")
		else:
			_log("ok_all_done_back=true")
		if FileAccess.file_exists(progress_dir.path_join("progress.json")):
			DirAccess.remove_absolute(progress_dir.path_join("progress.json"))
	# 13) Home selection displays names, not ids (stub client; PC data name source checked in local test).
	if find_label("房间清单") != null:
		var stub := StubClient.new()
		capture._pairing = stub
		var one_host: Array[String] = ["localhost"]
		capture._pending_hosts = one_host
		var placeholder_qr := {"port": 48271, "cert_der_b64": "", "pc_id": "stub"}
		capture._pending_qr = placeholder_qr
		capture._pending_device = "stub-device"
		capture._fetch_homes_and_rooms("token")
		var selection_ready := await _wait_until(func(): return find_label("选择家庭") != null, 4000)
		var sel_text := _visible_text()
		var names_ok := selection_ready and "一号家庭" in sel_text and "二号家庭" in sel_text and "h1" not in sel_text and "h2" not in sel_text
		log_line_extra("home_selection", "ready=%s names_only=%s" % [str(selection_ready), str(names_ok)])
		check_safe("home_selection")
		await shot("16-home-selection.png", "home_selection")
		if not names_ok:
			_fail("home selection displays ids or misses names")
		else:
			_log("ok_home_selection_names=true")
	if errors.is_empty():
		_log("ok_walkthrough=true")
	finish()

func _run_room_list_drag_tests(orient: String) -> void:
	var scroll: ScrollContainer = capture._scroll
	if scroll == null:
		_fail(orient + ": no scroll container")
		return
	var bar := scroll.get_v_scroll_bar()
	var page := root_visible_size()
	_log(orient + "_scroll max=" + str(bar.max_value) + " page=" + str(bar.page) + " canvas=" + str(page))
	if bar.max_value <= bar.page + 1.0:
		_fail(orient + ": 15-room room list is not scrollable")
		return
	var results := []
	# drag from room name
	scroll.scroll_vertical = 0
	await _frames(2)
	var room_label := find_label("房间03")
	if room_label != null:
		var before := scroll.scroll_vertical
		await _drag_logical(room_label.get_global_rect().get_center(), Vector2(0, -100))
		results.append({"from": "room_name", "before": before, "after": scroll.scroll_vertical, "scanning": find_button("完成") != null})
	# drag from blank area
	scroll.scroll_vertical = 0
	await _frames(2)
	var blank := Vector2(page.x - 28.0, page.y * 0.55)
	var before_blank := scroll.scroll_vertical
	await _drag_logical(blank, Vector2(0, -100))
	results.append({"from": "blank", "before": before_blank, "after": scroll.scroll_vertical, "scanning": find_button("完成") != null})
	# drag from shoot button
	scroll.scroll_vertical = 0
	await _frames(2)
	var shoot := _find_onscreen_button("拍摄")
	if shoot != null:
		var before_shoot := scroll.scroll_vertical
		await _drag_logical(shoot.get_global_rect().get_center(), Vector2(0, -100))
		results.append({"from": "shoot_button", "before": before_shoot, "after": scroll.scroll_vertical, "scanning": find_button("完成") != null})
	_log(orient + "_drag=" + JSON.stringify(results))
	var all_scrolled := results.size() >= 3
	var no_shoot := true
	for row in results:
		if int(row.after) <= int(row.before):
			all_scrolled = false
		if bool(row.scanning):
			no_shoot = false
	if not all_scrolled:
		_fail(orient + ": drag from room name/blank/shoot did not scroll")
	else:
		_log("ok_" + orient + "_drag_scroll=true")
	if not no_shoot:
		_fail(orient + ": drag accidentally triggered shoot")
	else:
		_log("ok_" + orient + "_drag_no_shoot=true")

func check_entry_screen(stage: String) -> void:
	inspect(stage)
	check_safe(stage)
	check_label(find_label("房间采集"), 20, stage + "_title")
	check_label(find_label_contains("扫码并核对6位短码"), 15, stage + "_hint")
	check_button(find_button("扫码连接电脑"), stage + "_scan_button")
	if "手动粘贴" in _visible_text():
		_fail(stage + " still shows manual paste entry/text")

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
			_fail(stage + " code is not 6 digits")
	check_button(find_button("短码一致"), stage + "_confirm_button")
	check_button(find_button("返回"), stage + "_back_button")

# Private test IPC only. No codes in the report, console, or uploaded files.
func _comparison(name: String) -> void:
	var code := _code_text()
	if code.length() != 6 or not code.is_valid_int():
		_fail("comparison input missing")
		return
	var file := FileAccess.open(FIX.path_join(name + ".private"), FileAccess.WRITE)
	if not file:
		_fail("comparison channel unavailable")
		return
	file.store_string(code)
	file.close()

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

func _visible_text() -> String:
	var out := ""
	for node in capture.find_children("*", "Control", true, false):
		if node.is_visible_in_tree() and (node is Label or node is Button):
			out += str(node.text) + "\n"
	return out

func _client_debug() -> String:
	if not is_instance_valid(capture) or capture._client == null:
		return "client=null"
	var client = capture._pairing
	if not is_instance_valid(client):
		return "pairing=inactive"
	return "status=%d attempts=%d" % [int(client.last_status), int(client.last_attempts)]

func _scan_image(name: String) -> void:
	var path := ProjectSettings.globalize_path(FIX).path_join(name)
	if not FileAccess.file_exists(path):
		_fail("missing QR fixture " + name)
		return
	if capture._scanner == null:
		_fail("QRScannerBridge missing")
		return
	var result: String = str(capture._scanner.scan_image(path))
	_log("scan_image=%s result=%s at=%.1f" % [name, result, Time.get_unix_time_from_system()])
	if result != "ok":
		_fail("native scan_image failed: " + name)
	await _frames(2)

# 有效期只有 180 秒：临扫码前才向工作流要码。
func _scan_fresh(name: String, file: String) -> void:
	var fix := ProjectSettings.globalize_path(FIX)
	var path := fix.path_join(file)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var start := Time.get_ticks_msec()
	var requested := int(Time.get_unix_time_from_system() * 1000)
	var request := FileAccess.open(fix.path_join("need_" + name + ".tmp"), FileAccess.WRITE)
	request.store_string(str(requested))
	request.close()
	if DirAccess.rename_absolute(fix.path_join("need_" + name + ".tmp"), fix.path_join("need_" + name)) != OK:
		_fail("QR request unavailable")
		return
	_log("qr_requested=%s at_ms=%d" % [name, requested])
	var observed := [0]
	var arrived := func():
		if not FileAccess.file_exists(path):
			return false
		observed[0] = Time.get_ticks_msec() - start
		return true
	var supplied := await _wait_until(arrived, maxi(0, 90000 - (Time.get_ticks_msec() - start)))
	_log("qr_delivery=%s elapsed_ms=%d" % [name, observed[0] if supplied else Time.get_ticks_msec() - start])
	if not supplied or observed[0] > 90000:
		_fail("workflow did not provide " + file)
		return
	await _scan_image(file)

func _log_pc_result(name: String) -> void:
	_log("pc_result=%s status=%d at=%.1f" % [name, int(capture._pairing.last_status), Time.get_unix_time_from_system()])

func _tap_button(text: String) -> void:
	var button := find_button(text)
	if button == null:
		_fail("button missing: " + text)
		return
	await tap(button)

func _find_onscreen_button(text: String) -> Button:
	var canvas := Rect2(Vector2.ZERO, root_visible_size())
	for node in capture.find_children("*", "Button", true, false):
		if node is Button and node.text == text and node.is_visible_in_tree():
			if _rect_in_rect(node.get_global_rect(), canvas):
				return node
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

func root_visible_size() -> Vector2:
	return get_viewport().get_visible_rect().size

func _safe_bounds() -> Rect2:
	var canvas := root_visible_size()
	if not OS.has_feature("mobile"):
		return Rect2(Vector2.ZERO, canvas)
	var screen := Vector2(DisplayServer.screen_get_size())
	var safe := Rect2(DisplayServer.get_display_safe_area())
	if screen.x <= 0 or screen.y <= 0:
		return Rect2(Vector2.ZERO, canvas)
	var fx := canvas.x / screen.x
	var fy := canvas.y / screen.y
	var left := safe.position.x * fx
	var top := safe.position.y * fy
	var right := canvas.x - (safe.position.x + safe.size.x) * fx
	var bottom := canvas.y - (safe.position.y + safe.size.y) * fy
	return Rect2(left, top, canvas.x - left - right, canvas.y - top - bottom)

func _rect_in_rect(inner: Rect2, outer: Rect2) -> bool:
	return inner.position.x >= outer.position.x - 1.0 and inner.position.y >= outer.position.y - 1.0 and inner.end.x <= outer.end.x + 1.0 and inner.end.y <= outer.end.y + 1.0

func inspect(stage: String) -> void:
	var label_count := 0
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree():
			label_count += 1
			var font: Font = node.get_theme_font("font")
			_log("label." + stage + " rect=" + str(node.size) + " font=" + (font.get_class() if font != null else "null"))
	var button_count := 0
	for node in capture.find_children("*", "Button", true, false):
		if node is Button and node.is_visible_in_tree():
			button_count += 1
			_log("button." + stage + " rect=" + str(node.get_global_rect()) + " disabled=" + str(node.disabled))
	_log("counts_" + stage + "=labels:" + str(label_count) + ",buttons:" + str(button_count))
	if label_count == 0:
		_fail(stage + " has no visible labels")
	if button_count == 0:
		_fail(stage + " has no visible buttons")

func check_safe(stage: String) -> void:
	var canvas := root_visible_size()
	var bounds := _safe_bounds()
	var ok := true
	for node in capture.find_children("*", "Control", true, false):
		if node is Label or node is Button or node is PanelContainer or node is LineEdit or node is TextEdit:
			if not node.is_visible_in_tree():
				continue
			var r: Rect2 = _clipped_rect(node)
			if r.size.x <= 0 or r.size.y <= 0:
				continue
			if not _rect_in_rect(r, bounds):
				_fail(stage + " " + str(node.get_class()) + " outside safe area rect=" + str(r) + " safe=" + str(bounds))
				ok = false
	if ok:
		_log("safe_ok_" + stage + "=true")

func _clipped_rect(node: Control) -> Rect2:
	var r: Rect2 = node.get_global_rect()
	if is_instance_valid(capture._scroll):
		r = r.intersection(capture._scroll.get_global_rect())
	return r

func tap(control: Control) -> void:
	var pos := control.get_global_rect().get_center()
	pos = pos * Vector2(get_window().size) / root_visible_size()
	_log("tap at=" + str(pos) + " rect=" + str(control.get_global_rect()))
	for pressed in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = pos
		event.pressed = pressed
		Input.parse_input_event(event)
		await get_tree().process_frame

func _drag_logical(start_logical: Vector2, delta_logical: Vector2) -> void:
	var scale := Vector2(get_window().size) / root_visible_size()
	var start := start_logical * scale
	var delta := delta_logical * scale
	var down := InputEventScreenTouch.new()
	down.index = 0
	down.position = start
	down.pressed = true
	Input.parse_input_event(down)
	await _frames(2)
	for i in range(10):
		var move := InputEventScreenDrag.new()
		move.index = 0
		move.position = start + delta * float(i + 1) / 10.0
		move.relative = delta / 10.0
		Input.parse_input_event(move)
		await get_tree().process_frame
	var up := InputEventScreenTouch.new()
	up.index = 0
	up.position = start + delta
	up.pressed = false
	Input.parse_input_event(up)
	await _frames(2)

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
	var canvas := root_visible_size()
	var canvas_rect := Rect2(Vector2.ZERO, canvas)
	var sx := float(image.get_width()) / canvas.x
	var sy := float(image.get_height()) / canvas.y
	var label_index := 0
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree() and not node.text.is_empty():
			var r: Rect2 = _clipped_rect(node)
			if r.size.x < 8.0 or r.size.y < 8.0:
				continue
			var count := count_pixels(image, r, sx, sy, "dark")
			_log("text_pixels_" + stage + "_label" + str(label_index) + "=" + str(count))
			if count < 4:
				_fail(stage + " label text pixels missing")
			label_index += 1
	var button_index := 0
	for node in capture.find_children("*", "Button", true, false):
		if node is Button and node.is_visible_in_tree() and not node.text.is_empty():
			var r: Rect2 = _clipped_rect(node)
			if r.size.x < 8.0 or r.size.y < 8.0:
				continue
			var kind := "bright" if str(node.theme_type_variation) == "PrimaryButton" else "dark"
			var count := count_pixels(image, r.grow(-4.0), sx, sy, kind)
			_log("text_pixels_" + stage + "_button" + str(button_index) + "=" + str(count))
			if count < 4:
				_fail(stage + " button text pixels missing")
			button_index += 1
	var nonbg := 0
	var total := 0
	var step := 20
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
	for y in range(y0, y1, 4):
		for x in range(x0, x1, 4):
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
