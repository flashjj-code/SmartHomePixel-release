extends SceneTree

class FixtureBridge extends RefCounted:
	signal scan_stage_changed(room, code, walls, openings, closed)
	signal scan_interrupted(room, code)
	signal room_exported(room, json_path, mp4_path)
	signal capability_changed(code)
	var code := 0
	func check_capability() -> Dictionary:
		return {"supported": code == 0, "code": code}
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
	func get_secret(_service: String, _account: String) -> Dictionary:
		return {"ok": false, "value": "", "err_code": 2001}
	func set_secret(_service: String, _account: String, _value: String) -> int:
		return 0
	func delete_secret(_service: String, _account: String) -> int:
		return 0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.size = Vector2i(390, 844)
	change_scene_to_file("res://main.tscn")
	await scene_changed
	await process_frame
	await process_frame
	var errors: Array[String] = []
	var capture: Control = current_scene.get_node_or_null("Capture")
	if capture == null:
		errors.append("Capture 节点未挂载")
		finish(errors)
		return
	if current_scene.has_node("Controls"):
		errors.append("手机界面仍挂载了隐藏的 PC Controls")
	if int(ProjectSettings.get_setting("display/window/handheld/orientation")) != 1:
		errors.append("display/window/handheld/orientation 不是竖屏(1)")
	var font: Font = capture.theme.default_font if capture.theme else null
	if not (font is FontFile):
		errors.append("主题默认字体不是随包内置的 FontFile")
	if font == null or not font.has_char("房".unicode_at(0)):
		errors.append("内置字体缺少中文字形")
	# Force the same entry state as a device with plugin/keychain but no saved pairing.
	capture._bridge = FixtureBridge.new()
	capture._keychain = FixtureKeychain.new()
	capture._show_entry()
	await process_frame
	await process_frame
	check_label(find_label(capture, "房间采集"), 20, errors, "首屏标题")
	check_label(find_label_contains(capture, "先连接电脑"), 15, errors, "首屏说明")
	var home_button := find_button(capture, "连接电脑")
	check_button(home_button, errors, "首屏连接电脑按钮")
	var panel_nodes := capture.find_children("*", "PanelContainer", true, false)
	if panel_nodes.is_empty():
		errors.append("首屏缺少面板容器")
	else:
		var panel: Control = panel_nodes[0]
		if panel.get_global_rect().position.y < 8:
			errors.append("首屏面板未留出顶部安全边距")
	if home_button != null:
		await tap(home_button)
		await process_frame
		await process_frame
		check_label(find_label(capture, "连接电脑"), 20, errors, "连接页标题")
		check_label(find_label_contains(capture, "在电脑端打开配对资料"), 15, errors, "连接页说明")
		check_button(find_button(capture, "核对短码"), errors, "核对短码按钮")
		var edits := capture.find_children("*", "LineEdit", true, false)
		if edits.is_empty() or edits[0].size.y < 40:
			errors.append("电脑地址输入框不存在或过小")
		var back_button := find_button(capture, "返回")
		check_button(back_button, errors, "返回按钮")
		if back_button != null:
			await tap(back_button)
			await process_frame
			await process_frame
			if find_button(capture, "连接电脑") == null:
				errors.append("点击返回后没有回到首屏")
	var unsupported := FixtureBridge.new()
	unsupported.code = 1001
	capture.enter({"home_id": "ui", "rooms": {"living": "客厅"}}, unsupported, capture._client)
	await process_frame
	check_label(find_label_contains(capture, "没有激光雷达"), 15, errors, "不支持设备提示")
	var denied := FixtureBridge.new()
	denied.code = 1002
	capture.enter({"home_id": "ui", "rooms": {"living": "客厅"}}, denied, capture._client)
	await process_frame
	check_label(find_label_contains(capture, "允许相机访问"), 15, errors, "无相机权限提示")
	finish(errors)

func tap(control: Control) -> void:
	var pos := control.get_global_rect().get_center()
	pos = pos * Vector2(root.size) / root.get_visible_rect().size
	for pressed in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = pos
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func find_label(parent: Node, caption: String) -> Label:
	for node in parent.find_children("*", "Label", true, false):
		if node is Label and node.text == caption and node.is_visible_in_tree():
			return node
	return null

func find_label_contains(parent: Node, part: String) -> Label:
	for node in parent.find_children("*", "Label", true, false):
		if node is Label and part in node.text and node.is_visible_in_tree():
			return node
	return null

func find_button(parent: Node, caption: String) -> Button:
	for node in parent.find_children("*", "Button", true, false):
		if node is Button and node.text == caption and node.is_visible_in_tree():
			return node
	return null

func check_label(label: Label, font_size: int, errors: Array[String], what: String) -> void:
	if label == null:
		errors.append(what + " 缺失")
		return
	if label.size.x < 10 or label.size.y < float(font_size):
		errors.append("%s 尺寸异常 %s" % [what, str(label.size)])
	var font: Font = label.get_theme_font("font")
	if font == null or label.text.is_empty() or not font.has_char(label.text.unicode_at(0)):
		errors.append(what + " 字体缺字")

func check_button(button: Button, errors: Array[String], what: String) -> void:
	if button == null:
		errors.append(what + " 缺失")
		return
	if button.disabled:
		errors.append(what + " 被禁用")
	if button.size.x < 80 or button.size.y < 44:
		errors.append("%s 触摸区域过小 %s" % [what, str(button.size)])
	var font: Font = button.get_theme_font("font")
	if font == null or not font.has_char(button.text.unicode_at(0)):
		errors.append(what + " 字体缺字")

func finish(errors: Array[String]) -> void:
	if errors.is_empty():
		print("PASS: phone entry font/layout/touch checks")
		quit(0)
		return
	for item in errors:
		printerr("FAIL: " + item)
	quit(1)
