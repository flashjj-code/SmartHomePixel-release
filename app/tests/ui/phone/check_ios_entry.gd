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
	if int(ProjectSettings.get_setting("display/window/handheld/orientation")) != 6:
		errors.append("display/window/handheld/orientation 不是竖横屏 Sensor(6)")
	var font: Font = capture.theme.default_font if capture.theme else null
	if not (font is FontFile):
		errors.append("主题默认字体不是随包内置的 FontFile")
	if font == null or not font.has_char("房".unicode_at(0)) or not font.resource_path.ends_with("NotoSansSC-Regular.otf"):
		errors.append("内置无衬线字体缺失或不是 NotoSansSC")
	if capture.theme.get_stylebox("normal", "LineEdit").bg_color != Color("#f7efe0"):
		errors.append("输入框主题令牌被破坏")
	capture._bridge = FixtureBridge.new()
	capture._keychain = FixtureKeychain.new()
	capture._show_entry()
	await process_frame
	await process_frame
	check_label(find_label(capture, "房间采集"), 20, errors, "首屏标题")
	check_label(find_label_contains(capture, "扫码并核对6位短码"), 15, errors, "首屏说明")
	check_button(find_button(capture, "扫码连接电脑"), errors, "扫码连接电脑主按钮")
	if has_visible_text(capture, "手动粘贴"):
		errors.append("首屏仍显示手动粘贴入口或文字")
	# Camera denied guide, no manual fallback button/text.
	capture._show_camera_denied()
	await process_frame
	await process_frame
	check_label(find_label_contains(capture, "设置 > 隐私与安全性 > 相机"), 15, errors, "相机拒绝指引")
	check_button(find_button(capture, "重试扫码"), errors, "相机拒绝重试")
	check_button(find_button(capture, "返回"), errors, "相机拒绝返回")
	if has_visible_text(capture, "手动粘贴"):
		errors.append("相机拒绝页仍有手动粘贴按钮或文字")
	var back := find_button(capture, "返回")
	if back != null:
		await tap(back)
		await process_frame
		await process_frame
		if find_button(capture, "扫码连接电脑") == null:
			errors.append("相机拒绝页返回后未回首屏")
	# Keychain failure page: error code, re-sign hint, continue without saving.
	capture._show_keychain_failure({"home_id": "ui", "rooms": {"living": "客厅"}, "host": "localhost",
		"hosts": ["localhost"], "device": "ui-device", "qr": {"port": 48271, "pc_id": "abc", "cert_der_b64": ""}}, "token", -34018)
	await process_frame
	await process_frame
	check_label(find_label_contains(capture, "-34018"), 15, errors, "钥匙串错误码")
	check_label(find_label_contains(capture, "重新签名"), 15, errors, "重新签名提示")
	check_button(find_button(capture, "本次先用，不保存"), errors, "钥匙串失败继续按钮")
	check_button(find_button(capture, "重试保存"), errors, "钥匙串重试按钮")
	if has_visible_text(capture, "手动粘贴"):
		errors.append("钥匙串失败页仍有手动粘贴文字")
	capture._show_camera_denied()
	await process_frame
	if has_visible_text(capture, "手动粘贴"):
		errors.append("错误页仍有手动粘贴文字")
	# Capability prompts.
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

func has_visible_text(parent: Node, part: String) -> bool:
	for node in parent.find_children("*", "Control", true, false):
		if node.is_visible_in_tree() and (node is Label or node is Button):
			if part in node.text:
				return true
	return false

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
	if button.size.x < 44 or button.size.y < 44:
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
		print("FAIL: " + item)
	quit(1)
