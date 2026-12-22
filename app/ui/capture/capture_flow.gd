extends Control

const State = preload("res://core/state/capture_session_state.gd")
const Schema = preload("res://core/schema/capture_package_schema.gd")
const Sync = preload("res://ui/capture/capture_sync.gd")
const Pair = preload("res://core/sync/lan_pairing.gd")
const Style = preload("res://ui/capture/capture_style.gd")
const Preview = preload("res://ui/capture/room_preview.gd")
const ROOT := "user://capture_queue"
const SETTINGS := "user://capture_connection.json"
const SERVICE := "smarthomepixel.sync"

var state := State.new()
var _bridge: Object
var _keychain: Object
var _bonjour: Object
var _scanner: Object
var _sync: Node
var _client := Sync.new()
var _content: VBoxContainer
var _margin: MarginContainer
var _status: Label
var _complete: Button
var _config := {}
var _notice := ""
var _busy := false
var _checking := false
var _setup_host: LineEdit
var _setup_payload: TextEdit
var _setup_error: Label
var _setup_host_text := ""
var _setup_payload_text := ""
var _peers := {}
var _pairing_mode := ""
var _pending_qr := {}
var _pending_wrap := {}
var _pending_payload_host := ""
var _pending_host := ""
var _pending_device := ""
var _pending_code := ""
var _manual_settings := {}

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Style.skin()
	resized.connect(_on_resized)
	add_child(_client)
	_sync = _client
	for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge", "QRScannerBridge"]:
		if not Engine.has_singleton(id):
			continue
		match id:
			"RoomPlanBridge": _bridge = Engine.get_singleton(id)
			"KeychainBridge": _keychain = Engine.get_singleton(id)
			"BonjourBridge": _bonjour = Engine.get_singleton(id)
			"QRScannerBridge": _scanner = Engine.get_singleton(id)
	if _bonjour:
		_bonjour.peer_found.connect(_peer_found)
		_bonjour.peer_lost.connect(func(id: String): _peers.erase(id))
		_bonjour.local_net_denied.connect(_local_net_denied)
		_bonjour.start_browse("_smarthome._tcp")
	if _scanner:
		_scanner.qr_scanned.connect(_on_qr_scanned)
		_scanner.qr_cancelled.connect(_on_qr_cancelled)
		_scanner.qr_denied.connect(_on_qr_denied)
		_scanner.qr_error.connect(_on_qr_error)
	var saved: Variant = null
	if FileAccess.file_exists(SETTINGS):
		saved = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS))
	if saved is Dictionary and _keychain and _restore(saved):
		enter(saved, _bridge, _client)
	else:
		_show_entry()

func enter(config: Dictionary, bridge: Object, sync: Node) -> void:
	if _bridge and _bridge != bridge:
		_disconnect_bridge()
	_bridge = bridge
	_sync = sync
	_config = config
	state = State.new()
	if not _bridge:
		_show_entry("此设备无法使用房间采集。")
		return
	_connect_bridge()
	var capability: Dictionary = _bridge.check_capability()
	match int(capability.get("code", 1001)):
		0:
			if state.open(ROOT, str(config.get("home_id", "")), config.get("rooms", {})):
				_render()
			else:
				_show_entry("无法读取房间清单或采集进度。")
		1002:
			_show_entry("请在系统设置中允许相机访问。")
		1006:
			_checking = true
			_show_entry("等待相机权限")
		_:
			_show_entry("此设备没有激光雷达，无法拍摄房间。")

func _connect_bridge() -> void:
	if not _bridge.scan_stage_changed.is_connected(_scan_stage):
		_bridge.scan_stage_changed.connect(_scan_stage)
		_bridge.scan_interrupted.connect(_scan_interrupted)
		_bridge.room_exported.connect(_room_exported)
		if _bridge.has_signal("capability_changed"):
			_bridge.capability_changed.connect(_capability_changed)

