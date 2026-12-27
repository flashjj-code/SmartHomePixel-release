extends Control

signal return_to_control
var control_available := false
var diagnostics_only := false

const State = preload("res://core/state/capture_session_state.gd")
const Schema = preload("res://core/schema/capture_package_schema.gd")
const Sync = preload("res://ui/capture/capture_sync.gd")
const Pair = preload("res://core/sync/lan_pairing.gd")
const Style = preload("res://ui/capture/capture_style.gd")
const Preview = preload("res://ui/capture/room_preview.gd")
# 只读复用电脑端的轮廓判断，保证两边结论一致。
const PcReview = preload("res://ui/pc/capture_review_wizard.gd")
const ROOT := "user://capture_queue"
const SETTINGS := "user://capture_connection.json"
const SERVICE := "smarthomepixel.sync"

var state := State.new()
var _bridge: Object
var _keychain: Object
var _bonjour: Object
var _scanner: Object
var _sync: Node
var _client = Sync.new()
var _attempt_client: Node
var _attempt_callback: Callable
# 扫码配对单独用一个客户端，保存成功后才换成 _client。
var _pairing = _client
# 每次开始扫码、返回、进入清单都换号；旧号的结果丢弃。
var _flow := 0
var _content: VBoxContainer
var _margin: MarginContainer
var _scroll: ScrollContainer
var _status: Label
var _complete: Button
var _secondary: Button
var _hint := 0
var _scan_started_ms := 0
var _stuck := false
var _confirm_open := false
var _open_outline := false
var _export_wait := 0.0
var _held := {}
var _progress_label: Label
var _config := {}
var _notice := ""
var _local_net_notice := ""
var _connection_notice := ""
var _connection_failed := false
var _connection_checking := false
var _busy := false
var _checking := false
var _page := "entry"
var _scan_from_room_list := false
var _peers := {}
var _peer_resolve_error := 0
var _pending_qr := {}
var _pending_wrap := {}
var _pending_payload_host := ""
var _pending_hosts: Array[String] = []
var _pending_device := ""
var _pending_code := ""
var _drag_tracking := false
var _drag_active := false
var _drag_total := 0.0
const DRAG_THRESHOLD := 10.0
const STUCK_MS := 25000
const EXPORT_TIMEOUT := 120.0
# 序号与 RoomPlanBridge.swift 的 Hint 一致。
const HINTS := ["", "离墙太远了，请走近一点", "离墙太近了，请退后一点", "走得太快了，请放慢",
	"光线太暗，请开灯或拉开窗帘", "这里看不清特征，请对准墙角、门框或家具",
	"手机跟丢了位置，请回到刚扫过的墙角停一下；一直对不上就点「暂停」重拍", "相机画面停住了（可能是来电或别的应用在用相机）。画面恢复后接着扫；一直不恢复就点「暂停」重拍"]
const INTERRUPTIONS := {1005: "录像保存失败，请继续采集。", 1101: "手机太热了，已停止拍摄。凉一会儿再继续采集。",
	1102: "扫描范围超过上限，已停止。请只拍一个房间。", 1103: "手机跟丢了位置，拍摄已停止。请开灯后继续采集。",
	1104: "拍摄会话出错，已停止。请继续采集；反复出现请截图「诊断」页。", 1105: "没有认出墙，这次没保存。请开灯、离墙 1–3 米再拍。"}

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Style.skin()
	resized.connect(_on_resized)
	add_child(_client)
	_sync = _client
	_attempt_client = _client
	_attempt_callback = _on_attempt.bind(_client)
	_attempt_client.attempt.connect(_attempt_callback)
	if diagnostics_only:
		if Engine.has_singleton("RoomPlanBridge"):
			_bridge = Engine.get_singleton("RoomPlanBridge")
		_show_diagnostics()
		return
	for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge", "QRScannerBridge"]:
		if not Engine.has_singleton(id):
			continue
		match id:
			"RoomPlanBridge":
				if _bridge == null:
					_bridge = Engine.get_singleton(id)
			"KeychainBridge":
				if _keychain == null:
					_keychain = Engine.get_singleton(id)
			"BonjourBridge": _bonjour = Engine.get_singleton(id)
			"QRScannerBridge": _scanner = Engine.get_singleton(id)
	if _bonjour:
		_bonjour.peer_found.connect(_peer_found)
		_bonjour.peer_lost.connect(_peer_lost)
		_bonjour.peer_resolve_failed.connect(_peer_resolve_failed)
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
		_check_saved_connection.call_deferred()
	else:
		_show_entry()

func _peer_lost(id: String) -> void:
	_peers.erase(id)

func can_return_to_control() -> bool:
	return _page in ["entry", "room_list", "all_done"] and not (
		_busy or _checking or _connection_checking or _confirm_open)

func _add_control_return() -> void:
	if control_available and can_return_to_control():
		_button("控制", func(): return_to_control.emit())

