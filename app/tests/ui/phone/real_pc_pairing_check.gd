extends SceneTree

# Real PC-service pairing acceptance (run on Windows from an isolated worktree):
#   $env:APPDATA = "<temp>/appdata"; $env:PYTHONPATH = "<temp>/pylibs"
#   godot --path app --rendering-driver opengl3 --position -32000,-32000 \
#     -s res://tests/ui/phone/real_pc_pairing_check.gd -- --capture --report=<path>
# The PC side is the real app/pc.tscn + pc_use_mode/pc_sync/pc_platform code with
# data_root inside the isolated APPDATA temp tree (test/local-only mode: ephemeral
# identity, loopback listener, no Windows Credential Manager access).
const Sync = preload("res://ui/capture/capture_sync.gd")
const Pair = preload("res://core/sync/lan_pairing.gd")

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

func run() -> void:
	var report_path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
	root.size = Vector2i(390, 844)
	change_scene_to_file("res://main.tscn")
	await scene_changed
	await frames(4)
	var capture: Control = current_scene.get_node_or_null("Capture")
	if capture == null:
		fail("Capture node missing")
		finish(report_path)
		return
	log_line("os=" + OS.get_name() + " user_data=" + OS.get_user_data_dir())
	log_line("capture_ready=true")
	# Isolated temp PC workspace inside the isolated Godot user data directory.
	var pc_root := "user://pc-real-iso"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(pc_root))
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = pc_root
	root.add_child(pc)
	await frames(6)
	if pc.ws == null:
		fail("real PC workspace not ready")
		finish(report_path)
		return
	log_line("pc_scene=res://pc.tscn data_root=" + pc_root + " components_ready=" + str(pc.components_ready) + " connection_null=" + str(pc.connection == null))
	# Import a deterministic temporary family/room catalog into the isolated workspace.
	var imported: bool = pc.ws.import_catalog({"name": "隔离测试家庭", "rooms": {"living": "客厅", "bedroom": "卧室"}, "devices": []})
	log_line("pc_import_catalog=" + str(imported) + " home_id=" + str(pc.ws.home.home_id))
	var rooms: Array = pc.ws.rooms()
	var room_map := {}
	for row in rooms:
		room_map[str(row.room_id)] = str(row.name)
	log_line("pc_rooms=" + JSON.stringify(room_map))
	var published: bool = await pc.ws.publish()
	log_line("pc_publish=" + str(published) + " map_version=" + str(pc.ws.home.map_version))
	# Drive the real PC pairing entry (real UI button if present, otherwise same method).
	var pair_button := find_button(pc, "配对手机")
	if pair_button != null:
		log_line("pc_pair_entry=ui_button")
		pair_button.pressed.emit()
	else:
		log_line("pc_pair_entry=method_pair_phone")
		pc.pair_phone()
	var ready := await wait_until(func(): return pc.link != null and pc.link.session is Dictionary and not pc.ui.modal.find_children("*", "TextureRect", true, false).is_empty(), 8000)
	if not ready:
		fail("PC pairing QR not generated")
		finish(report_path)
		return
	var texture_rect: TextureRect = pc.ui.modal.find_children("*", "TextureRect", true, false)[0]
	var qr_image: Image = texture_rect.texture.get_image()
	var qr_png := ProjectSettings.globalize_path("user://real-pc-qr.png")
	qr_image.save_png(qr_png)
	log_line("pc_qr_image=" + qr_png + " size=" + str(qr_image.get_size()) + " link_test_mode=" + str(pc.link.test) + " listen_port=" + str(pc.link.port))
	if not pc.link.test:
		fail("PC pairing service did not start in isolated local_only/test mode")
		finish(report_path)
		return
	# Decode the actual PC QR image using the external decoder (zxing-cpp + Pillow).
	var qr_text_path := ProjectSettings.globalize_path("user://real-pc-qr.txt")
	var decode_code := "import sys, zxingcpp; from PIL import Image; r=zxingcpp.read_barcode(Image.open(sys.argv[1])); open(sys.argv[2],'w',encoding='utf-8').write(r.text if r else '')"
	var output: Array = []
	var decode_exit := OS.execute("python", ["-c", decode_code, qr_png, qr_text_path], output)
	var qr_text := FileAccess.get_file_as_string(qr_text_path).strip_edges() if FileAccess.file_exists(qr_text_path) else ""
	log_line("qr_decode_exit=" + str(decode_exit) + " qr_text_len=" + str(qr_text.length()))
	var decoded: Variant = JSON.parse_string(qr_text)
	if not decoded is Dictionary or not decoded.get("qr") is Dictionary:
		fail("decoded actual PC QR is not the wrapped pairing payload")
		finish(report_path)
		return
	log_line("decoded_home_id=" + str(decoded.get("home_id", "")) + " decoded_rooms=" + JSON.stringify(decoded.get("rooms", {})) + " decoded_host=" + str(decoded.get("host", "")))
	log_line("decoded_qr_fields=" + JSON.stringify(decoded.qr.keys()))
	# Phone production flow: feed the decoded PC QR string into the production handler.
	capture._bridge = FixtureBridge.new()
	capture._keychain = FixtureKeychain.new()
	capture._show_entry()
	await frames(2)
	capture._on_qr_scanned(qr_text)
	var code_button: Button = null
	var end := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < end:
		await process_frame
		code_button = find_button(capture, "短码一致")
		if code_button != null:
			break
	if code_button == null:
		fail("phone flow did not reach 6-digit short-code page")
		finish(report_path)
		return
	await frames(2)
	var code_label: Label = null
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree() and node.text.length() == 6 and node.text.is_valid_int():
			code_label = node
			break
	var phone_code := code_label.text if code_label != null else ""
	log_line("phone_code=" + phone_code)
	# Wait for real PC UI to show its short code, then compare phone + PC UI + protocol pin.
	var pc_pin_ready := await wait_until(func(): return pc.link.pin.length() == 6 and pc.pin_label != null and pc.link.pin in str(pc.pin_label.text).replace(" ", ""), 8000)
	log_line("pc_link_pin=" + pc.link.pin + " pc_ui_pin_label=" + (str(pc.pin_label.text) if pc.pin_label != null else "<null>") + " pc_pin_ready=" + str(pc_pin_ready))
	var expected_pin := Pair.pin6(pc.link.session.challenge, pc.link.der, pc.link.pending.nonce)
	if not pc_pin_ready or phone_code.length() != 6 or phone_code != pc.link.pin or pc.link.pin != expected_pin:
		fail("6-digit short code mismatch between phone, PC UI and protocol")
		finish(report_path)
		return
	log_line("ok_short_code_match=true")
	# Tap 短码一致 -> production CaptureSync TLS /pair/verify against the real PC service.
	code_button.pressed.emit()
	var room_list_ready := await wait_until(func(): return find_label(capture, "房间清单") != null, 12000)
	if not room_list_ready:
		fail("phone flow did not reach room list after pairing")
		finish(report_path)
		return
	await frames(2)
	var pc_notice := str(pc.ui.toast.text) if pc.ui.toast != null else ""
	var pc_modal_visible := bool(pc.ui.modal.visible)
	log_line("pc_after_pair_notice=" + pc_notice + " pc_modal_visible=" + str(pc_modal_visible) + " pc_link_session_empty=" + str(pc.link.session.is_empty()))
	if pc_notice != "手机已配对" or pc_modal_visible:
		fail("real PC UI did not report phone paired")
		finish(report_path)
		return
	log_line("ok_paired=true")
	var label_texts: Array[String] = []
	for node in capture.find_children("*", "Label", true, false):
		if node is Label and node.is_visible_in_tree():
			label_texts.append(node.text)
	log_line("phone_room_labels=" + JSON.stringify(label_texts))
	# Verify token was saved (fixture keychain substitutes iOS Keychain on Windows) and
	# the saved settings contain host/home_id/rooms/device/token account.
	var settings_path := ProjectSettings.globalize_path("user://capture_connection.json")
	var settings_ok := FileAccess.file_exists(settings_path)
	var settings: Dictionary = {}
	if settings_ok:
		var parsed_settings: Variant = JSON.parse_string(FileAccess.get_file_as_string(settings_path))
		if parsed_settings is Dictionary:
			settings = parsed_settings
	var account := str(settings.get("device", ""))
	var saved_token := str(capture._keychain.data.get(account, ""))
	log_line("settings_exists=" + str(settings_ok) + " settings_home_id=" + str(settings.get("home_id", "")) + " settings_host=" + str(settings.get("host", "")) + " settings_rooms=" + JSON.stringify(settings.get("rooms", {})) + " token_account=" + account + " token_saved_len=" + str(saved_token.length()))
	if not settings_ok or saved_token.length() < 40 or not settings.get("rooms") is Dictionary or settings.rooms.is_empty():
		fail("token or room settings not saved after pairing")
		finish(report_path)
		return
	log_line("ok_token_saved=true")
	# Use the saved token through a fresh CaptureSync instance to read /homes and /map.
	var restored = Sync.new()
	root.add_child(restored)
	var configured: bool = restored.configure(str(settings.get("host", "")), settings.get("qr", {}), str(settings.get("device", "")))
	var token_restored: bool = configured and restored.restore_token(saved_token)
	var homes: Dictionary = await restored.fetch_homes()
	log_line("token_restore=" + str(token_restored) + " signed_homes=" + JSON.stringify(homes) + " fetch_err=" + restored.last_error)
	var home_id := str(settings.get("home_id", ""))
	var api_rooms: Dictionary = await restored.fetch_rooms(home_id)
	log_line("signed_rooms_err=" + restored.last_error + " signed_rooms=" + JSON.stringify(api_rooms))
	if not token_restored or homes.is_empty() or not homes.has(home_id):
		fail("saved token could not read /homes from real PC service")
		finish(report_path)
		return
	log_line("ok_signed_homes=true")
	# Room list must include the actual PC workspace rooms (from the real PC QR payload).
	var expected_names: Array = room_map.values()
	var shown := true
	for name in expected_names:
		if find_label(capture, str(name)) == null:
			shown = false
			fail("room list missing actual PC room: " + str(name))
	if shown:
		log_line("ok_room_list_from_real_pc=true")
	# Enter capture page through production code (scan page uses fixture bridge on Windows).
	var shoot := find_button(capture, "拍摄")
	if shoot != null:
		shoot.pressed.emit()
		await frames(8)
		var after_labels: Array[String] = []
		for node in capture.find_children("*", "Label", true, false):
			if node is Label and node.is_visible_in_tree():
				after_labels.append(node.text)
		var after_buttons: Array[String] = []
		for node in capture.find_children("*", "Button", true, false):
			if node is Button and node.is_visible_in_tree():
				after_buttons.append(node.text)
		log_line("capture_labels=" + JSON.stringify(after_labels) + " capture_buttons=" + JSON.stringify(after_buttons))
		var scanning_ok := find_label(capture, str(expected_names[0])) != null and find_button(capture, "完成") != null
		log_line("capture_entry=" + str(scanning_ok))
		if not scanning_ok:
			fail("did not enter capture page")
	# Cleanup isolated PC UI so editor locks are released.
	pc.free()
	await frames(2)
	finish(report_path)

func finish(report_path: String) -> void:
	var report := PackedStringArray()
	report.append_array(lines)
	if errors.is_empty():
		report.append("REAL_PC_RESULT: PASS")
	else:
		for item in errors:
			report.append("ERROR: " + item)
		report.append("REAL_PC_RESULT: FAIL")
	var text := "\n".join(report) + "\n"
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file != null:
			file.store_string(text)
			file.flush()
			file.close()
	print(text)
	quit(0 if errors.is_empty() else 1)