func _disconnect_bridge() -> void:
	if _bridge.scan_stage_changed.is_connected(_scan_stage):
		_bridge.scan_stage_changed.disconnect(_scan_stage)
		_bridge.scan_interrupted.disconnect(_scan_interrupted)
		_bridge.room_exported.disconnect(_room_exported)
		if _bridge.has_signal("capability_changed"):
			_bridge.capability_changed.disconnect(_capability_changed)

func _capability_changed(_code: int) -> void:
	if _checking:
		_checking = false
		enter(_config, _bridge, _sync)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and _checking:
		_checking = false
		enter(_config, _bridge, _sync)
	if what == NOTIFICATION_APPLICATION_PAUSED and state.stage == State.Stage.SCANNING:
		_pause()

func _on_resized() -> void:
	_apply_safe_margins()
	_update_input_heights()

func _landscape() -> bool:
	var rect := get_viewport_rect().size
	return rect.x > rect.y

func _safe_insets() -> Dictionary:
	var left := float(Style.EDGE)
	var top := float(Style.EDGE)
	var right := float(Style.EDGE)
	var bottom := float(Style.EDGE)
	if OS.has_feature("mobile"):
		var screen := DisplayServer.screen_get_size()
		var safe := DisplayServer.get_display_safe_area()
		var canvas := get_viewport_rect().size
		if screen.x > 0 and screen.y > 0 and canvas.x > 0 and canvas.y > 0:
			var fx := canvas.x / float(screen.x)
			var fy := canvas.y / float(screen.y)
			left += maxf(0.0, float(safe.position.x) * fx)
			top += maxf(0.0, float(safe.position.y) * fy)
			right += maxf(0.0, float(screen.x - (safe.position.x + safe.size.x)) * fx)
			bottom += maxf(0.0, float(screen.y - (safe.position.y + safe.size.y)) * fy)
	return {"left": int(round(left)), "top": int(round(top)), "right": int(round(right)), "bottom": int(round(bottom))}

func _apply_safe_margins() -> void:
	if not is_instance_valid(_margin):
		return
	var insets := _safe_insets()
	for side in insets:
		_margin.add_theme_constant_override("margin_" + side, int(insets[side]))

func _update_input_heights() -> void:
	if is_instance_valid(_setup_payload):
		_setup_payload.custom_minimum_size.y = 64.0 if _landscape() else 132.0

func _layout(title: String, message := "") -> void:
	for child in get_children():
		if child is Control:
			remove_child(child)
			child.queue_free()
	_margin = null
	_content = null
	_setup_host = null
	_setup_payload = null
	_setup_error = null
	var bg := ColorRect.new()
	bg.color = Style.STAGE
	add_child(bg)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	scroll.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	_margin = margin
	margin.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(margin)
	_apply_safe_margins()
	var panel := PanelContainer.new()
	margin.add_child(panel)
	_content = VBoxContainer.new()
	panel.add_child(_content)
	_label(title, 20)
	if not message.is_empty():
		_label(message)

func _label(value: String, font_size := 15, parent: Container = _content) -> Label:
	var label := Label.new()
	label.text = value
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label

func _button(value: String, action: Callable, primary := false, parent: Container = _content) -> Button:
	var button := Button.new()
	button.text = value
	button.custom_minimum_size = Vector2(0, 48)
	button.add_theme_font_size_override("font_size", 16)
	if primary:
		button.theme_type_variation = "PrimaryButton"
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _show_problem(title: String, message: String, primary_text: String, primary_action: Callable,
		show_scan := true, show_manual := true, back_action = null) -> void:
	_layout(title, message)
	if not primary_text.is_empty():
		_button(primary_text, primary_action, true)
	if show_scan:
		_button("重新扫码", _start_scan_flow)
	if show_manual:
		_button("手动粘贴配对资料", _show_setup)
	if back_action is Callable and back_action.is_valid():
		_button("返回", back_action)
	else:
		_button("返回", func(): _show_entry())