func _exit_tree() -> void:
	_next_flow()
	_checking = false
	if _bridge:
		_disconnect_bridge()
	if _scanner:
		var callbacks := { "qr_scanned": _on_qr_scanned, "qr_cancelled": _on_qr_cancelled,
			"qr_denied": _on_qr_denied, "qr_error": _on_qr_error }
		for event in callbacks:
			if _scanner.has_signal(event) and _scanner.is_connected(event, callbacks[event]):
				_scanner.disconnect(event, callbacks[event])
		if _page == "scan_camera" and _scanner.has_method("stop_scan"):
			_scanner.stop_scan()
	if _bonjour:
		_bonjour.peer_found.disconnect(_peer_found)
		_bonjour.peer_lost.disconnect(_peer_lost)
		_bonjour.peer_resolve_failed.disconnect(_peer_resolve_failed)
		_bonjour.local_net_denied.disconnect(_local_net_denied)
		_bonjour.stop_browse()
	if _bridge and state.stage in [State.Stage.SCANNING, State.Stage.EXPORTING]:
		_bridge.pause_and_abort_room()
	if is_instance_valid(_attempt_client) and _attempt_client.is_connected("attempt", _attempt_callback):
		_attempt_client.disconnect("attempt", _attempt_callback)

func _input(event: InputEvent) -> void:
	if not is_instance_valid(_scroll):
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if _scrollable_now():
				_drag_tracking = true
				_drag_active = false
				_drag_total = 0.0
			else:
				_drag_tracking = false
				_drag_active = false
		elif _drag_tracking:
			_drag_tracking = false
			if _drag_active:
				_drag_active = false
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and _drag_tracking:
		var delta: Vector2 = event.relative
		_drag_total += delta.length()
		if not _drag_active and _drag_total > DRAG_THRESHOLD:
			_drag_active = true
		if _drag_active:
			_scroll.scroll_vertical = int(round(_scroll.scroll_vertical - delta.y))
			get_viewport().set_input_as_handled()

func _scrollable_now() -> bool:
	if not is_instance_valid(_scroll):
		return false
	var bar := _scroll.get_v_scroll_bar()
	return bar != null and bar.max_value > bar.page + 1.0

func _on_attempt(_address: String, index: int, total: int, client: Object) -> void:
	if client == _pairing and is_instance_valid(_progress_label):
		_progress_label.text = "正在尝试连接电脑（%d/%d）…" % [index, total]

func _next_flow() -> void:
	_flow += 1
	_busy = false

func enter(config: Dictionary, bridge: Object, sync: Node) -> void:
	_next_flow()
	if _bridge and _bridge != bridge:
		_disconnect_bridge()
	_bridge = bridge
	_sync = sync
	_config = config
	_scan_from_room_list = false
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
		if _bridge.has_signal("overlay_action"):
			_bridge.overlay_action.connect(_overlay_action)
		if _bridge.has_signal("scan_hint"):
			_bridge.scan_hint.connect(_scan_hint)

func _disconnect_bridge() -> void:
	if _bridge.scan_stage_changed.is_connected(_scan_stage):
		_bridge.scan_stage_changed.disconnect(_scan_stage)
		_bridge.scan_interrupted.disconnect(_scan_interrupted)
		_bridge.room_exported.disconnect(_room_exported)
		if _bridge.has_signal("capability_changed"):
			_bridge.capability_changed.disconnect(_capability_changed)
		if _bridge.has_signal("overlay_action"):
			_bridge.overlay_action.disconnect(_overlay_action)
		if _bridge.has_signal("scan_hint"):
			_bridge.scan_hint.disconnect(_scan_hint)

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
		_notice = "切到后台，拍摄已中断，请继续采集。"
		_render()

func _on_resized() -> void:
	_apply_safe_margins()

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

func _layout(title: String, message := "") -> void:
	for child in get_children():
		if child is Control:
			remove_child(child)
			child.queue_free()
	_margin = null
	_content = null
	_scroll = null
	_progress_label = null
	var bg := ColorRect.new()
	bg.color = Style.STAGE
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	_margin = margin
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)
	margin.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_apply_safe_margins()
	var scroll := ScrollContainer.new()
	_scroll = scroll
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(scroll)
	scroll.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(panel)
	_content = VBoxContainer.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(_content)
	_label(title, 20)
	if not message.is_empty():
		_label(message)

func _label(value: String, font_size := 15, parent: Container = _content) -> Label:
	var label := Label.new()
	label.text = value
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label

func _button(value: String, action: Callable, primary := false, parent: Container = _content) -> Button:
	var button := Button.new()
	button.text = value
	button.custom_minimum_size = Vector2(0, 48)
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 16)
	if primary:
		button.theme_type_variation = "PrimaryButton"
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _scroll_top() -> void:
	if is_instance_valid(_scroll):
		_scroll.scroll_vertical = 0

func _show_connecting(message: String) -> void:
	_layout("正在连接电脑", message)
	_progress_label = _label("正在尝试连接电脑…", 13)
	_button("取消", _back_to_source)
	_page = "connecting"

func _back_to_source() -> void:
	_next_flow()
	if _scan_from_room_list and not state.rooms.is_empty():
		if state.stage != State.Stage.ROOM_LIST:
			state.stage = State.Stage.ROOM_LIST
		_render()
	else:
		_show_entry()

func _show_problem(title: String, message: String, primary_text: String, primary_action: Callable,
		show_scan := true, back_action = null) -> void:
	var full := message
	if not _local_net_notice.is_empty() and not full.contains(_local_net_notice):
		full += "\n" + _local_net_notice
	_layout(title, full)
	_page = "problem"
	if not primary_text.is_empty():
		_button(primary_text, primary_action, true)
	if show_scan:
		_button("重新扫码", _restart_scan)
	if back_action is Callable and back_action.is_valid():
		_button("返回", back_action)
	else:
		_button("返回", _back_to_source)

