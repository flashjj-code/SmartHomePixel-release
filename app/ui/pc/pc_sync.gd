extends Node

signal storage_failed

const Auth = preload("res://core/sync/request_auth.gd")
var uploads = {}
var auth = Auth.new()
var listener = TCPServer.new()
var port = 48271
var protocol
var options
var server
var clients = []
var session = {}
var pending = {}
var pin = ""
var paired = false
var test = true
var pc_id = ""
var der = PackedByteArray()
var broadcast = {}
var announced = ""
var hostname = ""
var startup_error = ""

func platform(req):
	var child = OS.execute_with_pipe("python",["-S",ProjectSettings.globalize_path("res://tools/pc_platform.py")])
	if child.is_empty(): return {"error":"bridge"}
	child.stdio.store_line(JSON.stringify(req))
	child.stdio.flush()
	var line = child.stdio.get_line()
	if line.is_empty(): return {"error":"bridge"}
	var result = JSON.parse_string(line)
	return result if result is Dictionary else {"error":"bridge"}

func start(ws,local_only=false):
	test = local_only
	server = ws.server
	var identity = platform({"cmd":"identity","test":test})
	if not identity.has("key") or not identity.has("cert"):
		match identity.get("error",""):
			"dependency": startup_error = "缺少配对组件，请联网后重新启动智能家居"
			"invalid": startup_error = "配对身份数据无法解析，请保留原凭据并联系维护人员"
			"credential": startup_error = "无法读取或创建配对身份，请检查 Windows 凭据管理器后重试"
			_: startup_error = "配对助手未响应，请检查 Python 并重新启动智能家居"
		return false
	var cert = X509Certificate.new()
	var key = CryptoKey.new()
	if cert.load_from_string(identity.cert)!=OK or key.load_from_string(identity.key)!=OK:
		startup_error = "配对证书或密钥无法加载，请保留原凭据并联系维护人员"
		return false
	options = TLSOptions.server(key,cert)
	der = Marshalls.base64_to_raw(identity.cert.split("-----")[2].replace("\n","").replace("\r",""))
	pc_id = LanPairing.cert_fingerprint(der).left(16)
	hostname = "localhost" if test else identity.get("host",pc_id+".local")
	protocol = PairProtocol.new(pc_id,der)
	if test:
		if listener.listen(0,"127.0.0.1")!=OK:
			startup_error = "无法监听回环测试端口"
			return false
		port = listener.get_local_port()
		return true
	while port<=48290:
		if listener.listen(port,"*")==OK:
			broadcast = OS.execute_with_pipe("python",["-S",ProjectSettings.globalize_path("res://tools/pc_bonjour.py")])
			return true
		port+=1
	startup_error = "配对端口 48271–48290 均不可用，请检查是否重复启动"
	return false

func begin(home_id="",rooms={}):
	cancel()
	session = protocol.begin()
	var payload = LanPairing.qr_payload(pc_id,port,der,session.challenge,session.sid)
	if home_id:
		payload = {"home_id":home_id,"rooms":rooms,"qr":payload,"host":hostname}
	var encoded = platform({"cmd":"qr","data":payload})
	if not encoded.has("png"):
		cancel()
		return null
	var image = Image.new()
	if image.load_png_from_buffer(Marshalls.base64_to_raw(encoded.png))!=OK: return null
	return image

func cancel():
	if session: protocol.abort(session.sid)
	session = {}
	paired = false
	pending = {}
	pin = ""

func _process(_delta):
	if not listener.is_listening(): return
	if broadcast and OS.is_process_running(broadcast.pid):
		var txt = server.bonjour_txt(pc_id,LanPairing.cert_fingerprint(der))
		if announced!=txt.homes_ver:
			broadcast.stdio.store_line(JSON.stringify({"host":hostname,"type":LanSyncServer.SERVICE_TYPE,"port":port,"txt":txt}))
			broadcast.stdio.flush()
			announced = txt.homes_ver
	if listener.is_connection_available() and clients.size()<8:
		var tls = StreamPeerTLS.new()
		if tls.accept_stream(listener.take_connection(),options)==OK:
			clients.append({"tls":tls,"bytes":PackedByteArray(),"deadline":Time.get_ticks_msec()+6000})
	for client in clients.duplicate():
		if Time.get_ticks_msec()>client.deadline or poll_client(client):
			client.tls.disconnect_from_stream()
			clients.erase(client)