func _show_entry(message := "") -> void:
	_layout("房间采集", message)
	if _checking:
		_label("允许使用相机后，就可以开始拍摄房间。")
		_button("检查相机权限", func(): enter(_config, _bridge, _sync), true)
	elif _keychain and _bridge:
		if message.is_empty():
			_label("在电脑上点「配对手机」显示二维码，手机扫码并核对6位短码，就能看到房间清单并开始拍摄。")
		_button("扫码连接电脑", _start_scan_flow, true)
		_button("手动粘贴配对资料", _show_setup)
	elif message.is_empty():
		_label("此设备无法使用房间采集。")

func _start_scan_flow() -> void:
	_notice = ""
	if _scanner == null:
		_show_problem("无法使用扫码", "当前设备没有可用的扫码能力。\n请点「手动粘贴配对资料」继续，或返回重试。",
			"重新检查", _start_scan_flow, false, true)
		return
	var result: int = _scanner.start_scan()
	match result:
		0:
			_layout("扫码连接电脑", "请将电脑屏幕上「配对手机」显示的二维码放入取景框内。")
		1006:
			_show_permission_wait()
		1002:
			_show_camera_denied()
		1003:
			_show_scan_unavailable()
		_:
			_show_scan_unavailable()

func _show_permission_wait() -> void:
	_layout("需要相机权限", "请在系统弹窗中允许 SmartHomePixel 使用相机，然后会自动打开扫码。")
	_button("重新检查", _start_scan_flow, true)
	_button("手动粘贴配对资料", _show_setup)
	_button("返回", func(): _show_entry())

func _show_camera_denied() -> void:
	_layout("需要相机权限", "相机权限被拒绝，暂时不能扫码。\n请打开 iPhone 的「设置 > 隐私与安全性 > 相机」，找到 SmartHomePixel 并打开相机权限，然后返回这里点「重试扫码」。")
	_button("重试扫码", _start_scan_flow, true)
	_button("手动粘贴配对资料", _show_setup)
	_button("返回", func(): _show_entry())

func _show_scan_unavailable() -> void:
	_layout("相机扫码不可用", "当前设备无法启动相机扫码。\n可以点「手动粘贴配对资料」继续，或在真机上重试扫码。")
	_button("重试扫码", _start_scan_flow, true)
	_button("手动粘贴配对资料", _show_setup)
	_button("返回", func(): _show_entry())

func _show_qr_invalid() -> void:
	_show_problem("二维码无效", "二维码无效：没有读到有效的配对资料。\n请重新扫描电脑上「配对手机」页面显示的二维码，不要扫描其他二维码。",
		"重新扫码", _start_scan_flow, false, true)

func _show_qr_expired(back_action = null) -> void:
	_show_problem("二维码已过期", "二维码已过期或已使用，无法继续连接。\n请在电脑上重新点「配对手机」生成新的二维码，然后重新扫码。",
		"重新扫码", _start_scan_flow, false, true, back_action)

func _show_connect_problem(retry_action: Callable) -> void:
	_show_problem("连不上电脑", "连不上电脑。\n请确认手机和电脑连接同一个 Wi-Fi、电脑端「配对手机」页面保持开启，然后点「重试连接」。",
		"重试连接", retry_action, true, true)

func _show_no_host() -> void:
	_show_problem("还没有找到电脑", "还没有找到电脑。\n请确认手机和电脑连接同一个 Wi-Fi，并在 iPhone 的「设置 > 隐私与安全性 > 本地网络」中允许 SmartHomePixel 访问本地网络，然后点「重试查找」。",
		"重试查找", _retry_scan_host, true, true)

func _on_qr_cancelled() -> void:
	_show_entry()

func _on_qr_denied(_code: int) -> void:
	_show_camera_denied()

func _on_qr_error(code: int) -> void:
	if code == 1004:
		_show_qr_invalid()
	else:
		_show_scan_unavailable()

func _on_qr_scanned(payload: String) -> void:
	await _handle_scanned_payload(payload)