func _restart_scan() -> void:
	_start_scan_flow(_scan_from_room_list)

func _show_entry(message := "") -> void:
	var text := message if not message.is_empty() else _local_net_notice
	_layout("房间采集", text)
	_page = "entry"
	if _checking:
		_label("允许使用相机后，就可以开始拍摄房间。")
		_button("检查相机权限", func(): enter(_config, _bridge, _sync), true)
	elif _keychain and _bridge:
		if text.is_empty():
			_label("在电脑上点「配对手机」显示二维码，手机扫码并核对6位短码，就能看到房间清单并开始拍摄。")
		_button("扫码连接电脑", func(): _start_scan_flow(false), true)
	elif text.is_empty():
		_label("此设备无法使用房间采集。")
	_add_control_return()

func _start_scan_flow(from_room_list := false) -> void:
	_scan_from_room_list = from_room_list
	_notice = ""
	_progress_label = null
	_next_flow()
	_pairing = Sync.new()
	add_child(_pairing)
	_pairing.attempt.connect(_on_attempt.bind(_pairing))
	if _scanner == null:
		_show_problem("无法使用扫码", "当前设备没有可用的扫码能力，请返回后重试。",
			"重新检查", _restart_scan, false)
		return
	var result: int = int(_scanner.start_scan())
	match result:
		0:
			_page = "scan_camera"
			_layout("扫码连接电脑", "请将电脑屏幕上「配对手机」显示的二维码放入取景框内。")
		1006:
			_show_permission_wait()
		1002:
			_show_camera_denied()
		1003:
			_show_scan_unavailable()
		1005:
			_show_camera_failed()
		_:
			_show_scan_unavailable()

func _show_permission_wait() -> void:
	_layout("需要相机权限", "请在系统弹窗中允许 SmartHomePixel 使用相机，然后会自动打开扫码。")
	_page = "problem"
	_button("重新检查", _restart_scan, true)
	_button("返回", _back_to_source)

func _show_camera_denied() -> void:
	_show_problem("需要相机权限", "相机权限被拒绝，暂时不能扫码。\n请打开 iPhone 的「设置 > 隐私与安全性 > 相机」，找到 SmartHomePixel 并打开相机权限，然后返回这里点「重试扫码」。",
		"重试扫码", _restart_scan, false)

func _show_scan_unavailable() -> void:
	_show_problem("相机扫码不可用", "当前设备无法启动相机扫码，请返回后重试。",
		"重试扫码", _restart_scan, false)

func _show_camera_failed() -> void:
	_show_problem("相机启动失败", "相机启动失败，可能被其他应用占用或暂时不可用。\n请关闭占用相机的应用后点「重试扫码」。",
		"重试扫码", _restart_scan, false)

func _show_qr_invalid() -> void:
	_show_problem("二维码无效", "二维码无效：没有读到有效的配对资料。\n请重新扫描电脑上「配对手机」页面显示的二维码，不要扫描其他二维码。",
		"重新扫码", _restart_scan, false)

func _show_qr_expired() -> void:
	_show_problem("二维码已过期", "二维码已过期或已使用，无法继续连接。\n请在电脑上重新点「配对手机」生成新的二维码，然后重新扫码。",
		"重新扫码", _restart_scan, false)

func _show_pair_again() -> void:
	_show_problem("需要重新生成二维码", "电脑没有接受这个二维码，它可能已经使用过或正在配对中。\n请在电脑上重新点「配对手机」生成新的二维码，然后重新扫码。",
		"重新扫码", _restart_scan, false)

func _show_connect_problem(retry_action: Callable) -> void:
	_show_problem("连不上电脑", "连不上电脑。\n请确认手机和电脑连接同一个 Wi-Fi、电脑端「配对手机」页面保持开启，然后点「重试连接」。",
		"重试连接", retry_action, true)

func _show_no_host() -> void:
	var message := "还没有找到电脑。\n请确认手机和电脑连接同一个 Wi-Fi，并在 iPhone 的「设置 > 隐私与安全性 > 本地网络」中允许 SmartHomePixel 访问本地网络，然后点「重试查找」。"
	if _peer_resolve_error != 0:
		message = "找到了电脑，但解析电脑地址失败（错误码 %d）。\n请确认手机和电脑连接同一个 Wi-Fi，并在 iPhone 的「设置 > 隐私与安全性 > 本地网络」中允许 SmartHomePixel 访问本地网络，然后点「重试查找」。" % _peer_resolve_error
	_show_problem("还没有找到电脑", message, "重试查找", _retry_scan_host, true)

func _on_qr_cancelled() -> void:
	_back_to_source()

func _on_qr_denied(_code: int) -> void:
	_show_camera_denied()

func _on_qr_error(code: int) -> void:
	if code == 1004:
		_show_qr_invalid()
	elif code == 1005:
		_show_camera_failed()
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
	if cert.is_empty() or Pair.tls_options_from_qr(cert, "localhost") == null:
		return false
	if Marshalls.base64_to_raw(str(qr.get("challenge", ""))).size() != 32:
		return false
	if str(qr.get("sid", "")).is_empty():
		return false
	return true

