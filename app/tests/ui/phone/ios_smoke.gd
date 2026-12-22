extends Node

const OUT := "user://ui-smoke"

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

var lines := PackedStringArray()
var errors: Array[String] = []
var capture: Control
var mode := "launch"
var _draw_seen := false

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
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
	_log("os=" + OS.get_name() + " mobile=" + str(OS.has_feature("mobile")))
	_log("window=" + str(get_window().size) + " visible=" + str(get_viewport().get_visible_rect().size) + " content_scale=" + str(get_window().content_scale_size) + " scale_factor=" + str(get_window().content_scale_factor))
	_log("screen=" + str(DisplayServer.screen_get_size()) + " safe=" + str(DisplayServer.get_display_safe_area()))
	if capture == null:
		_fail("Capture node missing")
		finish()
		return
	_log("capture_bridge=" + str(capture._bridge != null) + " capture_keychain=" + str(capture._keychain != null))
	for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge"]:
		_log("singleton_" + id + "=" + str(Engine.has_singleton(id)))
	if OS.has_feature("mobile"):
		for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge"]:
			if not Engine.has_singleton(id):
				_fail("native singleton missing: " + id)
		if capture._bridge == null:
			_fail("RoomPlanBridge not attached to capture UI")
		if capture._keychain == null:
			_fail("KeychainBridge not attached to capture UI")
	var font: Font = capture.theme.default_font if capture.theme != null else null
	var font_has_cjk := font != null and font.has_char("房".unicode_at(0))
	_log("font_class=" + (font.get_class() if font != null else "null") + " font_path=" + (font.resource_path if font is Resource else "") + " font_has_cjk=" + str(font_has_cjk))
	if not (font is FontFile):
		_fail("theme default font is not bundled FontFile")
	if not font_has_cjk:
		_fail("bundled font lacks CJK glyph")
	if int(ProjectSettings.get_setting("display/window/handheld/orientation")) != 1:
		_fail("handheld orientation is not portrait")
	var insets: Dictionary = capture._safe_insets()
	_log("safe_margins=" + str(insets))
	if int(insets.get("top", 0)) < 8 or int(insets.get("bottom", 0)) < 8:
		_fail("safe margins too small")
	if mode == "launch":
		var index := OS.get_environment("SMARTHOME_UI_LAUNCH_INDEX")
		if index.is_empty():
			index = "1"
		_log("launch_index=" + index)
		check_entry_screen()
		await shot("launch-" + index + ".png", "launch-" + index)
		if errors.is_empty():
			_log("cold_launch_ok=true")
		finish()
		return
	if mode == "unsupported":
		if not (capture._bridge is Object) or not (capture._sync is Node):
			_fail("native bridge missing")
			finish()
			return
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
		check_button(find_button("连接电脑"), "unsupported_connect_button")
		await shot("07-unsupported.png", "unsupported")
		if find_label_contains("没有激光雷达") != null:
			_log("ok_unsupported_message=true")
		finish()
		return
	# walkthrough mode
	if not (capture._bridge is Object) or not (capture._sync is Node):
		_fail("native bridge missing")
		finish()
		return
	check_entry_screen()
	await shot("01-entry.png", "entry")
	var home_button := find_button("连接电脑")
	if home_button == null:
		_fail("entry connect button missing")
		finish()
		return
	await tap(home_button)
	await _frames(3)
	inspect("setup")
	check_safe("setup")
	check_label(find_label("连接电脑"), 20, "setup_title")
	check_label(find_label_contains("在电脑端打开配对资料"), 15, "setup_hint")
	var pair_button := find_button("核对短码")
	check_button(pair_button, "setup_pair_button")
	var back_button := find_button("返回")
	check_button(back_button, "setup_back_button")
	var edits := capture.find_children("*", "LineEdit", true, false)
	if edits.is_empty() or edits[0].size.y < 40:
		_fail("host input missing or too small")
	await shot("02-setup.png", "setup")
	if pair_button != null:
		await tap(pair_button)
		await _frames(2)
		check_label(find_label_contains("配对资料或房间清单有误"), 15, "setup_invalid_message")
		await shot("02b-setup-invalid.png", "setup_invalid")
	if back_button != null:
		await tap(back_button)
		await _frames(3)
		check_entry_screen()
		await shot("03-entry-return.png", "entry_return")
	else:
		_fail("back button missing")
	# Real native bridge with camera permission revoked by the runner.
	capture.enter({"home_id": "smoke-home", "rooms": {"smoke-room": "测试房间"}}, capture._bridge, capture._sync)
	await _frames(3)
	var denied_cap: Dictionary = capture._bridge.check_capability()
	var denied_code := int(denied_cap.get("code", -1))
	_log("capability_code=" + str(denied_code))
	_log("capability_raw=" + str(denied_cap))
	if denied_code != 1002:
		_fail("expected denied camera code 1002, got " + str(denied_code))
	inspect("denied")
	check_safe("denied")
	check_label(find_label_contains("允许相机访问"), 15, "permission_denied_message")
	await shot("04-permission-denied.png", "permission_denied")
	if find_label_contains("允许相机访问") != null:
		_log("ok_permission_denied=true")
	# Fixture room list + capture entry: simulator has no LiDAR, so the list and
	# scanning screens are exercised through capture_flow's public enter() path.
	var fixture := FixtureBridge.new()
	capture.enter({"home_id": "smoke-home", "rooms": {"smoke-room": "客厅"}}, fixture, capture._sync)
	await _frames(3)
	inspect("room_list")
	check_safe("room_list")
	check_label(find_label("房间清单"), 20, "room_list_title")
	check_label(find_label_contains("已拍好 0 / 1 间"), 15, "room_list_progress")
	var shoot_button := find_button("拍摄")
	check_button(shoot_button, "room_list_shoot_button")
	await shot("05-room-list.png", "room_list")
	if shoot_button != null:
		_log("ok_room_list=true")
		await tap(shoot_button)
		await _frames(3)
		inspect("scanning")
		check_safe("scanning")
		check_label(find_label("客厅"), 20, "scanning_title")
		check_label(find_label_contains("房间轮廓已闭合"), 15, "scanning_status")
		check_button(find_button("完成"), "scanning_finish_button")
		check_button(find_button("暂停"), "scanning_pause_button")
		await shot("06-scanning.png", "scanning")
		if find_button("完成") != null:
			_log("ok_scanning_entry=true")
	if errors.is_empty():
		_log("ok_walkthrough=true")
	finish()

func check_entry_screen() -> void:
	inspect("entry")
	check_safe("entry")
	check_label(find_label("房间采集"), 20, "entry_title")
	check_label(find_label_contains("先连接电脑"), 15, "entry_hint")
	check_button(find_button("连接电脑"), "entry_connect_button")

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
	var path := ProjectSettings.globalize_path(OUT).path_join(name)
	var result := image.save_png(path)
	_log("shot=" + name + " size=" + str(image.get_size()) + " result=" + str(result))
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
			var count := count_pixels(image, r, sx, sy, "bright")
			_log("text_pixels_" + stage + "_button" + str(button_index) + "=" + str(count))
			if count < 12:
				_fail(stage + " button text pixels missing: " + node.text)
			button_index += 1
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
				if c.r < 0.45 and c.g < 0.45 and c.b < 0.45:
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