func _valid_qr(qr: Dictionary) -> bool:
	if int(qr.get("v", 0)) != 1:
		return false
	var pc_id := str(qr.get("pc_id", ""))
	if pc_id.is_empty() or pc_id.length() > 64:
		return false
	var port := int(qr.get("port", 0))
	if port < 1 or port > 65535:
		return false
	var cert := str(qr.get("cert_der_b64", ""))
	if cert.is_empty() or Pair.tls_options_from_qr(cert) == null:
		return false
	if Marshalls.base64_to_raw(str(qr.get("challenge", ""))).size() != 32:
		return false
	if str(qr.get("sid", "")).is_empty():
		return false
	return true

func _handle_scanned_payload(payload: String) -> void:
	var parsed: Variant = _parse_json(payload)
	if not parsed is Dictionary:
		_show_qr_invalid()
		return
	var qr: Variant = parsed
	var wrap := {}
	if parsed.get("qr") is Dictionary:
		wrap = parsed
		qr = parsed.qr
	if not qr is Dictionary or not _valid_qr(qr):
		_show_qr_invalid()
		return
	if not wrap.is_empty():
		var wrapped_rooms: Variant = wrap.get("rooms", {})
		if not wrapped_rooms is Dictionary:
			_show_qr_invalid()
			return
		var probe := State.new()
		if not probe.open(ROOT, str(wrap.get("home_id", "")), wrapped_rooms):
			_show_qr_invalid()
			return
	_pending_qr = qr
	_pending_wrap = wrap.duplicate(true)
	_pending_payload_host = str(wrap.get("host", "")).strip_edges().trim_suffix(".")
	await _connect_scanned_qr()

func _wait_for_host(qr: Dictionary) -> String:
	var host := _discovered_host(qr)
	var waited := 0
	while host.is_empty() and waited < 30:
		await get_tree().create_timer(0.1).timeout
		waited += 1
		host = _discovered_host(qr)
	return host

func _connect_scanned_qr() -> void:
	_layout("正在连接电脑", "已识别二维码，正在查找电脑…")
	var host := await _wait_for_host(_pending_qr)
	if host.is_empty() and not _pending_payload_host.is_empty():
		host = _pending_payload_host
	if host.is_empty():
		_show_no_host()
		return
	_pending_host = host
	_pending_device = "iphone-" + Crypto.new().generate_random_bytes(8).hex_encode()
	if not _client.configure(host, _pending_qr, _pending_device) or _client.pairing_code().is_empty():
		_show_qr_invalid()
		return
	_pending_code = _client.pairing_code()
	await _start_pairing_scan()

func _retry_scan_host() -> void:
	if _pending_qr.is_empty():
		_start_scan_flow()
		return
	await _connect_scanned_qr()

func _start_pairing_scan() -> void:
	_layout("正在连接电脑", "正在等待电脑确认…")
	var started := await _client.start_pairing()
	if not started:
		if _client.last_status == 403 or _client.last_error == "expired":
			_show_qr_expired()
		else:
			_show_connect_problem(_retry_scan_pairing)
		return
	_show_code_verify(_pending_code, "scan")

func _retry_scan_pairing() -> void:
	if _pending_host.is_empty() or _pending_qr.is_empty():
		_start_scan_flow()
		return
	_layout("正在连接电脑", "正在重试连接电脑…")
	var started := await _client.start_pairing()
	if not started:
		if _client.last_status == 403 or _client.last_error == "expired":
			_show_qr_expired()
		else:
			_show_connect_problem(_retry_scan_pairing)
		return
	_show_code_verify(_pending_code, "scan")

func _show_code_verify(code: String, mode: String) -> void:
	_pairing_mode = mode
	_pending_code = code
	_layout("核对电脑短码", "请确认电脑屏幕上显示的 6 位短码与下面完全一致：")
	var code_label := _label(code, 34)
	code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	code_label.add_theme_color_override("font_color", Style.ACCENT)
	_button("短码一致", _confirm_short_code, true)
	if mode == "scan":
		_button("重新扫码", _start_scan_flow)
		_button("返回", func(): _show_entry())
	else:
		_button("返回", _show_setup)