func _valid_wrapped_roster(home_id: String, rooms: Dictionary) -> bool:
	if home_id.is_empty() or rooms.is_empty():
		return false
	for id in rooms:
		if not (id is String) or str(id).is_empty():
			return false
		if not (rooms[id] is String) or str(rooms[id]).strip_edges().is_empty():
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
	_pending_wrap = {}
	_pending_payload_host = ""
	if not wrap.is_empty():
		var home_id := str(wrap.get("home_id", "")).strip_edges()
		var wrapped_rooms: Variant = wrap.get("rooms", {})
		if not wrapped_rooms is Dictionary or not _valid_wrapped_roster(home_id, wrapped_rooms):
			_show_qr_invalid()
			return
		_pending_wrap = wrap.duplicate(true)
		_pending_payload_host = str(wrap.get("host", "")).strip_edges().trim_suffix(".")
	_pending_qr = qr
	await _connect_scanned_qr()

func _wait_for_discovery(qr: Dictionary) -> String:
	var host := _discovered_host(qr)
	var waited := 0
	while host.is_empty() and waited < 30:
		await get_tree().create_timer(0.1).timeout
		waited += 1
		host = _discovered_host(qr)
	return host

func _connect_scanned_qr() -> void:
	_notice = ""
	var flow := _flow
	_show_connecting("已识别二维码，正在查找电脑…")
	var discovered := _discovered_host(_pending_qr)
	if discovered.is_empty() and _pending_payload_host.is_empty():
		discovered = await _wait_for_discovery(_pending_qr)
		if flow != _flow:
			return
	var hosts: Array[String] = []
	if not discovered.is_empty():
		hosts.append(discovered)
	if not _pending_payload_host.is_empty() and not hosts.has(_pending_payload_host):
		hosts.append(_pending_payload_host)
	if hosts.is_empty():
		_show_no_host()
		return
	_pending_hosts = hosts
	_pending_device = "iphone-" + Crypto.new().generate_random_bytes(8).hex_encode()
	if not _pairing.configure_hosts(hosts, _pending_qr, _pending_device) or _pairing.pairing_code().is_empty():
		_show_qr_invalid()
		return
	_pending_code = _pairing.pairing_code()
	await _start_pairing_scan()

func _restart_discovery() -> void:
	_peers.clear()
	_peer_resolve_error = 0
	if _bonjour:
		_bonjour.stop_browse()
		_bonjour.start_browse("_smarthome._tcp")

func _retry_scan_host() -> void:
	if _pending_qr.is_empty():
		_restart_scan()
		return
	_restart_discovery()
	await _connect_scanned_qr()

func _start_pairing_scan() -> void:
	_show_connecting("正在等待电脑确认…")
	var flow := _flow
	var started: bool = await _pairing.start_pairing()
	if flow != _flow:
		return
	if not started:
		_handle_pair_start_error(_retry_scan_pairing)
		return
	_show_code_verify(_pending_code)

func _retry_scan_pairing() -> void:
	if _pending_qr.is_empty() or _pending_hosts.is_empty():
		_restart_scan()
		return
	_pairing.reset_endpoints()
	_show_connecting("正在重试连接电脑…")
	var flow := _flow
	var started: bool = await _pairing.start_pairing()
	if flow != _flow:
		return
	if not started:
		_handle_pair_start_error(_retry_scan_pairing)
		return
	_show_code_verify(_pending_code)

func _handle_pair_start_error(retry_action: Callable) -> void:
	if _pairing.last_status == 400 or _pairing.last_error == "pair_started":
		_show_pair_again()
	elif _pairing.last_status == 403 or _pairing.last_error == "expired":
		_show_qr_expired()
	else:
		_show_connect_problem(retry_action)

func _show_code_verify(code: String) -> void:
	_pending_code = code
	var message := "请确认电脑屏幕上显示的 6 位短码与下面完全一致："
	if not _notice.is_empty():
		message += "\n\n" + _notice
	_layout("核对电脑短码", message)
	_page = "code"
	var code_label := _label(code, 34)
	code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	code_label.add_theme_color_override("font_color", Style.ACCENT)
	_button("短码一致", _confirm_short_code, true)
	_button("重新扫码", _restart_scan)
	_button("返回", _back_to_source)