func poll_client(c):
	var tls = c.tls
	tls.poll()
	if tls.get_status()==StreamPeerTLS.STATUS_HANDSHAKING: return false
	if tls.get_status()!=StreamPeerTLS.STATUS_CONNECTED: return true
	var count = tls.get_available_bytes()
	if not count: return false
	var chunk = tls.get_data(count)
	if chunk[0]!=OK: return true
	c.bytes.append_array(chunk[1])
	if c.bytes.size()>4194304: return true
	var split = c.bytes.slice(0,16384).get_string_from_ascii().find("\r\n\r\n")
	if split<0: return c.bytes.size()>=16384
	var lines = c.bytes.slice(0,split).get_string_from_ascii().split("\r\n")
	var request = lines[0].split(" ")
	if request.size()!=3 or request[2]!="HTTP/1.1": return true
	var headers = {}
	for i in range(1,lines.size()):
		var field = lines[i].split(":",true,1)
		if field.size()!=2 or headers.has(field[0].to_lower()): return true
		headers[field[0].to_lower()] = field[1].strip_edges()
	if headers.has("transfer-encoding") or not headers.has("host"): return true
	var length = headers.get("content-length","0")
	if not length.is_valid_int() or int(length)<0: return true
	var body = c.bytes.slice(split+4)
	if body.size()<int(length): return false
	if body.size()!=int(length): return true
	var response = route(request[0],request[1],headers,body)
	var payload = JSON.stringify(response[1]).to_utf8_buffer()
	var head = "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[response[0],"OK" if response[0]<400 else "Rejected",payload.size()]
	tls.put_data(head.to_utf8_buffer()+payload)
	return true

func route(method,path,headers,body):
	var now = int(Time.get_unix_time_from_system())
	if method=="POST" and path in ["/pair/start","/pair/verify","/pair/abort"]:
		var obj = decode_object(body)
		if not obj is Dictionary: return [400,{}]
		return pair(path,obj,now)
	var id = headers.get("x-sh-device","")
	if not test and not auth.credentials.has(id) and LanSyncServer._safe_component(id):
		var result = platform({"cmd":"load","id":id})
		if result.has("error"): return [503,{"error":"credential_read_failed"}]
		if result.has("token"): auth.credentials[id] = Marshalls.base64_to_raw(result.token)
	if auth.verify_headers(method,path,headers,body,now)!="": return [401,{}]
	var versions = {}
	for home in server.homes: versions[home] = server.homes[home].version
	if method=="GET" and path=="/homes": return [200,versions]
	for home in server.homes:
		var base = "/homes/"+home
		if method=="GET" and path==base+"/map":
			var folder = server.homes[home].directory.path_join("v%d"%versions[home])
			if not FileAccess.file_exists(folder+"/manifest.json"): return [404,{}]
			var manifest = JSON.parse_string(FileAccess.get_file_as_string(folder+"/manifest.json"))
			if not manifest is Dictionary or not MapManifest.verify(folder,manifest): return [409,{}]
			var files = {}
			for item in manifest.files:
				files[item.path] = Marshalls.raw_to_base64(FileAccess.get_file_as_bytes(folder.path_join(item.path)))
			return [200,{"manifest":manifest,"files":files}]
		if method=="POST" and path.begins_with(base+"/captures/"):
			return _upload_part(home,path.trim_prefix(base+"/captures/"),id,body)
		if method=="POST" and path==base+"/captures":
			var obj = decode_object(body)
			if not obj is Dictionary: return [400,{}]
			return _store_capture(home,obj)
	return [404,{}]