func _confirm_short_code() -> void:
	if _busy:
		return
	_busy = true
	_layout("正在连接电脑", "正在核对短码并连接电脑…")
	var result: Dictionary = await _client.pair(_pending_code)
	_busy = false
	if result.is_empty():
		if _client.last_status == 403:
			_show_problem("短码核对失败", "短码不一致或二维码已过期，连接被电脑拒绝。\n请重新扫码获取新的二维码，或重新粘贴配对资料后再试。",
				"重新扫码", _start_scan_flow, false, true)
		else:
			_show_problem("连不上电脑", "连接电脑时出错。\n请确认手机和电脑在同一个 Wi-Fi 且电脑端配对服务已开启，然后重试。",
				"重试", _confirm_short_code, true, true)
		return
	if _pairing_mode == "manual":
		var settings := _manual_settings.duplicate(true)
		_save_connection(settings, str(result.token))
	else:
		await _fetch_homes_and_rooms(str(result.token))

func _fetch_homes_and_rooms(token: String) -> void:
	_layout("正在读取房间清单", "已连接电脑，正在读取家庭和房间信息…")
	var homes: Dictionary = await _client.fetch_homes()
	if homes.is_empty():
		_show_problem("读取房间清单失败", "配对成功，但没读到电脑上的家庭信息。\n请确认电脑上已发布地图，然后点「重试读取」。",
			"重试读取", _fetch_homes_and_rooms.bind(token), true, true)
		return
	var wrap_home := str(_pending_wrap.get("home_id", ""))
	var wrap_rooms: Variant = _pending_wrap.get("rooms", {})
	if not wrap_home.is_empty() and wrap_rooms is Dictionary and not wrap_rooms.is_empty() and homes.has(wrap_home):
		var api_rooms: Dictionary = await _client.fetch_rooms(wrap_home)
		var chosen_rooms: Dictionary = api_rooms if not api_rooms.is_empty() else wrap_rooms
		var wrapped_settings := {"home_id": wrap_home, "rooms": wrap_rooms.duplicate(true), "host": _pending_host,
			"device": _pending_device, "qr": {"port": int(_pending_qr.port),
				"cert_der_b64": str(_pending_qr.cert_der_b64), "pc_id": str(_pending_qr.pc_id)}}
		wrapped_settings.rooms = chosen_rooms.duplicate(true)
		_save_connection(wrapped_settings, token)
		return
	var ids := homes.keys()
	if ids.size() == 1:
		await _fetch_rooms_for_home(str(ids[0]), token)
		return
	_layout("选择家庭", "电脑上有多个家庭，请选择要采集的家庭：")
	for id in ids:
		_button(str(id), _fetch_rooms_for_home.bind(str(id), token), true)
	_button("重新读取", _fetch_homes_and_rooms.bind(token))
	_button("返回", func(): _show_entry())

func _fetch_rooms_for_home(home_id: String, token: String) -> void:
	_layout("正在读取房间清单", "已连接电脑，正在读取房间清单…")
	var rooms: Dictionary = await _client.fetch_rooms(home_id)
	if rooms.is_empty():
		_show_problem("没有读到房间", "配对成功，但没有读到可采集的房间。\n请先在电脑上完成地图编辑并发布地图，然后点「重试读取」。",
			"重试读取", _fetch_rooms_for_home.bind(home_id, token), true, true)
		return
	var settings := {"home_id": home_id, "rooms": rooms, "host": _pending_host, "device": _pending_device,
		"qr": {"port": int(_pending_qr.port), "cert_der_b64": str(_pending_qr.cert_der_b64), "pc_id": str(_pending_qr.pc_id)}}
	_save_connection(settings, token)