func _confirm_short_code() -> void:
	if _busy:
		return
	_busy = true
	_show_connecting("正在核对短码并连接电脑…")
	var flow := _flow
	var result: Dictionary = await _pairing.pair(_pending_code)
	if flow != _flow:
		return
	_busy = false
	if result.is_empty():
		var error: String = str(_pairing.last_error)
		if _pairing.last_status == 403:
			_show_problem("短码核对失败", "短码不一致，或二维码已过期/已使用，连接被电脑拒绝。\n请重新扫码获取新的二维码；如果电脑上的二维码还在，请在电脑上重新点「配对手机」生成新的二维码。",
				"重新扫码", _restart_scan, false)
		elif _pairing.last_status == 400:
			_show_pair_again()
		elif _pairing.last_status == 503:
			_show_problem("电脑无法保存配对", "电脑端没能保存配对信息（%s）。\n请检查电脑端后重新点「配对手机」生成二维码，再重新扫码。" % error,
				"重新扫码", _restart_scan, false)
		else:
			_show_problem("连不上电脑", "连接电脑时出错。\n请确认手机和电脑在同一个 Wi-Fi 且电脑端配对服务已开启，然后重试。",
				"重试", _confirm_short_code, true)
		return
	var token := str(result.token)
	if not _pending_wrap.is_empty():
		var home_id := str(_pending_wrap.get("home_id", ""))
		var rooms: Variant = _pending_wrap.get("rooms", {})
		if home_id.is_empty() or not rooms is Dictionary or rooms.is_empty():
			_show_qr_invalid()
			return
		var settings := {"home_id": home_id, "rooms": rooms.duplicate(true),
			"host": _pending_hosts[0] if not _pending_hosts.is_empty() else "",
			"hosts": _pending_hosts.duplicate(), "device": _pending_device,
			"qr": {"port": int(_pending_qr.port), "cert_der_b64": str(_pending_qr.cert_der_b64), "pc_id": str(_pending_qr.pc_id)}}
		_save_connection(settings, token)
		return
	await _fetch_homes_and_rooms(token)

func _fetch_homes_and_rooms(token: String) -> void:
	_show_connecting("已连接电脑，正在读取家庭信息…")
	var flow := _flow
	var homes: Dictionary = await _pairing.fetch_homes()
	if flow != _flow:
		return
	if homes.is_empty():
		_show_problem("读取家庭信息失败", "配对成功，但没读到电脑上的家庭信息。\n请确认电脑已开机且在同一 Wi-Fi，然后点「重试读取」。",
			"重试读取", _fetch_homes_and_rooms.bind(token), true)
		return
	var ids := homes.keys()
	if ids.size() == 1:
		await _fetch_rooms_for_home(str(ids[0]), token)
		return
	_layout("正在读取家庭信息", "电脑上有多个家庭，正在读取家庭名称…")
	_button("取消", _back_to_source)
	_page = "loading"
	var names := {}
	for id in ids:
		var meta: Dictionary = await _pairing.fetch_home_meta(str(id))
		if flow != _flow:
			return
		names[str(id)] = str(meta.get("name", "")).strip_edges()
	_layout("选择家庭", "电脑上有多个家庭，请选择要采集的家庭：")
	_page = "select_home"
	for id in ids:
		var label := str(names.get(str(id), ""))
		if label.is_empty():
			label = "未命名家庭"
		_button(label, _fetch_rooms_for_home.bind(str(id), token), true)
	_button("重新读取", _fetch_homes_and_rooms.bind(token))
	_button("返回", _back_to_source)

func _fetch_rooms_for_home(home_id: String, token: String) -> void:
	_show_connecting("已连接电脑，正在读取房间清单…")
	var flow := _flow
	var rooms: Dictionary = await _pairing.fetch_rooms(home_id)
	if flow != _flow:
		return
	if rooms.is_empty():
		_show_problem("没有读到房间", "配对成功，但没有读到可采集的房间。\n请先在电脑上完成地图编辑并发布地图，然后点「重试读取」。",
			"重试读取", _fetch_rooms_for_home.bind(home_id, token), true)
		return
	var settings := {"home_id": home_id, "rooms": rooms,
		"host": _pending_hosts[0] if not _pending_hosts.is_empty() else "",
		"hosts": _pending_hosts.duplicate(), "device": _pending_device,
		"qr": {"port": int(_pending_qr.port), "cert_der_b64": str(_pending_qr.cert_der_b64), "pc_id": str(_pending_qr.pc_id)}}
	_save_connection(settings, token)

func _write_settings(settings: Dictionary) -> bool:
	var temporary := SETTINGS + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(settings))
	file.flush()
	var outcome := file.get_error()
	file.close()
	return outcome == OK and DirAccess.rename_absolute(temporary, SETTINGS) == OK

func _show_keychain_failure(settings: Dictionary, token: String, code: int) -> void:
	_layout("无法保存配对信息", "配对已经成功，但无法把配对信息保存到系统钥匙串（错误码 %d）。\n可以点「本次先用，不保存」继续使用当前配对，但下次打开应用需要重新扫码配对。\n如果这是重新签名的安装包或刚重装应用，系统可能暂时拒绝访问钥匙串，请确认安装包签名有效（重新签名安装）后重试，或重启手机后再试。" % code)
	_page = "keychain_failure"
	_button("本次先用，不保存", func(): _continue_without_keychain(settings), true)
	_button("重试保存", _save_connection.bind(settings, token))
	_button("重新扫码", _restart_scan)
	_button("返回", _back_to_source)

func _continue_without_keychain(settings: Dictionary) -> void:
	_notice = ""
	_local_net_notice = ""
	_connection_notice = ""
	_connection_failed = false
	_use_paired(settings)

func _use_paired(settings: Dictionary) -> void:
	_client = _pairing
	_connection_checking = false
	enter(settings, _bridge, _client)

func _save_connection(settings: Dictionary, token: String) -> void:
	var account := str(settings.get("device", ""))
	var code := -34018
	if _keychain != null:
		code = int(_keychain.set_secret(SERVICE, account, token))
	if code != 0:
		_show_keychain_failure(settings, token, code)
		return
	if not _write_settings(settings):
		if _keychain != null:
			_keychain.delete_secret(SERVICE, account)
		_show_problem("无法保存设置", "无法保存电脑连接设置，请检查存储空间后重试。",
			"重试保存", _save_connection.bind(settings, token), false)
		return
	_notice = ""
	_local_net_notice = ""
	_connection_notice = ""
	_connection_failed = false
	_use_paired(settings)

