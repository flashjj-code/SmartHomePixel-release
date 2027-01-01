extends SceneTree

# Isolated real-PC acceptance for 1.0.5 (run on Windows from an isolated worktree):
#   $env:APPDATA = "<temp>/appdata"; $env:PYTHONPATH = "<temp>/pylibs"
#   godot --path app --rendering-driver opengl3 --position -32000,-32000 \
#     -s res://tests/ui/phone/real_pc_pairing_check.gd -- --capture --evidence=<dir>
# The PC side is the real res://pc.tscn (master 6f27aa4) with data_root inside the
# isolated APPDATA tree; pc_sync runs in local_only/test mode (ephemeral identity,
# loopback only, no Windows Credential Manager, no real Mijia session).
const Sync = preload("res://ui/capture/capture_sync.gd")
const Pair = preload("res://core/sync/lan_pairing.gd")
const Flow = preload("res://ui/capture/capture_flow.gd")
const ROOM_COUNT := 15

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

class FileKeychain extends RefCounted:
	var data := {}
	var path := ""
	var fail_code := 0
	func _init(file_path := "", failure := 0) -> void:
		path = file_path
		fail_code = failure
		if path != "" and FileAccess.file_exists(path):
			var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			if parsed is Dictionary:
				data = parsed
	func _persist() -> void:
		if path == "":
			return
		var dir := path.get_base_dir()
		if not DirAccess.dir_exists_absolute(dir):
			DirAccess.make_dir_recursive_absolute(dir)
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(data))
			f.close()
	func set_secret(_service: String, account: String, value: String) -> int:
		if fail_code != 0:
			return fail_code
		data[account] = value
		_persist()
		return 0
	func get_secret(_service: String, account: String) -> Dictionary:
		return {"ok": data.has(account), "value": str(data.get(account, "")), "err_code": 0 if data.has(account) else 2001}
	func delete_secret(_service: String, account: String) -> int:
		data.erase(account)
		_persist()
		return 0

class FakeScanner extends RefCounted:
	var code := 1002
	func start_scan() -> int:
		return code

class FakeBonjour extends RefCounted:
	signal peer_found(id, name, host, port, txt)
	signal peer_lost(id)
	signal peer_resolve_failed(id, code)
	signal local_net_denied(code)
	var start_count := 0
	var stop_count := 0
	var resolve_count := 0
	func start_browse(_type: String) -> int:
		start_count += 1
		return 0
	func stop_browse() -> void:
		stop_count += 1
	func resolve_peer(_id: String) -> int:
		resolve_count += 1
		return 0

class StubClient extends Node:
	var selected_name := ""
	func fetch_homes() -> Dictionary:
		return {"h1": 1, "h2": 1}
	func fetch_home_meta(id: String) -> Dictionary:
		var names := {"h1": "一号家庭", "h2": selected_name}
		return {"name": names.get(id, ""), "rooms": {"living": "客厅", "bed": "卧室"}}
	func fetch_rooms(_id: String) -> Dictionary:
		return {"living": "客厅", "bed": "卧室"}

var lines := PackedStringArray()
var errors: Array[String] = []
var evidence_dir := ""
var pc_sequence := 0
var room_map := {}
var _tick_active := false
var _tick_count := 0

func _initialize() -> void:
	run.call_deferred()

func log_line(text: String) -> void:
	lines.append(text)
	print("[real-pc] " + text)

func fail(text: String) -> void:
	errors.append(text)
	log_line("ERROR: " + text)

func frames(count := 2) -> void:
	for i in count:
		await process_frame

func _on_frame_tick() -> void:
	if _tick_active:
		_tick_count += 1

func set_viewport(size: Vector2i) -> void:
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	root.content_scale_size = size
	root.size = size
	await frames(5)

func wait_until(cond: Callable, ms: int) -> bool:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		await process_frame
		if cond.call():
			await frames(2)
			return true
	return false

func find_button(parent: Node, caption: String) -> Button:
	for node in parent.find_children("*", "Button", true, false):
		if node is Button and node.text == caption and node.is_visible_in_tree():
			return node
	return null

func find_button_contains(parent: Node, part: String) -> Button:
	for node in parent.find_children("*", "Button", true, false):
		if node is Button and part in node.text and node.is_visible_in_tree():
			return node
	return null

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

func visible_texts(parent: Node) -> String:
	var out := ""
	for node in parent.find_children("*", "Control", true, false):
		if node.is_visible_in_tree() and (node is Label or node is Button):
			out += str(node.text) + "\n"
	return out

func press_button(button: Button) -> void:
	if button == null:
		fail("press_button null")
		return
	button.pressed.emit()
	await frames(3)