func _save_connection(settings: Dictionary, token: String) -> void:
	var account := str(settings.get("device", ""))
	if _keychain == null or _keychain.set_secret(SERVICE, account, token) != 0:
		_show_problem("无法保存配对", "无法把配对信息保存到本机安全存储，请重试。",
			"重试保存", _save_connection.bind(settings, token), true, true)
		return
	var temporary := SETTINGS + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		_keychain.delete_secret(SERVICE, account)
		_show_problem("无法保存设置", "无法保存电脑连接设置，请检查存储空间后重试。",
			"重试保存", _save_connection.bind(settings, token), true, true)
		return
	file.store_string(JSON.stringify(settings))
	file.flush()
	var outcome := file.get_error()
	file.close()
	if outcome != OK or DirAccess.rename_absolute(temporary, SETTINGS) != OK:
		_keychain.delete_secret(SERVICE, account)
		_show_problem("无法保存设置", "无法保存电脑连接设置，请检查存储空间后重试。",
			"重试保存", _save_connection.bind(settings, token), true, true)
		return
	_notice = ""
	enter(settings, _bridge, _client)

func _show_setup() -> void:
	_layout("连接电脑", _notice)
	_label("备用方式：填写电脑地址并粘贴配对资料，再点「核对短码」。")
	_setup_host = LineEdit.new()
	_setup_host.placeholder_text = "电脑地址（扫码会自动发现，可留空）"
	_setup_host.custom_minimum_size.y = 48
	_setup_host.text = _setup_host_text
	_content.add_child(_setup_host)
	_setup_payload = TextEdit.new()
	_setup_payload.placeholder_text = "粘贴电脑配对资料和房间清单"
	_setup_payload.text = _setup_payload_text
	_content.add_child(_setup_payload)
	_setup_error = _label("", 14)
	_setup_error.add_theme_color_override("font_color", Style.ACCENT)
	_setup_error.visible = false
	_update_input_heights()
	_button("核对短码", _prepare_pairing, true)
	_button("返回", func(): _show_entry())

func _setup_message(message: String) -> void:
	if is_instance_valid(_setup_error):
		_setup_error.text = message
		_setup_error.visible = not message.is_empty()
	else:
		_notice = message
		_show_setup()

func _prepare_pairing() -> void:
	if _busy:
		return
	_setup_host_text = _setup_host.text.strip_edges() if is_instance_valid(_setup_host) else _setup_host_text
	_setup_payload_text = _setup_payload.text.strip_edges() if is_instance_valid(_setup_payload) else _setup_payload_text
	var host := _setup_host_text
	var text := _setup_payload_text
	if text.is_empty():
		_setup_message("请先粘贴电脑配对资料，再点「核对短码」。")
		return
	var data: Variant = _parse_json(text)
	if not data is Dictionary or not data.get("qr") is Dictionary or not data.get("rooms") is Dictionary or not data.get("home_id") is String:
		_setup_message("配对资料格式不对，请确认粘贴的是电脑端完整的配对资料。")
		return
	var qr: Dictionary = data.qr
	if not _valid_qr(qr):
		_setup_message("配对资料里的二维码信息无效或不完整，请重新获取电脑配对资料。")
		return
	var probe := State.new()
	if not probe.open(ROOT, str(data.get("home_id", "")), data.rooms):
		_setup_message("配对资料里的家庭或房间清单有误，请重新获取电脑配对资料。")
		return
	if host.is_empty():
		host = _discovered_host(qr)
		var waited := 0
		while host.is_empty() and waited < 20:
			await get_tree().create_timer(0.1).timeout
			host = _discovered_host(qr)
			waited += 1
	if host.is_empty():
		host = str(data.get("host", "")).strip_edges().trim_suffix(".")
	if host.is_empty():
		_setup_message("还没有找到电脑：请填写电脑地址，或确认手机和电脑在同一 Wi-Fi 并允许本地网络访问。")
		return
	var device := "iphone-" + Crypto.new().generate_random_bytes(8).hex_encode()
	if not _client.configure(host, qr, device) or _client.pairing_code().is_empty():
		_setup_message("电脑地址或配对资料有误，请检查后重试。")
		return
	_setup_message("")
	_notice = ""
	_pending_qr = qr
	_pending_host = host
	_pending_device = device
	_pending_code = _client.pairing_code()
	_manual_settings = {"home_id": str(data.home_id), "rooms": data.rooms, "host": host, "device": device,
		"qr": {"port": int(qr.port), "cert_der_b64": str(qr.cert_der_b64), "pc_id": str(qr.pc_id)}}
	_busy = true
	_layout("正在连接电脑", "正在连接电脑并开始配对…")
	var started := await _client.start_pairing()
	_busy = false
	if not started:
		if _client.last_status == 403 or _client.last_error == "expired":
			_show_problem("二维码已过期", "二维码已过期或已使用，无法继续连接。\n请在电脑上重新生成配对资料后再试。",
				"重新扫码", _start_scan_flow, false, false, _show_setup)
		else:
			_show_problem("连不上电脑", "连不上电脑。\n请确认电脑地址正确、手机和电脑连接同一个 Wi-Fi 且电脑端配对服务已开启，然后点「重试连接」。",
				"重试连接", _retry_manual_pairing, false, false, _show_setup)
		return
	_show_code_verify(_pending_code, "manual")