func decode_object(bytes):
	var parser = JSON.new()
	return parser.data if parser.parse(bytes.get_string_from_utf8())==OK else null

func _upload_part(home: String, suffix: String, device: String, body: PackedByteArray) -> Array:
	var parts := suffix.split("/")
	if parts.is_empty() or not LanSyncServer._safe_component(parts[0]):
		return [404, {}]
	var id := parts[0]
	var scope := home + "/" + device
	var active: Dictionary = uploads.get(scope, {})
	if parts.size() == 3 and parts[1] == "chunks" and parts[2].is_valid_int():
		var offset := int(parts[2])
		if offset == 0:
			active = {"id": id, "bytes": PackedByteArray()}
		if active.get("id") != id or body.is_empty() or body.size() > CapturePackageSchema.CHUNK_BYTES:
			return [409, {}]
		var data: PackedByteArray = active.bytes
		if data.size() != offset or offset + body.size() > CapturePackageSchema.MAX_WIRE_BYTES:
			return [409, {}]
		data.append_array(body)
		active.bytes = data
		uploads[scope] = active
		return [200, {"received": data.size()}]
	if parts.size() != 2 or parts[1] != "commit" or active.get("id") != id:
		return [404, {}]
	uploads.erase(scope)
	var wire: PackedByteArray = active.bytes
	var obj: Variant = decode_object(wire)
	if not obj is Dictionary or obj.get("capture_id") != id:
		return [422, {"error": "schema"}]
	return _store_capture(home, obj)

func _store_capture(home, obj: Dictionary) -> Array:
	if not obj.get("files") is Dictionary or not obj.get("manifest") is Dictionary:
		return [400, {}]
	var files := {}
	for name in obj.files:
		files[name] = Marshalls.base64_to_raw(str(obj.files[name]))
	if files.is_empty() or not CapturePackageSchema.validate(obj.manifest, files):
		return [422, {"error": "schema"}]
	var preview := CapturePackageSchema.preview(files)
	if files.has(CapturePackageSchema.ROOM_JSON) or files.has(CapturePackageSchema.ROOM_VIDEO):
		if preview.is_empty() or not files.has(CapturePackageSchema.ROOM_VIDEO) or CapturePackageSchema.single_room(preview.room_id,
				files[CapturePackageSchema.ROOM_JSON], files[CapturePackageSchema.ROOM_VIDEO]).is_empty():
			return [422, {"error": "schema"}]
	if not server.accept_capture(home, str(obj.get("capture_id", "")), files):
		return [409, {}]
	return [201, {"stored": true, "preview": preview}]

func pair(path,obj,now):
	if not session or obj.get("sid")!=session.sid or now>=session.expires or paired: return [403,{}]
	if path=="/pair/abort":
		cancel()
		return [200,{}]
	if path=="/pair/start":
		var device = str(obj.get("client_device_id",""))
		var nonce = Marshalls.base64_to_raw(str(obj.get("client_nonce","")))
		if pending or nonce.size()!=16 or not LanSyncServer._safe_component(device): return [400,{}]
		pending = {"device":device,"nonce":nonce}
		pin = LanPairing.pin6(session.challenge,der,nonce)
		return [200,{"started":true}]
	if not pending: return [403,{}]
	var proof = Marshalls.base64_to_raw(str(obj.get("client_mac","")))
	var result = protocol.verify(session.sid,proof,"",pending.device,pending.nonce,now)
	if result.is_empty(): return [403,{}]
	var token = Marshalls.raw_to_base64(result.lan_bind_token)
	if not test and not platform({"cmd":"save","id":pending.device,"token":token}).get("ok",false):
		cancel()
		storage_failed.emit()
		return [503,{"error":"credential_save_failed"}]
	auth.credentials[pending.device] = result.lan_bind_token
	paired = true
	return [200,{"lan_bind_token":token,"server_mac":Marshalls.raw_to_base64(result.server_mac)}]

func _exit_tree():
	if broadcast: broadcast.stdio.close()
	listener.stop()
	for c in clients: c.tls.disconnect_from_stream()
