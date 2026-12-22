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
var _peers := {}

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = Style.skin()
	resized.connect(_apply_safe_margins)
	add_child(_client)
	_sync = _client
	for id in ["RoomPlanBridge", "KeychainBridge", "BonjourBridge"]:
		if not Engine.has_singleton(id):
			continue
		match id:
			"RoomPlanBridge": _bridge = Engine.get_singleton(id)
			"KeychainBridge": _keychain = Engine.get_singleton(id)
			"BonjourBridge": _bonjour = Engine.get_singleton(id)
	if _bonjour:
		_bonjour.peer_found.connect(_peer_found)
		_bonjour.peer_lost.connect(func(id: String): _peers.erase(id))
		_bonjour.local_net_denied.connect(_local_net_denied)
		_bonjour.start_browse("_smarthome._tcp")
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

func _show_entry(message := "") -> void:
	_layout("房间采集", message)
	if _checking:
		_label("允许使用相机后，就可以开始拍摄房间。")
		_button("检查相机权限", func(): enter(_config, _bridge, _sync), true)
	elif _keychain and _bridge:
		if message.is_empty():
			_label("先连接电脑：在电脑端打开配对资料，把内容粘贴到手机，就能看到房间清单并开始拍摄。")
		_button("连接电脑", _show_setup, true)
	elif message.is_empty():
		_label("此设备无法使用房间采集。")

func _show_setup() -> void:
	_layout("连接电脑", _notice)
	_label("在电脑端打开配对资料，复制内容粘贴到下面，再点「核对短码」。")
	_setup_host = LineEdit.new()
	_setup_host.placeholder_text = "电脑地址"
	_setup_host.custom_minimum_size.y = 48
	_content.add_child(_setup_host)
	_setup_payload = TextEdit.new()
	_setup_payload.placeholder_text = "粘贴电脑配对资料和房间清单"
	_setup_payload.custom_minimum_size.y = 132
	_content.add_child(_setup_payload)
	_button("核对短码", _prepare_pairing, true)
	_button("返回", func(): _show_entry())

func _prepare_pairing() -> void:
	var data: Variant = JSON.parse_string(_setup_payload.text)
	var host := _setup_host.text.strip_edges()
	var device := "iphone-" + Crypto.new().generate_random_bytes(8).hex_encode()
	if not data is Dictionary or not data.get("qr") is Dictionary or not data.get("rooms") is Dictionary:
		_label("配对资料或房间清单有误。")
		return
	var probe := State.new()
	if not probe.open(ROOT, str(data.get("home_id", "")), data.rooms):
		_label("无法读取房间清单或采集进度。")
		return
	if host.is_empty():
		host = _discovered_host(data.qr)
	if not _client.configure(host, data.qr, device) or _client.pairing_code().is_empty():
		_label("电脑地址或配对资料有误。")
		return
	var code := _client.pairing_code()
	var settings := {"home_id": data.home_id, "rooms": data.rooms, "host": host, "device": device,
		"qr": {"port": data.qr.port, "cert_der_b64": data.qr.cert_der_b64, "pc_id": data.qr.pc_id}}
	_busy = true
	_layout("正在连接电脑")
	var started := await _client.start_pairing()
	_busy = false
	if not started:
		_notice = "无法连接电脑，请检查地址和配对资料。"
		_show_setup()
		return
	_layout("核对电脑短码", code)
	_button("短码一致", _pair.bind(code, settings), true)
	_button("返回", _show_setup)

func _pair(code: String, settings: Dictionary) -> void:
	if _busy:
		return
	_busy = true
	_layout("正在连接电脑")
	var result := await _client.pair(code)
	_busy = false
	if result.is_empty():
		_notice = "连接失败，请重新获取电脑配对资料。"
		_show_setup()
		return
	var account: String = settings.device
	if _keychain.set_secret(SERVICE, account, result.token) != 0:
		_notice = "无法保存电脑配对。"
		_show_setup()
		return
	var temporary := SETTINGS + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		_keychain.delete_secret(SERVICE, account)
		_show_entry("无法保存电脑地址。")
		return
	file.store_string(JSON.stringify(settings))
	file.flush()
	var outcome := file.get_error()
	file.close()
	if outcome != OK or DirAccess.rename_absolute(temporary, SETTINGS) != OK:
		_keychain.delete_secret(SERVICE, account)
		_show_entry("无法保存电脑地址。")
		return
	_notice = ""
	enter(settings, _bridge, _client)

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
	_notice = "请在系统设置中允许本地网络访问。"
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