func _retry_manual_pairing() -> void:
	if _busy or _pending_host.is_empty():
		_show_setup()
		return
	_busy = true
	_layout("正在连接电脑", "正在重试连接电脑…")
	var started := await _client.start_pairing()
	_busy = false
	if not started:
		if _client.last_status == 403 or _client.last_error == "expired":
			_show_problem("二维码已过期", "二维码已过期或已使用，无法继续连接。\n请在电脑上重新生成配对资料后再试。",
				"重新扫码", _start_scan_flow, false, false, _show_setup)
		else:
			_show_problem("连不上电脑", "连不上电脑。\n请确认电脑地址正确、手机和电脑连接同一个 Wi-Fi 且电脑端配对服务已开启，然后点「重试连接」。",
				"重试连接", _retry_manual_pairing, false, false, _show_setup)
		return
	_show_code_verify(_pending_code, "manual")

func _parse_json(text: String) -> Variant:
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return null
	return parser.data

func _restore(saved: Dictionary) -> bool:
	var secret: Dictionary = _keychain.get_secret(SERVICE, str(saved.get("device", "")))
	return secret.get("ok", false) and _client.configure(str(saved.get("host", "")), saved.get("qr", {}),
		str(saved.get("device", ""))) and _client.restore_token(str(secret.get("value", "")))

func _peer_found(id: String, _name: String, host: String, port: int, txt: Dictionary) -> void:
	if port == 0 and txt.get("proto") == "https-tls" and _bonjour:
		_bonjour.resolve_peer(id)
	elif port > 0 and txt.get("proto") == "https-tls":
		_peers[id] = {"host": host.trim_suffix("."), "port": port, "txt": txt}

func _discovered_host(qr: Dictionary) -> String:
	var cert := Marshalls.base64_to_raw(str(qr.get("cert_der_b64", "")))
	var fingerprint := Pair.cert_fingerprint(cert).substr(0, 32)
	for peer in _peers.values():
		if peer.port == int(qr.get("port", 0)) and peer.txt.get("pc_id") == qr.get("pc_id") and peer.txt.get("cert_fp") == fingerprint:
			return peer.host
	return ""

func _local_net_denied(_code: int) -> void:
	_notice = "请在 iPhone 的「设置 > 隐私与安全性 > 本地网络」中允许 SmartHomePixel 访问本地网络，然后重试。"
	if state.stage == State.Stage.ROOM_LIST and not state.rooms.is_empty():
		_render()
	elif not _busy:
		_show_entry(_notice)

