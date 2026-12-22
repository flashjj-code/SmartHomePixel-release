extends Node

const OUT := "user://ui-smoke"
var lines := PackedStringArray()
var errors: Array[String] = []
var capture: Control

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_run.call_deferred()

func _log(message: String) -> void:
	lines.append(message)
	print("[ui-smoke] " + message)

func _fail(message: String) -> void:
	errors.append(message)

func _run() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var main := get_parent()
	capture = main.get_node_or_null("Capture") if main != null else null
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
	inspect("entry")
	check_label(find_label("房间采集"), 20, "entry_title")
	check_label(find_label_contains("先连接电脑"), 15, "entry_hint")
	var home_button := find_button("连接电脑")
	check_button(home_button, "entry_connect_button")
	await shot("01-entry.png")
	if home_button != null:
		await tap(home_button)
		await get_tree().process_frame
		await get_tree().process_frame
		inspect("setup")
		check_label(find_label("连接电脑"), 20, "setup_title")
		check_label(find_label_contains("在电脑端打开配对资料"), 15, "setup_hint")
		check_button(find_button("核对短码"), "setup_pair_button")
		var edits := capture.find_children("*", "LineEdit", true, false)
		if edits.is_empty() or edits[0].size.y < 40:
			_fail("host input missing or too small")
		await shot("02-setup.png")
		var back_button := find_button("返回")
		check_button(back_button, "setup_back_button")
		if back_button != null:
			await tap(back_button)
			await get_tree().process_frame
			await get_tree().process_frame
			if find_button("连接电脑") == null:
				_fail("back button did not return to entry")
	if capture._bridge is Object and capture._sync is Node:
		capture.enter({"home_id": "smoke-home", "rooms": {"smoke-room": "测试房间"}}, capture._bridge, capture._sync)
		await get_tree().process_frame
		await get_tree().process_frame
		var capability: Dictionary = capture._bridge.check_capability()
		_log("check_capability=" + str(capability))
		var code := int(capability.get("code", -1))
		inspect("capability")
		if code == 1001:
			check_label(find_label_contains("没有激光雷达"), 15, "unsupported_message")
			check_button(find_button("连接电脑"), "unsupported_connect_button")
		elif code == 0:
			check_button(find_button("拍摄"), "room_list_capture_button")
		else:
			_log("capability_note=code " + str(code))
		await shot("03-capability.png")
	else:
		_fail("native bridge missing for capability check")
	finish()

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

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		_fail("empty screenshot " + name)
		return
	var path := ProjectSettings.globalize_path(OUT).path_join(name)
	var result := image.save_png(path)
	_log("shot=" + name + " size=" + str(image.get_size()) + " result=" + str(result))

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
	_log("ok_" + what + "=true")

func check_button(button: Button, what: String) -> void:
	if button == null:
		_fail(what + " missing")
		return
	if button.disabled:
		_fail(what + " disabled")
	if button.size.x < 80 or button.size.y < 44:
		_fail(what + " touch area too small " + str(button.size))
	var font: Font = button.get_theme_font("font")
	if font == null or not font.has_char(button.text.unicode_at(0)):
		_fail(what + " font missing glyph")
	_log("ok_" + what + "=true")

func finish() -> void:
	var report := PackedStringArray()
	report.append_array(lines)
	if errors.is_empty():
		report.append("SMOKE_RESULT: PASS")
	else:
		for item in errors:
			report.append("ERROR: " + item)
		report.append("SMOKE_RESULT: FAIL")
	var base := ProjectSettings.globalize_path(OUT)
	var tmp := base.path_join("report.tmp")
	var text := "\n".join(report) + "\n"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()
		DirAccess.rename_absolute(tmp, base.path_join("report.txt"))
	print(text)