func _parse_json(text: String) -> Variant:
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return null
	return parser.data

func _restore(saved: Dictionary) -> bool:
	var hosts: Array[String] = []
	if saved.get("hosts") is Array:
		for host in saved.hosts:
			hosts.append(str(host))
	elif not str(saved.get("host", "")).is_empty():
		hosts.append(str(saved.host))
	var secret: Dictionary = _keychain.get_secret(SERVICE, str(saved.get("device", "")))
	return secret.get("ok", false) and _client.configure_hosts(hosts, saved.get("qr", {}),
		str(saved.get("device", ""))) and _client.restore_token(str(secret.get("value", "")))

func _check_saved_connection() -> void:
	if _client._token.size() != 32 or state.stage != State.Stage.ROOM_LIST:
		return
	_connection_checking = true
	var client = _client
	var ok: bool = await client.check_connection()
	if client != _client:
		return
	_connection_checking = false
	_connection_failed = not ok
	_connection_notice = "" if ok else "暂时没连上电脑：请确认电脑已开机、与手机连接同一个 Wi-Fi，然后点「重试连接」。"
	if _page == "room_list":
		_render()

func _retry_saved_connection() -> void:
	if _connection_checking:
		return
	_connection_checking = true
	_connection_failed = false
	_connection_notice = "正在重新连接电脑…"
	if state.stage == State.Stage.ROOM_LIST:
		_render()
	var client = _client
	client.reset_endpoints()
	var ok: bool = await client.check_connection()
	if client != _client:
		return
	_connection_checking = false
	if ok:
		_connection_failed = false
		_connection_notice = ""
		_notice = ""
	else:
		_connection_failed = true
		_connection_notice = "仍然没连上电脑：请确认电脑已开机、与手机连接同一个 Wi-Fi，然后点「重试连接」。"
	if _page == "room_list":
		_render()

func _peer_found(id: String, _name: String, host: String, port: int, txt: Dictionary) -> void:
	if port == 0 and txt.get("proto") == "https-tls" and _bonjour:
		_bonjour.resolve_peer(id)
	elif port > 0 and txt.get("proto") == "https-tls":
		_peers[id] = {"host": host.trim_suffix("."), "port": port, "txt": txt}
		_peer_resolve_error = 0

func _peer_resolve_failed(id: String, code: int) -> void:
	_peers.erase(id)
	_peer_resolve_error = code

func _discovered_host(qr: Dictionary) -> String:
	var cert := Marshalls.base64_to_raw(str(qr.get("cert_der_b64", "")))
	var fingerprint := Pair.cert_fingerprint(cert).substr(0, 32)
	for peer in _peers.values():
		if peer.port == int(qr.get("port", 0)) and peer.txt.get("pc_id") == qr.get("pc_id") and peer.txt.get("cert_fp") == fingerprint:
			return peer.host
	return ""

func _local_net_denied(_code: int) -> void:
	_notice = "本地网络权限被拒绝，请在 iPhone 的「设置 > 隐私与安全性 > 本地网络」中允许 SmartHomePixel 访问本地网络，然后重试。"
	_local_net_notice = _notice
	if _page == "code" and not _pending_code.is_empty():
		_show_code_verify(_pending_code)
	elif _page == "room_list":
		_connection_failed = true
		_connection_notice = _notice
		_render()
	elif _page in ["connecting", "scan_camera", "scanning", "problem", "keychain_failure", "loading", "select_home"]:
		return
	else:
		_show_entry(_notice)

func _render() -> void:
	match state.stage:
		State.Stage.ROOM_LIST:
			_layout("房间清单", _notice)
			_page = "room_list"
			_scroll_top()
			if _connection_checking:
				var checking := _label("正在连接电脑…", 14)
				checking.add_theme_color_override("font_color", Style.ACCENT)
			elif _connection_failed and not _connection_notice.is_empty():
				var warning := _label(_connection_notice, 14)
				warning.add_theme_color_override("font_color", Style.ACCENT)
				_button("重试连接", _retry_saved_connection, true)
			_label("已拍好 %d / %d 间" % [state.completed_count(), state.rooms.size()])
			for id in state.rooms:
				var row := HBoxContainer.new()
				row.mouse_filter = Control.MOUSE_FILTER_IGNORE
				row.size_flags_horizontal = SIZE_EXPAND_FILL
				_content.add_child(row)
				var progress := state.room_status(id)
				_label(state.rooms[id], 15, row)
				_label("轮廓未闭合" if progress == "已拍好" and state.is_open(id) else progress, 12, row)
				if progress != "已拍好":
					_button("拍摄" if progress == "未拍" else "继续采集", _start.bind(id), true, row)
				else:
					_button("补拍", _ask_retake.bind(id), false, row)
			if _bridge:
				_button("连接电脑", func(): _start_scan_flow(true))
			if _bridge and _bridge.has_method("get_diagnostics"):
				_button("诊断", _show_diagnostics)
			_add_control_return()
		State.Stage.SCANNING:
			_layout(state.rooms[state.room_id])
			_page = "scanning"
			_status = _label("")
			_complete = _button("完成", _primary_action, true)
			_secondary = _button("暂停", _secondary_action)
			_refresh_scan()
		State.Stage.EXPORTING:
			_layout(state.rooms[state.room_id], "正在保存房间，大房间可能要一两分钟。")
			_page = "exporting"
			_button("不等了，返回清单", _abandon_export.bind("这次拍摄没有保存，请继续采集。"))
		State.Stage.UPLOADING:
			_layout(state.rooms[state.room_id], "正在上传到电脑")
			_page = "uploading"
		State.Stage.PREVIEW_CONFIRM:
			var message := _notice
			if _open_outline:
				message = "这个房间的轮廓没有围成一圈，电脑会要求补拍，建议现在点「补拍」。"
			_layout(state.rooms[state.room_id], message)
			_page = "preview"
			var preview := Preview.new()
			preview.custom_minimum_size.y = 180
			preview.walls = state.geometry.get("walls", [])
			_content.add_child(preview)
			_button("这个房间拍好了", _confirm, true)
			_button("补拍", _start.bind(state.room_id))
		State.Stage.ALL_DONE:
			_layout("全部拍好了，去电脑上核对")
			_page = "all_done"
			_button("返回房间清单", _back_to_room_list, true)
			_add_control_return()

