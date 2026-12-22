extends SceneTree

const Pair = preload("res://core/sync/lan_pairing.gd")
const Protocol = preload("res://core/sync/pair_protocol.gd")
const Auth = preload("res://core/sync/request_auth.gd")
const Server = preload("res://core/sync/lan_sync_server.gd")
const Schema = preload("res://core/schema/capture_package_schema.gd")
const Manifest = preload("res://core/sync/map_manifest.gd")
const PC := "0123456789abcdef"
const HOME := "home-a"
const FIX := "res://tests/fixtures/m25/"
var auth := Auth.new()
var server := Server.new()
var protocol: Protocol
var pending := {}
var uploads := {}
var data_root: String
var home := HOME
var show_pair_code := false

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var port := 48271
	data_root = "user://m25_minimal"
	var ready := "user://m25_ready.json"
	var bind_address := "127.0.0.1"
	var cert_path := FIX + "a.cert.pem"
	var key_path := FIX + "a.key.pem"
	var pc_id := PC
	var dns_sd := ""
	for arg in args:
		if arg.begins_with("--port="): port = int(arg.trim_prefix("--port="))
		if arg.begins_with("--root="): data_root = arg.trim_prefix("--root=")
		if arg.begins_with("--ready="): ready = arg.trim_prefix("--ready=")
		if arg.begins_with("--bind="): bind_address = arg.trim_prefix("--bind=")
		if arg.begins_with("--cert="): cert_path = arg.trim_prefix("--cert=")
		if arg.begins_with("--key="): key_path = arg.trim_prefix("--key=")
		if arg.begins_with("--home="): home = arg.trim_prefix("--home=")
		if arg.begins_with("--pc-id="): pc_id = arg.trim_prefix("--pc-id=")
		if arg.begins_with("--dns-sd="): dns_sd = arg.trim_prefix("--dns-sd=")
		if arg == "--show-pair-code": show_pair_code = true
	if not Server._safe_component(home) or not Server._safe_component(pc_id) or (bind_address != "127.0.0.1" and
			(cert_path.begins_with("res://") or key_path.begins_with("res://") or not show_pair_code)):
		quit(1)
		return
	var cert := X509Certificate.new()
	var key := CryptoKey.new()
	if cert.load(cert_path) != OK or key.load(key_path) != OK:
		quit(1)
		return
	var listener := TCPServer.new()
	while port >= 48271 and port <= 48290:
		if listener.listen(port, bind_address) == OK: break
		port += 1
	if not listener.is_listening():
		quit(2)
		return
	var pem := cert.save_to_string().replace("-----BEGIN CERTIFICATE-----","").replace("-----END CERTIFICATE-----","").replace("\n","").replace("\r","")
	var der := Marshalls.base64_to_raw(pem)
	if bind_address != "127.0.0.1":
		var fixture := X509Certificate.new()
		if fixture.load(FIX + "a.cert.pem") != OK or fixture.save_to_string() == cert.save_to_string():
			quit(1)
			return
	protocol = Protocol.new(pc_id,der)
	var session := protocol.begin()
	server.configure_home(home, 1, data_root)
	var file := FileAccess.open(ready, FileAccess.WRITE)
	if not file:
		quit(3)
		return
	file.store_string(JSON.stringify(Pair.qr_payload(pc_id,port,der,session.challenge,session.sid)))
	file.close()
	var advertiser := -1
	if not dns_sd.is_empty() and bind_address != "127.0.0.1":
		var registration := PackedStringArray(["-R", "SmartHomePixel " + pc_id, Server.SERVICE_TYPE, "local", str(port)])
		var txt := server.bonjour_txt(pc_id, Pair.cert_fingerprint(der))
		for name in txt:
			registration.append("%s=%s" % [name, txt[name]])
		advertiser = OS.create_process(dns_sd, registration)
		if advertiser < 0:
			print("电脑服务发现启动失败，可使用电脑地址。")
	var options := TLSOptions.server(key,cert)
	while not FileAccess.file_exists(ready+".stop") and (not auth.credentials.is_empty() or Time.get_unix_time_from_system() < session.expires):
		if listener.is_connection_available():
			_serve(listener.take_connection(), options)
		else:
			OS.delay_msec(5)
	listener.stop()
	if advertiser > 0 and OS.is_process_running(advertiser):
		OS.kill(advertiser)
	quit()

func _serve(raw: StreamPeerTCP, options: TLSOptions) -> void:
	var tls := StreamPeerTLS.new()
	if tls.accept_stream(raw, options) != OK: return
	var deadline := Time.get_ticks_msec()+5000
	var data := PackedByteArray()
	while Time.get_ticks_msec() < deadline and data.size() <= 4194304:
		tls.poll()
		if tls.get_status() == StreamPeerTLS.STATUS_HANDSHAKING:
			OS.delay_msec(1)
			continue
		if tls.get_status() != StreamPeerTLS.STATUS_CONNECTED: return
		var count := tls.get_available_bytes()
		if count == 0:
			OS.delay_msec(2)
			continue
		var packet := tls.get_data(count)
		if packet[0] != OK: return
		data.append_array(packet[1])
		var split := data.get_string_from_ascii().find("\r\n\r\n")
		if split < 0: continue
		var lines := data.slice(0,split).get_string_from_ascii().split("\r\n")
		var request := lines[0].split(" ")
		if request.size() != 3 or request[2] != "HTTP/1.1": return
		var headers := {}
		for i in range(1,lines.size()):
			var field := lines[i].split(":",true,1)
			if field.size() != 2 or headers.has(field[0].to_lower()): return
			headers[field[0].to_lower()] = field[1].strip_edges()
		if headers.has("transfer-encoding") or not headers.has("host"): return
		var length := String(headers.get("content-length","0"))
		if not length.is_valid_int() or int(length) < 0: return
		var body := data.slice(split+4)
		if body.size() < int(length): continue
		if body.size() != int(length): return
		var response := _route(request[0],request[1],headers,body)
		var payload := JSON.stringify(response[1]).to_utf8_buffer()
		var head := "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: %d\r\n\r\n" % [response[0],"OK" if response[0] < 400 else "Rejected",payload.size()]
		tls.put_data(head.to_utf8_buffer()+payload)
		tls.disconnect_from_stream()
		return