func _render() -> void:
	match state.stage:
		State.Stage.ROOM_LIST:
			_layout("房间清单", _notice)
			_label("已拍好 %d / %d 间" % [state.completed_count(), state.rooms.size()])
			for id in state.rooms:
				var row := HBoxContainer.new()
				_content.add_child(row)
				var progress := state.room_status(id)
				_label(state.rooms[id], 15, row)
				_label(progress, 12, row)
				if progress != "已拍好":
					_button("拍摄" if progress == "未拍" else "继续采集", _start.bind(id), true, row)
			if _keychain:
				_button("连接电脑", _show_setup)
		State.Stage.SCANNING:
			_layout(state.rooms[state.room_id])
			_status = _label("")
			_complete = _button("完成", _finish, true)
			_button("暂停", _pause)
			_refresh_scan()
		State.Stage.EXPORTING:
			_layout(state.rooms[state.room_id], "正在保存房间")
		State.Stage.UPLOADING:
			_layout(state.rooms[state.room_id], "正在上传到电脑")
		State.Stage.PREVIEW_CONFIRM:
			_layout(state.rooms[state.room_id], _notice)
			var preview := Preview.new()
			preview.custom_minimum_size.y = 180
			preview.walls = state.geometry.get("walls", [])
			_content.add_child(preview)
			_button("这个房间拍好了", _confirm, true)
			_button("补拍", _start.bind(state.room_id))
		State.Stage.ALL_DONE:
			_layout("全部拍好了，去电脑上核对")

func _start(id: String) -> void:
	if not state.start_room(id):
		_notice = "无法保存采集进度。"
		_render()
		return
	_notice = ""
	_render()
	if _bridge.start_room_scan(state.home_id, id, true) != 0:
		_scan_interrupted(id, 1003)

func _pause() -> void:
	state.interrupt()
	_bridge.pause_and_abort_room()
	_render()

func _scan_stage(id: String, _code: int, walls: int, openings: int, closed: bool) -> void:
	if id == state.room_id and state.stage == State.Stage.SCANNING:
		state.update_scan(walls, openings, closed)
		_refresh_scan()

func _refresh_scan() -> void:
	_complete.disabled = not state.closed
	if state.closed:
		_status.text = "房间轮廓已闭合，可以点击「完成」"
	elif state.walls < 2:
		_status.text = "正在识别墙面，请环绕房间慢慢走一圈"
	else:
		_status.text = "已识别 %d 面墙、%d 处门窗，请继续扫完剩余角落" % [state.walls, state.openings]

func _scan_interrupted(id: String, code: int) -> void:
	if id != state.room_id or state.stage not in [State.Stage.SCANNING, State.Stage.EXPORTING]:
		return
	_notice = "录像保存失败，请继续采集。" if code == 1005 else "拍摄已中断，请继续采集。"
	state.interrupt()
	_render()

func _finish() -> void:
	if not state.start_export():
		return
	_render()
	var result: Dictionary = _bridge.finish_room_scan()
	if result.get("code") != 0:
		_scan_interrupted(state.room_id, int(result.get("code", 1003)))

func _room_exported(id: String, json_path: String, video_path: String) -> void:
	if state.stage != State.Stage.EXPORTING or id != state.room_id:
		return
	var package := Schema.single_room(id, FileAccess.get_file_as_bytes(json_path), FileAccess.get_file_as_bytes(video_path))
	if package.is_empty() or not _archive(id, package.files):
		_scan_interrupted(id, 1005)
		return
	if not state.begin_upload(id, {}):
		return
	_render()
	var response: Dictionary = await _sync.upload(state.home_id, id, package)
	var preview: Variant = response.get("preview")
	if response.get("stored", false) and preview is Dictionary and not preview.is_empty():
		state.geometry = preview
		state.upload_succeeded()
	else:
		_notice = "上传失败，请检查电脑连接后继续采集。"
		state.interrupt()
	_render()

func _archive(id: String, files: Dictionary) -> bool:
	var directory := ProjectSettings.globalize_path(ROOT.path_join(state.home_id).path_join(id))
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	for name in files:
		var file := FileAccess.open(directory.path_join(name), FileAccess.WRITE)
		if file == null:
			return false
		file.store_buffer(files[name])
		file.flush()
		if file.get_error() != OK:
			return false
	return true

func _confirm() -> void:
	if not state.confirm_room():
		_notice = "无法保存采集进度。"
	elif state.all_done() and state.completed_count() > 1:
		_bridge.build_merged_structure(state.completed_ids())
	_render()