func _back_to_room_list() -> void:
	state.stage = State.Stage.ROOM_LIST
	_notice = ""
	_render()

func _ask_retake(id: String) -> void:
	_layout("补拍「%s」？" % state.rooms[id], "会重新扫一遍这个房间。新结果传到电脑之前，原来的结果一直保留。")
	_page = "retake"
	_scroll_top()
	_button("确认补拍", _start.bind(id), true)
	_button("返回", _render)

func _start(id: String) -> void:
	_held = {}
	if not state.start_room(id):
		_notice = "无法保存采集进度。"
		_render()
		return
	_notice = ""
	_hint = 0
	_stuck = false
	_confirm_open = false
	_open_outline = false
	_scan_started_ms = Time.get_ticks_msec()
	_render()
	if _bridge.start_room_scan(state.home_id, id, true) != 0:
		_scan_interrupted(id, 1003)
	elif state.stage == State.Stage.SCANNING:
		# 原生叠层在开始拍摄时才建立，这里补发一次文字。
		_refresh_scan()

func _pause() -> void:
	state.interrupt()
	_bridge.pause_and_abort_room()
	_render()

func _scan_stage(id: String, _code: int, walls: int, openings: int, closed: bool) -> void:
	if id == state.room_id and state.stage == State.Stage.SCANNING:
		state.update_scan(walls, openings, closed)
		_refresh_scan()

func _refresh_scan() -> void:
	if state.closed:
		_confirm_open = false
	var message := "正在识别墙面，请环绕房间慢慢走一圈"
	if state.closed:
		message = "房间轮廓已闭合，可以点击「完成」"
	elif state.walls >= 2:
		message = "已识别 %d 面墙、%d 处门窗，请继续扫完剩余角落" % [state.walls, state.openings]
	elif _stuck:
		message = "一直没认出墙：开灯，离墙 1–3 米，对着墙和地面交界慢慢移动；还不行就点「暂停」返回重拍"
	if _hint > 0 and _hint < HINTS.size():
		message = HINTS[_hint] + ("\n" + message if _stuck else "")
	var primary := "完成"
	var secondary := "暂停"
	if _confirm_open:
		message = "轮廓还没围成一圈（已识别 %d 面墙）。被家具挡住或门开着时可以直接结束，但电脑上可能要求补拍。" % state.walls
		primary = "仍然完成"
		secondary = "继续扫"
	var enabled := state.closed or state.walls >= 2
	_status.text = message
	_complete.text = primary
	_complete.disabled = not enabled
	_secondary.text = secondary
	if _bridge.has_method("set_scan_overlay"):
		_bridge.set_scan_overlay(state.rooms[state.room_id], message, primary, enabled, secondary)

func _abandon_export(notice: String) -> void:
	if state.stage != State.Stage.EXPORTING:
		return
	state.interrupt()
	# 原生层丢掉这次拍摄，之后迟到的结果不会再发上来。
	_bridge.pause_and_abort_room()
	_notice = notice
	_render()

func _process(delta: float) -> void:
	if state.stage == State.Stage.EXPORTING and _held.is_empty():
		# 按帧累计并封顶，切后台挂起的时间不算。
		_export_wait += minf(delta, 1.0)
		if _export_wait >= EXPORT_TIMEOUT:
			_abandon_export("保存超时，这次没存下来，请继续采集。反复出现请截图「诊断」页。")
	if state.stage == State.Stage.SCANNING and not _stuck and state.walls < 2 \
			and Time.get_ticks_msec() - _scan_started_ms >= STUCK_MS:
		_stuck = true
		_refresh_scan()

func _scan_hint(id: String, hint: int) -> void:
	if id == state.room_id and state.stage == State.Stage.SCANNING:
		_hint = hint
		_refresh_scan()

func _overlay_action(action: String) -> void:
	if state.stage != State.Stage.SCANNING:
		return
	if action == "primary":
		_primary_action()
	else:
		_secondary_action()

