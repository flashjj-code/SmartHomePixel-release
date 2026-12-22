extends Node

const Pair = preload("res://core/sync/lan_pairing.gd")
const Protocol = preload("res://core/sync/pair_protocol.gd")
const Schema = preload("res://core/schema/capture_package_schema.gd")
const Server = preload("res://core/sync/lan_sync_server.gd")
var _url := ""
var _tls: TLSOptions
var _device := ""
var _token := PackedByteArray()
var _qr := {}
var _nonce := PackedByteArray()
var _pair_started := false
var last_response := Vector2i(-1, -1)

func configure(host: String, qr: Dictionary, device: String) -> bool:
	_url = ""
	_token = PackedByteArray()
	_pair_started = false
	var hostname := RegEx.new()
	hostname.compile("^[A-Za-z0-9][A-Za-z0-9.\\-]{0,252}$")
	var port := int(qr.get("port", 0))
	_tls = Pair.tls_options_from_qr(str(qr.get("cert_der_b64", "")), host)
	if _tls == null or port < 1 or port > 65535 or not Server._safe_component(device) or hostname.search(host) == null:
		return false
	var address := host if host.is_valid_ip_address() else IP.resolve_hostname(host, IP.TYPE_IPV4)
	if address.is_empty():
		return false
	_url = "https://%s:%d" % [address, port]
	_qr = qr.duplicate()
	_device = device
	_nonce = Crypto.new().generate_random_bytes(16)
	return true

func pairing_code() -> String:
	var challenge := Marshalls.base64_to_raw(str(_qr.get("challenge", "")))
	if _url.is_empty() or challenge.size() != 32 or str(_qr.get("sid", "")).is_empty():
		return ""
	return Pair.pin6(challenge, Marshalls.base64_to_raw(_qr.cert_der_b64), _nonce)

func start_pairing() -> bool:
	if pairing_code().is_empty():
		return false
	if _pair_started:
		return true
	var started := await _post_json("/pair/start", {"sid": _qr.sid, "client_device_id": _device,
		"client_nonce": Marshalls.raw_to_base64(_nonce)}, 200, false)
	_pair_started = started.get("started", false)
	return _pair_started

func pair(confirmed_code: String) -> Dictionary:
	if not _pair_started or confirmed_code.is_empty() or confirmed_code != pairing_code():
		return {}
	var key := confirmed_code.to_utf8_buffer() + Marshalls.base64_to_raw(_qr.challenge)
	var proof := Protocol._hmac(key, _device.to_utf8_buffer() + _nonce + str(_qr.sid).to_utf8_buffer())
	var verified := await _post_json("/pair/verify", {"sid": _qr.sid, "client_mac": Marshalls.raw_to_base64(proof)}, 200, false)
	var token := Marshalls.base64_to_raw(str(verified.get("lan_bind_token", "")))
	var expected := Protocol._hmac(key, str(_qr.pc_id).to_utf8_buffer() + _nonce + token)
	if token.size() != 32 or not Crypto.new().constant_time_compare(expected, Marshalls.base64_to_raw(str(verified.get("server_mac", "")))):
		return {}
	_token = token
	return {"token": Marshalls.raw_to_base64(token)}

func restore_token(token_b64: String) -> bool:
	_token = Marshalls.base64_to_raw(token_b64)
	return _token.size() == 32 and not _url.is_empty()

func upload(home: String, id: String, package: Dictionary) -> Dictionary:
	if _token.size() != 32 or not Server._safe_component(home) or not Server._safe_component(id) or package.is_empty():
		return {}
	var files := {}
	for name in package.files:
		files[name] = Marshalls.raw_to_base64(package.files[name])
	var wire := JSON.stringify({"capture_id": id, "manifest": package.manifest, "files": files}).to_utf8_buffer()
	if wire.size() > Schema.MAX_WIRE_BYTES:
		return {}
	var path := "/homes/%s/captures" % home
	if wire.size() <= Schema.CHUNK_BYTES:
		return await _post(path, wire, 201, true)
	for offset in range(0, wire.size(), Schema.CHUNK_BYTES):
		var response := await _post("%s/%s/chunks/%d" % [path, id, offset],
			wire.slice(offset, offset + Schema.CHUNK_BYTES), 200, true)
		if response.get("received", -1) != mini(offset + Schema.CHUNK_BYTES, wire.size()):
			return {}
	return await _post_json("%s/%s/commit" % [path, id], {}, 201, true)

func _post_json(path: String, value: Dictionary, status: int, signed: bool) -> Dictionary:
	return await _post(path, JSON.stringify(value).to_utf8_buffer(), status, signed)

func _post(path: String, body: PackedByteArray, status: int, signed: bool) -> Dictionary:
	if _url.is_empty():
		return {}
	var headers := PackedStringArray(["Content-Type: application/octet-stream"])
	if signed:
		var timestamp := str(int(Time.get_unix_time_from_system()))
		var nonce := Crypto.new().generate_random_bytes(16).hex_encode()
		var message := "POST" + path + timestamp + nonce + Pair._sha(body).hex_encode()
		var signature := Marshalls.raw_to_base64(Protocol._hmac(_token, message.to_utf8_buffer()))
		headers.append_array(["X-SH-Device: " + _device, "X-SH-Timestamp: " + timestamp,
			"X-SH-Nonce: " + nonce, "X-SH-Sig: " + signature])
	var request := HTTPRequest.new()
	request.timeout = 15.0
	request.max_redirects = 0
	request.body_size_limit = 2 * 1024 * 1024
	add_child(request)
	request.set_tls_options(_tls)
	if request.request_raw(_url + path, headers, HTTPClient.METHOD_POST, body) != OK:
		request.queue_free()
		return {}
	var response: Array = await request.request_completed
	last_response = Vector2i(response[0], response[1])
	request.queue_free()
	if response[0] != HTTPRequest.RESULT_SUCCESS or response[1] != status:
		return {}
	var parsed: Variant = JSON.parse_string(response[3].get_string_from_utf8())
	return parsed if parsed is Dictionary else {}