func touch(control: Control) -> void:
	if control == null:
		return
	var pos := control.get_global_rect().get_center()
	for pressed in [true, false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = pos
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame

func drag(start: Vector2, delta: Vector2) -> void:
	var down := InputEventScreenTouch.new()
	down.index = 0
	down.position = start
	down.pressed = true
	Input.parse_input_event(down)
	await frames(2)
	var steps := 10
	for i in steps:
		var move := InputEventScreenDrag.new()
		move.index = 0
		move.position = start + delta * float(i + 1) / steps
		move.relative = delta / steps
		Input.parse_input_event(move)
		await process_frame
	var up := InputEventScreenTouch.new()
	up.index = 0
	up.position = start + delta
	up.pressed = false
	Input.parse_input_event(up)
	await frames(2)

func screenshot(name: String) -> void:
	if evidence_dir.is_empty():
		return
	var seen := false
	var cb := func(): seen = true
	RenderingServer.frame_post_draw.connect(cb, CONNECT_ONE_SHOT)
	var started := Time.get_ticks_msec()
	while not seen and Time.get_ticks_msec() - started < 2000:
		await process_frame
	if RenderingServer.frame_post_draw.is_connected(cb):
		RenderingServer.frame_post_draw.disconnect(cb)
	var image := root.get_texture().get_image()
	if image != null and not image.is_empty():
		image.save_png(evidence_dir.path_join(name))

func dispose(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()
		await frames(3)

func new_phone(keychain: Object, bridge: Object = null, bonjour: Object = null) -> Control:
	var flow: Control = Flow.new()
	flow._keychain = keychain
	flow._bonjour = bonjour
	if bridge != null:
		flow._bridge = bridge
	root.add_child(flow)
	await frames(6)
	return flow

func start_pc() -> Node:
	pc_sequence += 1
	var pc: Node = load("res://pc.tscn").instantiate()
	pc.data_root = "user://pc-real-iso-%d" % pc_sequence
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(pc.data_root))
	root.add_child(pc)
	await frames(8)
	if pc.ws == null:
		fail("PC workspace not ready")
		return pc
	var rooms := {}
	for i in range(ROOM_COUNT):
		rooms["room%02d" % (i + 1)] = "房间%02d" % (i + 1)
	room_map = rooms
	pc.ws.import_catalog({"name": "隔离测试家庭", "rooms": rooms, "devices": []})
	var published: bool = await pc.ws.publish()
	log_line("pc_start seq=%d rooms=%d publish=%s map_version=%s connection_null=%s" % [
		pc_sequence, pc.ws.rooms().size(), str(published),
		str(pc.ws.home.map_version), str(pc.connection == null)])
	return pc

func pc_generate_qr(pc: Node) -> Dictionary:
	if pc == null or not is_instance_valid(pc):
		fail("pc missing")
		return {}
	if not pc.ui.modal.visible:
		var button := find_button(pc, "配对手机")
		if button != null:
			button.pressed.emit()
		else:
			pc.pair_phone()
	else:
		pc.pair_phone()
	var ready := await wait_until(func(): return pc.link != null and pc.link.session is Dictionary and not pc.ui.modal.find_children("*", "TextureRect", true, false).is_empty(), 8000)
	if not ready:
		fail("PC QR not generated")
		return {}
	var texture_rect: TextureRect = pc.ui.modal.find_children("*", "TextureRect", true, false)[0]
	var image: Image = texture_rect.texture.get_image()
	var png := ProjectSettings.globalize_path("user://real-pc-qr-%d.png" % Time.get_ticks_msec())
	image.save_png(png)
	var text_path := ProjectSettings.globalize_path("user://real-pc-qr-%d.txt" % Time.get_ticks_msec())
	var decode_code := "import sys, zxingcpp; from PIL import Image; r=zxingcpp.read_barcode(Image.open(sys.argv[1])); open(sys.argv[2],'w',encoding='utf-8').write(r.text if r else '')"
	var output: Array = []
	var exit_code := OS.execute("python", ["-c", decode_code, png, text_path], output)
	var text := FileAccess.get_file_as_string(text_path).strip_edges() if FileAccess.file_exists(text_path) else ""
	if FileAccess.file_exists(text_path):
		DirAccess.remove_absolute(text_path)
	var decoded: Variant = JSON.parse_string(text)
	if exit_code != 0 or not decoded is Dictionary or not decoded.get("qr") is Dictionary:
		fail("actual PC QR decode failed")
		return {}
	if not evidence_dir.is_empty() and evidence_dir.path_join("pc-qr-sample.png") and not FileAccess.file_exists(evidence_dir.path_join("pc-qr-sample.png")):
		DirAccess.copy_absolute(png, evidence_dir.path_join("pc-qr-sample.png"))
	return {"text": text, "decoded": decoded, "link": pc.link, "image": image}

func phone_scan_qr(phone: Control, text: String) -> bool:
	phone._show_entry()
	await frames(2)
	phone._on_qr_scanned(text)
	return await wait_until(func(): return find_button(phone, "短码一致") != null, 15000)

func code_label(phone: Control) -> String:
	for node in phone.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree() and node.text.length() == 6 and node.text.is_valid_int():
			return node.text
	return ""

func run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--evidence="):
			evidence_dir = arg.trim_prefix("--evidence=")
	if not evidence_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(evidence_dir)
	process_frame.connect(_on_frame_tick)
	await set_viewport(Vector2i(390, 844))
	log_line("os=" + OS.get_name())
	var key_path := ProjectSettings.globalize_path("user://real-pc-keychain.json")
	# ============ Phase A: real PC QR -> short code -> token -> 15 rooms -> scroll/drag -> capture entry ============
	var pc: Node = await start_pc()
	var qr_a := await pc_generate_qr(pc)
	if qr_a.is_empty():
		finish()
		return
	var decoded_a: Dictionary = qr_a.decoded
	log_line("pc_qr_decoded=" + str(not decoded_a.is_empty()))
	var keychain := FileKeychain.new(key_path)
	var phone := await new_phone(keychain, FixtureBridge.new())
	phone._on_qr_scanned(qr_a.text)
	var reached_code := await wait_until(func(): return find_button(phone, "短码一致") != null, 15000)
	if not reached_code:
		fail("Phase A: phone did not reach short-code page")
		finish()
		return
	var phone_pin := code_label(phone)
	var pc_pin_ready := await wait_until(func(): return pc.link.pin.length() == 6 and pc.pin_label != null and pc.link.pin in str(pc.pin_label.text).replace(" ", ""), 8000)
	var expected_pin := Pair.pin6(pc.link.session.challenge, pc.link.der, pc.link.pending.nonce)
	log_line("short_code_match=" + str(phone_pin == pc.link.pin and pc.link.pin == expected_pin))
	if not pc_pin_ready or phone_pin.length() != 6 or phone_pin != pc.link.pin or pc.link.pin != expected_pin:
		fail("Phase A: short code mismatch")
		finish()
		return
	log_line("ok_short_code=true")
	await press_button(find_button(phone, "短码一致"))
	var room_list := await wait_until(func(): return find_label(phone, "房间清单") != null, 15000)
	if not room_list:
		fail("Phase A: no room list after pairing")
		finish()
		return
	await frames(3)
	var pc_notice := str(pc.ui.toast.text) if pc.ui.toast != null else ""
	log_line("pc_pair_confirmed=" + str(pc_notice == "手机已配对"))
	if pc_notice != "手机已配对" or pc.ui.modal.visible:
		fail("Phase A: real PC did not report phone paired")
	if not pc.link.test or pc.connection != null:
		fail("Phase A: PC isolation mode mismatch")
	log_line("pc_isolation_test_mode=%s connection_null=%s" % [str(pc.link.test), str(pc.connection == null)])
	var labels_a := visible_texts(phone)
	var room_ok := true
	for name in room_map.values():
		if find_label(phone, str(name)) == null:
			room_ok = false
			fail("Phase A: room missing " + str(name))
	if not room_ok:
		log_line("room_list_check_failed")
	else:
		log_line("ok_15_rooms=true")
	# Token and settings saved
	var settings_path := ProjectSettings.globalize_path("user://capture_connection.json")
	var settings: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(settings_path)) if FileAccess.file_exists(settings_path) else {}
	var saved_token := str(keychain.data.get(str(settings.get("device", "")), ""))
	log_line("settings_saved=" + str(not settings.is_empty()))
	if saved_token.length() < 40 or (settings.get("rooms", {}) as Dictionary).size() != ROOM_COUNT:
		fail("Phase A: token/rooms not saved")
	else:
		log_line("ok_token_saved=true")
	# Signed read with restored token
	var reader := Sync.new()
	root.add_child(reader)
	var reader_ok := reader.configure_hosts(settings.get("hosts", [settings.get("host", "localhost")]), settings.get("qr", {}), str(settings.get("device", ""))) and reader.restore_token(saved_token)
	var homes := await reader.fetch_homes()
	var meta := await reader.fetch_home_meta(str(settings.get("home_id", "")))
	log_line("signed_restore=" + str(reader_ok))
	if not reader_ok or homes.is_empty() or (meta.get("rooms", {}) as Dictionary).size() != ROOM_COUNT:
		fail("Phase A: saved token signed read failed")
	reader.queue_free()
	# Scroll / drag tests portrait (15 rooms)
	var scroll: ScrollContainer = phone._scroll
	var scale := Vector2(root.size) / root.get_visible_rect().size
	await screenshot("phone-room-list-15-top.png")
	var bar := scroll.get_v_scroll_bar()
	log_line("portrait_scroll max=%s page=%s v=%d" % [str(bar.max_value), str(bar.page), scroll.scroll_vertical])
	var drag_results := []
	# drag from room name
	scroll.scroll_vertical = 0
	await frames(2)
	var room_label := find_label(phone, "房间03")
	await drag(room_label.get_global_rect().get_center() * scale, Vector2(0, -110) * scale)
	drag_results.append({"from": "room_name", "scroll": scroll.scroll_vertical, "scanning": find_button(phone, "完成") != null})
	# drag from blank area inside panel (right side of progress/rows)
	var blank := Vector2(340, 330) * scale
	var before_blank := scroll.scroll_vertical
	await drag(blank, Vector2(0, -110) * scale)
	drag_results.append({"from": "blank", "scroll": scroll.scroll_vertical, "before": before_blank, "scanning": find_button(phone, "完成") != null})
	# drag from shoot button
	scroll.scroll_vertical = 0
	await frames(2)
	var shoot_button := find_button(phone, "拍摄")
	var shoot_rect := shoot_button.get_global_rect()
	await drag(shoot_rect.get_center() * scale, Vector2(0, -110) * scale)
	drag_results.append({"from": "shoot_button", "scroll": scroll.scroll_vertical, "scanning": find_button(phone, "完成") != null})
	log_line("portrait_drags=" + JSON.stringify(drag_results))
	if drag_results[0].scroll <= 0 or drag_results[1].scroll <= drag_results[1].before or drag_results[2].scroll <= 0:
		fail("Phase A: portrait drag scrolling failed")
	if drag_results[0].scanning or drag_results[1].scanning or drag_results[2].scanning:
		fail("Phase A: drag accidentally triggered shoot")
	# scroll to bottom and check last room + bottom button
	scroll.scroll_vertical = int(bar.max_value)
	await frames(3)
	await screenshot("phone-room-list-15-bottom.png")
	var last_label := find_label(phone, "房间15")
	var bottom_btn := find_button(phone, "连接电脑")
	log_line("portrait_bottom v=%d last_room=%s last_rect=%s bottom_button=%s bottom_rect=%s" % [scroll.scroll_vertical, str(last_label != null), str(last_label.get_global_rect() if last_label != null else Rect2()), str(bottom_btn != null), str(bottom_btn.get_global_rect() if bottom_btn != null else Rect2())])
	if last_label == null or bottom_btn == null or last_label.get_global_rect().position.y < 0 or last_label.get_global_rect().end.y > root.get_visible_rect().size.y or bottom_btn.get_global_rect().end.y > root.get_visible_rect().size.y:
		fail("Phase A: portrait bottom room/button not visible")
	# tap shoot normally after scroll to top and verify scanning entry
	scroll.scroll_vertical = 0
	await frames(2)
	var shoot_after := find_button(phone, "拍摄")
	await touch(shoot_after)
	var scanning_entered := await wait_until(func(): return find_button(phone, "完成") != null, 3000)
	log_line("ok_capture_entry=%s" % str(scanning_entered))
	if not scanning_entered:
		fail("Phase A: tap shoot did not enter capture")
	else:
		await press_button(find_button(phone, "暂停"))
		await wait_until(func(): return find_label(phone, "房间清单") != null, 3000)
	# Landscape room list scroll test
	await set_viewport(Vector2i(844, 390))
	scroll = phone._scroll
	bar = scroll.get_v_scroll_bar()
	scale = Vector2(root.size) / root.get_visible_rect().size
	var land_drags := []
	scroll.scroll_vertical = 0
	await frames(2)
	var l_label := find_label(phone, "房间02")
	await drag(l_label.get_global_rect().get_center() * scale, Vector2(0, -90) * scale)
	land_drags.append({"from": "room_name", "scroll": scroll.scroll_vertical, "scanning": find_button(phone, "完成") != null})
	scroll.scroll_vertical = 0
	await frames(2)
	var l_shoot := find_button(phone, "拍摄")
	await drag(l_shoot.get_global_rect().get_center() * scale, Vector2(0, -90) * scale)
	land_drags.append({"from": "shoot_button", "scroll": scroll.scroll_vertical, "scanning": find_button(phone, "完成") != null})
	log_line("landscape_drags=" + JSON.stringify(land_drags))
	if land_drags[0].scroll <= 0 or land_drags[1].scroll <= 0:
		fail("Phase A: landscape drag scrolling failed")
	if land_drags[0].scanning or land_drags[1].scanning:
		fail("Phase A: landscape drag triggered shoot")
	scroll.scroll_vertical = int(bar.max_value)
	await frames(3)
	await screenshot("phone-room-list-15-landscape-bottom.png")
	var land_last := find_label(phone, "房间15")
	var land_bottom := find_button(phone, "连接电脑")
	log_line("landscape_bottom v=%d last=%s last_rect=%s bottom=%s bottom_rect=%s" % [scroll.scroll_vertical, str(land_last != null), str(land_last.get_global_rect() if land_last != null else Rect2()), str(land_bottom != null), str(land_bottom.get_global_rect() if land_bottom != null else Rect2())])
	if land_last == null or land_bottom == null or land_last.get_global_rect().end.y > root.get_visible_rect().size.y or land_bottom.get_global_rect().end.y > root.get_visible_rect().size.y:
		fail("Phase A: landscape bottom room/button not visible")
	await set_viewport(Vector2i(390, 844))
	# ============ Phase B: room-list connect -> scanner -> back to room list; local net denied keeps code page; all done button ============
	phone._scanner = FakeScanner.new()
	phone._scanner.code = 1002
	await press_button(find_button(phone, "连接电脑"))
	var denied_page := await wait_until(func(): return find_label(phone, "需要相机权限") != null, 3000)
	var denied_no_manual := not ("手动粘贴" in visible_texts(phone))
	await press_button(find_button(phone, "返回"))
	var back_to_list := await wait_until(func(): return find_label(phone, "房间清单") != null, 3000)
	log_line("roomlist_connect_scan=%s denied_no_manual=%s back_to_roomlist=%s entry_visible=%s" % [str(denied_page), str(denied_no_manual), str(back_to_list), str(find_button(phone, "扫码连接电脑") != null)])
	if not denied_page or not denied_no_manual or not back_to_list or find_button(phone, "扫码连接电脑") != null:
		fail("Phase B: room list connect/back dead end")
	else:
		log_line("ok_roomlist_connect_back=true")
	# local network denied while on code page must not kick to entry
	phone._show_code_verify("123456")
	await frames(2)
	phone._local_net_denied(3001)
	await frames(2)
	var still_code := find_button(phone, "短码一致") != null and find_label(phone, "核对电脑短码") != null and find_button(phone, "扫码连接电脑") == null
	var net_notice_shown := "本地网络" in visible_texts(phone)
	log_line("local_net_on_code_keeps_page=%s notice=%s" % [str(still_code), str(net_notice_shown)])
	if not still_code or not net_notice_shown:
		fail("Phase B: local network denied kicked code page")
	else:
		log_line("ok_local_net_code_page=true")
	# all done page returns to room list
	var progress_dir := ProjectSettings.globalize_path("user://capture_queue").path_join(str(phone.state.home_id))
	DirAccess.make_dir_recursive_absolute(progress_dir)
	var progress := {}
	for id in room_map:
		progress[id] = {"confirmed": true, "capture_id": "done-" + str(id)}
	var pf := FileAccess.open(progress_dir.path_join("progress.json"), FileAccess.WRITE)
	pf.store_string(JSON.stringify(progress))
	pf.close()
	phone.enter(phone._config, phone._bridge, phone._client)
	await frames(3)
	var all_done_page := find_label(phone, "全部拍好了，去电脑上核对") != null
	var back_btn := find_button(phone, "返回房间清单")
	var had_back_button := back_btn != null
	await screenshot("phone-all-done.png")
	var all_done_ok := false
	if all_done_page and had_back_button:
		await press_button(back_btn)
		all_done_ok = find_label(phone, "房间清单") != null
	log_line("all_done_page=%s button=%s back_to_list=%s" % [str(all_done_page), str(had_back_button), str(all_done_ok)])
	if not all_done_ok:
		fail("Phase B: all done page dead end")
	else:
		log_line("ok_all_done_back=true")
	var progress_file := progress_dir.path_join("progress.json")
	if FileAccess.file_exists(progress_file):
		DirAccess.remove_absolute(progress_file)
	# ============ Phase C: restart recovery with PC running ============
	await dispose(phone)
	phone = await new_phone(FileKeychain.new(key_path), FixtureBridge.new())
	var restored_list := await wait_until(func(): return find_label(phone, "房间清单") != null and phone.state.rooms.size() == ROOM_COUNT, 5000)
	log_line("restart_with_pc_on room_list=%s rooms=%d token_restored=%s" % [str(restored_list), phone.state.rooms.size(), str(phone._client._token.size() == 32)])
	if not restored_list:
		fail("Phase C: restart did not restore room list")
	else:
		# wait for background connection check to finish
		await wait_until(func(): return not phone._connection_checking, 8000)
		var offline_notice := "暂时没连上" in visible_texts(phone)
		log_line("restart_pc_online_offline_notice=%s" % str(offline_notice))
		if offline_notice:
			fail("Phase C: online restore reported offline")
		else:
			log_line("ok_restart_recovery=true")
	# ============ Phase D: PC off restart -> room list retained + notice + retry ============
	await dispose(phone)
	phone = null
	# close PC service to simulate PC off
	pc.queue_free()
	await frames(4)
	pc = null
	phone = await new_phone(FileKeychain.new(key_path), FixtureBridge.new())
	var offline_list := await wait_until(func(): return find_label(phone, "房间清单") != null and phone.state.rooms.size() == ROOM_COUNT, 5000)
	await wait_until(func(): return not phone._connection_checking and phone._connection_failed, 12000)
	await frames(3)
	await screenshot("phone-offline-room-list.png")
	var offline_ok: bool = offline_list and phone._connection_failed and find_button(phone, "重试连接") != null and find_label_contains(phone, "暂时没连上电脑") != null and find_button(phone, "扫码连接电脑") == null and phone.state.rooms.size() == ROOM_COUNT
	var retry_btn := find_button(phone, "重试连接")
	log_line("pc_off room_list=%s failed=%s retry_button=%s notice=%s entry_visible=%s" % [str(offline_list), str(phone._connection_failed), str(retry_btn != null), str(find_label_contains(phone, "暂时没连上电脑") != null), str(find_button(phone, "扫码连接电脑") != null)])
	if not offline_ok:
		fail("Phase D: PC off did not retain room list with retry")
	else:
		await press_button(retry_btn)
		var retry_done := await wait_until(func(): return not phone._connection_checking, 12000)
		var still_offline_ok: bool = phone._connection_failed and find_label(phone, "房间清单") != null and find_button(phone, "重试连接") != null and phone.state.rooms.size() == ROOM_COUNT
		log_line("pc_off_retry_done=%s still_room_list_with_retry=%s" % [str(retry_done), str(still_offline_ok)])
		if not still_offline_ok:
			fail("Phase D: retry offline lost room list")
		else:
			log_line("ok_pc_off_room_list_retry=true")
	await dispose(phone)
	# ============ Phase E: multiple addresses (first unreachable) + async UI responsiveness ============
	pc = await start_pc()
	var qr_multi := await pc_generate_qr(pc)
	if not qr_multi.is_empty():
		var inner: Dictionary = qr_multi.decoded.qr
		var refusing_host := "127.0.0.2"
		var pc_host := "127.0.0.1"
		# The real PC test service binds the primary loopback only. Own the other
		# loopback at the same port and close each connection without a TLS reply.
		var refusing_listener := TCPServer.new()
		var fixture_ready: bool = pc.link.test and str(qr_multi.decoded.get("host", "")) == "localhost" and int(inner.get("port", 0)) == pc.link.port
		if not fixture_ready or refusing_listener.listen(pc.link.port, refusing_host) != OK:
			fail("Phase E: could not isolate both loopback endpoints")
		else:
			var ordered := Sync.order_addresses(["::1", refusing_host, pc_host, "127.0.0.3"], [pc_host])
			log_line("address_count=%d" % ordered.size())
			if ordered != [refusing_host, pc_host, "127.0.0.3", "::1"]:
				fail("Phase E: synthetic address ordering changed")
			var rejected := [0]
			var refuse := func() -> void:
				while refusing_listener.is_connection_available():
					var connection := refusing_listener.take_connection()
					connection.disconnect_from_host()
					rejected[0] += 1
			process_frame.connect(refuse)

			var multi := Sync.new()
			root.add_child(multi)
			var configured := multi.configure_addresses([refusing_host, pc_host], inner, "multi-phone", "localhost")
			_tick_count = 0
			_tick_active = true
			var t0 := Time.get_ticks_msec()
			var started := await multi.start_pairing()
			var elapsed := Time.get_ticks_msec() - t0
			_tick_active = false
			var frames_ticked := _tick_count
			await frames(2)
			var started_in_order := multi.last_addresses_tried == [refusing_host, pc_host]
			log_line("multi_address configured=%s started=%s attempts=%d order_primary_then_backup=%s rejected=%d elapsed_ms=%d frames_ticked=%d" % [
				str(configured), str(started), multi.last_attempts, str(started_in_order), rejected[0], elapsed, frames_ticked])
			if not configured or not started or multi.last_attempts < 2 or MultiFirst(multi.last_addresses_tried, refusing_host) == false or not multi.last_addresses_tried.has(pc_host) or not started_in_order or rejected[0] != 1 or frames_ticked <= 0 or elapsed > 7000:
				fail("Phase E: multiple address fallback failed")
			else:
				var paired_multi := await multi.pair(multi.pairing_code())
				var verify_on_backup := multi.last_addresses_tried == [pc_host]
				log_line("multi_address_pair_ok=%s verify_on_backup=%s" % [str(not paired_multi.is_empty()), str(verify_on_backup)])
				if paired_multi.is_empty() or not verify_on_backup:
					fail("Phase E: pair after multi-address failed")
				else:
					log_line("ok_multi_address_fallback=true")
			multi.queue_free()

			var primary_only := Sync.new()
			root.add_child(primary_only)
			var rejects_before: int = rejected[0]
			var negative_configured := primary_only.configure_addresses([refusing_host], inner, "primary-only-phone", "localhost")
			var negative_started := await primary_only.start_pairing()
			var refused_count: int = rejected[0] - rejects_before
			var primary_only_order := primary_only.last_addresses_tried == [refusing_host]
			log_line("multi_address_negative configured=%s started=%s final_attempts=%d primary_only=%s rejected=%d status=%d" % [
				str(negative_configured), str(negative_started), primary_only.last_attempts, str(primary_only_order), refused_count, primary_only.last_status])
			if not negative_configured or negative_started or primary_only.last_attempts != 1 or not primary_only_order or refused_count != 2 or primary_only.last_status != 0 or primary_only.last_error != "unreachable":
				fail("Phase E: refusing endpoint unexpectedly paired without a backup")
			primary_only.queue_free()
			process_frame.disconnect(refuse)
			refusing_listener.stop()
	# ============ Phase F: wrong short code, expired QR, rescan same QR 400 ============
	# wrong short code: derive QR from real PC QR by tampering challenge
	if pc != null and is_instance_valid(pc):
		var qr_wrong := await pc_generate_qr(pc)
		if not qr_wrong.is_empty():
			var tampered: Dictionary = (qr_wrong.decoded as Dictionary).duplicate(true)
			var inner_wrong: Dictionary = (tampered.qr as Dictionary).duplicate(true)
			inner_wrong.challenge = Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(32))
			tampered.qr = inner_wrong
			var wrong_phone := await new_phone(FileKeychain.new(key_path + "-wrong"), FixtureBridge.new())
			var wrong_code_page := await phone_scan_qr(wrong_phone, JSON.stringify(tampered))
			var wrong_pin := code_label(wrong_phone)
			await press_button(find_button(wrong_phone, "短码一致"))
			var wrong_fail := await wait_until(func(): return find_label(wrong_phone, "短码核对失败") != null, 8000)
			log_line("wrong_code_page=%s failed_page=%s" % [str(wrong_code_page), str(wrong_fail)])
			if not wrong_code_page or not wrong_fail or ("手动粘贴" in visible_texts(wrong_phone)):
				fail("Phase F: wrong short code flow failed")
			else:
				log_line("ok_wrong_short_code=true")
			await screenshot("phone-short-code-failed.png")
			await dispose(wrong_phone)
		# expired QR: generate old QR, then regenerate a new session (old invalid)
		var qr_old := await pc_generate_qr(pc)
		var qr_current := await pc_generate_qr(pc)
		if not qr_old.is_empty() and not qr_current.is_empty():
			var expired_phone := await new_phone(FileKeychain.new(key_path + "-expired"), FixtureBridge.new())
			expired_phone._show_entry()
			await frames(2)
			expired_phone._on_qr_scanned(qr_old.text)
			var expired_page := await wait_until(func(): return find_label(expired_phone, "二维码已过期") != null, 10000)
			var expired_msg := find_label_contains(expired_phone, "重新点「配对手机」") != null
			log_line("expired_page=%s message=%s" % [str(expired_page), str(expired_msg)])
			if not expired_page or not expired_msg:
				fail("Phase F: expired QR flow failed")
			else:
				log_line("ok_qr_expired=true")
			await screenshot("phone-qr-expired.png")
			await dispose(expired_phone)
		# rescan same QR while pending -> PC returns 400 -> ask to regenerate QR, not Wi-Fi
		var qr_rescan := await pc_generate_qr(pc)
		if not qr_rescan.is_empty():
			var rescan_phone := await new_phone(FileKeychain.new(key_path + "-rescan"), FixtureBridge.new())
			var first_page := await phone_scan_qr(rescan_phone, qr_rescan.text)
			rescan_phone._handle_scanned_payload(qr_rescan.text)
			var pair_again := await wait_until(func(): return find_label(rescan_phone, "需要重新生成二维码") != null, 10000)
			var msg_texts := visible_texts(rescan_phone)
			var mentions_repair := "重新点「配对手机」" in msg_texts
			var mentions_wifi := "Wi-Fi" in msg_texts
			log_line("rescan_same_code first_page=%s pair_again_page=%s mentions_repair=%s mentions_wifi=%s" % [str(first_page), str(pair_again), str(mentions_repair), str(mentions_wifi)])
			if not first_page or not pair_again or not mentions_repair or mentions_wifi:
				fail("Phase F: 400 rescan flow wrong page/message")
			else:
				log_line("ok_rescan_400_pair_again=true")
			await screenshot("phone-repair-qr-400.png")
			await dispose(rescan_phone)
	# ============ Phase G: keychain failure -> error code + re-sign hint + continue without saving ============
	if pc != null and is_instance_valid(pc):
		if FileAccess.file_exists(ProjectSettings.globalize_path("user://capture_connection.json")):
			DirAccess.remove_absolute(ProjectSettings.globalize_path("user://capture_connection.json"))
		var qr_key := await pc_generate_qr(pc)
		if not qr_key.is_empty():
			var fail_keychain := FileKeychain.new("", -34018)
			var key_phone := await new_phone(fail_keychain, FixtureBridge.new())
			var key_code_page := await phone_scan_qr(key_phone, qr_key.text)
			await press_button(find_button(key_phone, "短码一致"))
			var key_fail_page := await wait_until(func(): return find_label(key_phone, "无法保存配对信息") != null, 8000)
			var key_texts := visible_texts(key_phone)
			var key_code_shown := "-34018" in key_texts
			var ressign_shown := "重新签名" in key_texts
			var continue_btn := find_button(key_phone, "本次先用，不保存")
			var key_retry_btn := find_button(key_phone, "重试保存")
			await screenshot("phone-keychain-failure.png")
			log_line("keychain_failure page=%s code_shown=%s ressign_hint=%s continue_btn=%s retry_btn=%s" % [str(key_fail_page), str(key_code_shown), str(ressign_shown), str(continue_btn != null), str(key_retry_btn != null)])
			var key_continue_ok := false
			if key_fail_page and key_code_shown and ressign_shown and continue_btn != null and key_retry_btn != null:
				await press_button(continue_btn)
				key_continue_ok = await wait_until(func(): return find_label(key_phone, "房间清单") != null and key_phone.state.rooms.size() == ROOM_COUNT, 5000)
				log_line("keychain_continue_without_save room_list=%s rooms=%d settings_exists=%s" % [str(key_continue_ok), key_phone.state.rooms.size(), str(FileAccess.file_exists(ProjectSettings.globalize_path("user://capture_connection.json")))])
			var key_settings_exists := FileAccess.file_exists(ProjectSettings.globalize_path("user://capture_connection.json"))
			log_line("keychain_continue_saved_settings=%s" % str(key_settings_exists))
			if not key_continue_ok or not key_code_page or key_settings_exists:
				fail("Phase G: keychain failure continue flow failed")
			else:
				log_line("ok_keychain_failure_continue=true")
			await dispose(key_phone)
	# ============ Phase H: home selection shows names (not ids); peer_resolve_failed + retry re-resolves ============
	var names_phone := await new_phone(FileKeychain.new(key_path + "-names"), FixtureBridge.new())
	var stub := StubClient.new()
	stub.selected_name = "二号家庭"
	names_phone._pairing = stub
	var one_host: Array[String] = ["localhost"]
	names_phone._pending_hosts = one_host
	names_phone._pending_qr = (qr_a.decoded.qr as Dictionary).duplicate() if not qr_a.is_empty() else {}
	names_phone._pending_device = "names-device"
	names_phone._fetch_homes_and_rooms("token")
	var selection_ready := await wait_until(func(): return find_label(names_phone, "选择家庭") != null, 3000)
	var selection_texts := visible_texts(names_phone)
	var names_ok := selection_ready and "一号家庭" in selection_texts and "二号家庭" in selection_texts and "h1" not in selection_texts and "h2" not in selection_texts
	log_line("home_selection names=%s ids_hidden=%s" % [str(names_ok), str("h1" not in selection_texts and "h2" not in selection_texts)])
	await screenshot("phone-home-selection-names.png")
	if not names_ok:
		fail("Phase H: home selection shows ids or missing names")
	else:
		log_line("ok_home_selection_names=true")
	# missing name fallback (no PC change): shows 未命名家庭, never id
	stub.selected_name = ""
	names_phone._fetch_homes_and_rooms("token")
	await wait_until(func(): return find_label(names_phone, "选择家庭") != null and "未命名家庭" in visible_texts(names_phone), 3000)
	var unnamed_ok := "未命名家庭" in visible_texts(names_phone) and "h2" not in visible_texts(names_phone)
	log_line("home_unnamed_fallback=%s" % str(unnamed_ok))
	if not unnamed_ok:
		fail("Phase H: unnamed home fallback failed")
	await dispose(names_phone)
	# peer resolve failed + retry really re-parses
	var fake_bonjour := FakeBonjour.new()
	var peer_phone := await new_phone(FileKeychain.new(key_path + "-peer"), FixtureBridge.new(), fake_bonjour)
	fake_bonjour.peer_resolve_failed.emit("peer-1", 3002)
	peer_phone._show_no_host()
	await frames(2)
	var resolve_msg_ok := find_label_contains(peer_phone, "解析电脑地址失败（错误码 3002）") != null
	peer_phone._pending_qr = (qr_a.decoded.qr as Dictionary).duplicate() if not qr_a.is_empty() else {}
	peer_phone._pending_payload_host = ""
	var no_hosts: Array[String] = []
	peer_phone._pending_hosts = no_hosts
	peer_phone._pending_wrap = {}
	var before_stop := fake_bonjour.stop_count
	var before_start := fake_bonjour.start_count
	peer_phone._retry_scan_host()
	var retry_resolved := await wait_until(func(): return fake_bonjour.start_count > before_start, 1500)
	await wait_until(func(): return find_label(peer_phone, "还没有找到电脑") != null, 5000)
	log_line("peer_resolve_failed msg=%s restart_stop=%d->%d restart_start=%d->%d no_host_page=%s" % [str(resolve_msg_ok), before_stop, fake_bonjour.stop_count, before_start, fake_bonjour.start_count, str(find_label(peer_phone, "还没有找到电脑") != null)])
	if not resolve_msg_ok or fake_bonjour.stop_count <= before_stop or fake_bonjour.start_count <= before_start:
		fail("Phase H: peer_resolve_failed/retry discovery failed")
	else:
		log_line("ok_peer_resolve_retry=true")
	await dispose(peer_phone)
	# cleanup PC
	if pc != null and is_instance_valid(pc):
		pc.queue_free()
		await frames(3)
	finish()

func MultiFirst(tried: Array, value: String) -> bool:
	return not tried.is_empty() and str(tried[0]) == value

func finish() -> void:
	var report := PackedStringArray()
	report.append_array(lines)
	if errors.is_empty():
		report.append("REAL_PC_RESULT: PASS")
	else:
		for item in errors:
			report.append("ERROR: " + item)
		report.append("REAL_PC_RESULT: FAIL")
	var text := "\n".join(report) + "\n"
	if not evidence_dir.is_empty():
		var f := FileAccess.open(evidence_dir.path_join("report-real-pc-6f27.txt"), FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.flush()
			f.close()
	print(text)
	quit(0 if errors.is_empty() else 1)