func _primary_action() -> void:
	if state.closed or _confirm_open:
		_finish()
	elif state.walls >= 2:
		_confirm_open = true
		_refresh_scan()

func _secondary_action() -> void:
	if _confirm_open:
		_confirm_open = false
		_refresh_scan()
	else:
		_pause()

func _scan_interrupted(id: String, code: int) -> void:
	if id != state.room_id or state.stage not in [State.Stage.SCANNING, State.Stage.EXPORTING]:
		return
	_notice = INTERRUPTIONS.get(code, "拍摄已中断，请继续采集。")
	state.interrupt()
	_render()

func _finish() -> void:
	_export_wait = 0.0
	if not state.start_export(_confirm_open):
		return
	_confirm_open = false
	_render()
	var result: Dictionary = _bridge.finish_room_scan()
	if result.get("code") != 0:
		_scan_interrupted(state.room_id, int(result.get("code", 1003)))

func _show_diagnostics() -> void:
	var data: Dictionary = _bridge.get_diagnostics() if _bridge else {}
	var names := {"ios": "iOS", "model": "机型", "state": "最近会话", "started": "开始时间", "seconds": "持续秒数",
		"frames": "相机帧", "updates": "房间更新回调", "instructions": "提示回调", "walls": "墙", "openings": "门窗",
		"tracking": "跟踪状态", "interruptions": "相机中断次数（画面停顿）", "source": "结束数据来源", "last_error": "最近错误"}
	var lines := PackedStringArray(["应用版本：" + str(ProjectSettings.get_setting("application/config/version"))])
	for key in names:
		if data.has(key):
			var value: Variant = data[key]
			if value is float:
				value = int(value)
			lines.append("%s：%s" % [names[key], str(value)])
	_layout("拍摄诊断", "出问题时请把这一页截图发给我们（不含个人信息和地址）。\n\n" + "\n".join(lines))
	_page = "diagnostics"
	_scroll_top()
	if diagnostics_only:
		_button("返回", func(): return_to_control.emit(), true)
	else:
		_button("返回", _render, true)

func _room_exported(id: String, json_path: String, video_path: String) -> void:
	if state.stage != State.Stage.EXPORTING or id != state.room_id:
		return
	var package := Schema.single_room(id, FileAccess.get_file_as_bytes(json_path), FileAccess.get_file_as_bytes(video_path))
	# 先放在 .new 目录，上传成功才替换上一次的本地存档。
	if package.is_empty() or not _archive(id + ".new", package.files):
		_scan_interrupted(id, 1005)
		return
	_open_outline = not _outline_closed(id + ".new")
	if _open_outline and state.room_status(id) == "已拍好" and not state.is_open(id):
		_held = package
		_ask_replace()
		return
	await _upload(id, package)

func _outline_closed(folder: String) -> bool:
	var checker := PcReview.new(null)
	var result: Dictionary = checker.convert_m5(ProjectSettings.globalize_path(ROOT.path_join(state.home_id).path_join(folder)))
	var rooms: Array = result.get("rooms", [])
	# convert_m5 会自动补齐未闭合轮廓并去掉 unclosed，用 autoclosed 标记原扫描没闭合。
	return not rooms.is_empty() and not rooms[0].get("unclosed", false) and not rooms[0].get("autoclosed", false) and checker.valid_room(rooms[0])

# 新结果没闭合而原来是好的：上传会替换电脑上的结果，先问。
func _ask_replace() -> void:
	var id: String = state.room_id
	_layout("新结果没有围成一圈", "传到电脑会替换原来那次好的结果，电脑还会要求补拍。")
	_page = "replace"
	_button("保留原来的结果", func():
		_held = {}
		state.interrupt()
		_notice = "已保留原来的结果。"
		_render(), true)
	_button("仍然上传新结果", func(): _upload(id, _held))

func _upload(id: String, package: Dictionary) -> void:
	_held = {}
	if not state.begin_upload(id, {}):
		return
	_render()
	var response: Dictionary = await _sync.upload(state.home_id, id, package)
	var preview: Variant = response.get("preview")
	if response.get("stored", false) and preview is Dictionary and not preview.is_empty():
		state.geometry = preview
		if not _promote(id):
			_notice = "结果已传到电脑，但手机本地存档没有更新。"
		if not state.upload_succeeded(_open_outline):
			_notice = "无法保存采集进度。"
	else:
		_notice = "上传失败，原来的结果还在。请检查电脑连接后再补拍。" if state.room_status(id) == "已拍好" else "上传失败，请检查电脑连接后继续采集。"
		state.interrupt()
	_render()

func _promote(id: String) -> bool:
	var base := ProjectSettings.globalize_path(ROOT.path_join(state.home_id))
	var target := base.path_join(id)
	if DirAccess.dir_exists_absolute(target):
		for name in DirAccess.get_files_at(target):
			DirAccess.remove_absolute(target.path_join(name))
		DirAccess.remove_absolute(target)
	return DirAccess.rename_absolute(base.path_join(id + ".new"), target) == OK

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
	if not state.confirm_room(_open_outline):
		_notice = "无法保存采集进度。"
	elif state.all_done() and state.completed_count() > 1:
		_bridge.build_merged_structure(state.completed_ids())
	_render()