func _route(method: String, path: String, headers: Dictionary, body: PackedByteArray) -> Array:
	var now := int(Time.get_unix_time_from_system())
	var route := method+" "+path
	var pairing := route in ["POST /pair/start","POST /pair/verify"]
	if not pairing:
		var reason := auth.verify_headers(method,path,headers,body,now)
		if reason != "": return [401,{"error":reason}]
	var prefix := "/homes/" + home
	if route == "GET /homes": return [200,{home:server.homes[home].version}]
	if route == "GET " + prefix + "/map":
		var folder := data_root.path_join("v1")
		var manifest := Manifest.create(folder,Manifest._files(folder))
		var files := {}
		for item in manifest.files:
			files[item.path] = Marshalls.raw_to_base64(FileAccess.get_file_as_bytes(folder.path_join(item.path)))
		return [200,{"manifest":manifest,"files":files}]
	var capture_path := prefix + "/captures"
	if method == "POST" and path.begins_with(capture_path + "/"):
		return _upload_part(path.trim_prefix(capture_path + "/"), str(headers["x-sh-device"]), body)
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not json.data is Dictionary: return [400,{}]
	var obj: Dictionary = json.data
	if pairing:
		var sid := str(obj.get("sid",""))
		if not protocol.sessions.has(sid): return [403,{}]
		if route == "POST /pair/start":
			var device := str(obj.get("client_device_id",""))
			var nonce := Marshalls.base64_to_raw(str(obj.get("client_nonce","")))
			if obj.size()!=3 or nonce.size()!=16 or device.is_empty() or pending.has(sid): return [400,{}]
			pending[sid] = {"device":device,"nonce":nonce}
			if show_pair_code:
				print("配对短码 ", Pair.pin6(protocol.sessions[sid].challenge, protocol.cert_der, nonce))
			return [200,{"started":true}]
		if obj.size()!=2 or not obj.has("client_mac") or not pending.has(sid): return [400,{}]
		var state: Dictionary = pending[sid]
		var result := protocol.verify(sid,Marshalls.base64_to_raw(str(obj.client_mac)),"",state.device,state.nonce,now)
		if result.is_empty(): return [403,{"error":protocol.last_error}]
		pending.erase(sid)
		auth.credentials[state.device] = result.lan_bind_token
		return [200,{"lan_bind_token":Marshalls.raw_to_base64(result.lan_bind_token),"server_mac":Marshalls.raw_to_base64(result.server_mac)}]
	if route == "POST " + capture_path:
		return _store_capture(obj)
	return [404,{}]

func _upload_part(suffix: String, device: String, body: PackedByteArray) -> Array:
	var parts := suffix.split("/")
	if parts.is_empty() or not Server._safe_component(parts[0]):
		return [404, {}]
	var id := parts[0]
	var active: Dictionary = uploads.get(device, {})
	if parts.size() == 3 and parts[1] == "chunks" and parts[2].is_valid_int():
		var offset := int(parts[2])
		if offset == 0:
			active = {"id": id, "bytes": PackedByteArray()}
		if active.get("id") != id or body.is_empty() or body.size() > Schema.CHUNK_BYTES:
			return [409, {}]
		var data: PackedByteArray = active.bytes
		if data.size() != offset or offset + body.size() > Schema.MAX_WIRE_BYTES:
			return [409, {}]
		data.append_array(body)
		active.bytes = data
		uploads[device] = active
		return [200, {"received": data.size()}]
	if parts.size() != 2 or parts[1] != "commit" or active.get("id") != id:
		return [404, {}]
	uploads.erase(device)
	var wire: PackedByteArray = active.bytes
	var obj: Variant = JSON.parse_string(wire.get_string_from_utf8())
	if not obj is Dictionary or obj.get("capture_id") != id:
		return [422, {"error": "schema"}]
	return _store_capture(obj)

func _store_capture(obj: Dictionary) -> Array:
	if not obj.get("files") is Dictionary or not obj.get("manifest") is Dictionary:
		return [400, {}]
	var files := {}
	for name in obj.files:
		files[name] = Marshalls.base64_to_raw(str(obj.files[name]))
	if files.is_empty() or not Schema.validate(obj.manifest, files):
		return [422, {"error": "schema"}]
	var preview := Schema.preview(files)
	if files.has(Schema.ROOM_JSON) or files.has(Schema.ROOM_VIDEO):
		if preview.is_empty() or not files.has(Schema.ROOM_VIDEO) or Schema.single_room(preview.room_id,
				files[Schema.ROOM_JSON], files[Schema.ROOM_VIDEO]).is_empty():
			return [422, {"error": "schema"}]
	if not server.accept_capture(home, str(obj.get("capture_id", "")), files):
		return [409, {}]
	return [201, {"stored": true, "preview": preview}]
