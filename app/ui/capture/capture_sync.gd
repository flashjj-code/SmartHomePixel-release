extends Node

const Pair = preload("res://core/sync/lan_pairing.gd")
const Protocol = preload("res://core/sync/pair_protocol.gd")
const Schema = preload("res://core/schema/capture_package_schema.gd")
const Server = preload("res://core/sync/lan_sync_server.gd")
const ATTEMPT_TIMEOUT := 4.0
const UPLOAD_TIMEOUT := 15.0
const RESOLVE_TIMEOUT_MS := 4000

signal attempt(address: String, index: int, total: int)

var _host_candidates: Array[String] = []
var _address_override: Array[String] = []
var _override_tls_name := ""
var _endpoints: Array[Dictionary] = []
var _endpoints_resolved := false
var _active_index := -1
var _device := ""
var _token := PackedByteArray()
var _qr := {}
var _nonce := PackedByteArray()
var _pair_started := false
var last_response := Vector2i(-1, -1)
var last_error := ""
var last_status := 0
var last_body := {}
var last_attempts := 0
var last_addresses_tried: Array[String] = []

func configure(host: String, qr: Dictionary, device: String) -> bool:
	return configure_hosts([host], qr, device)

func configure_hosts(hosts: Array, qr: Dictionary, device: String) -> bool:
	_address_override = []
	_override_tls_name = ""
	if not _reset(qr, device):
		return false
	var hostname := RegEx.new()
	hostname.compile("^[A-Za-z0-9][A-Za-z0-9.\\-]{0,252}$")
	for raw in hosts:
		var host := str(raw).strip_edges().trim_suffix(".")
		if host.is_empty():
			continue
		if not host.is_valid_ip_address() and hostname.search(host) == null:
			continue
		if not _host_candidates.has(host):
			_host_candidates.append(host)
	return not _host_candidates.is_empty()

func configure_addresses(addresses: Array, qr: Dictionary, device: String, tls_name: String) -> bool:
	if not _reset(qr, device):
		return false
	var name := tls_name.strip_edges().trim_suffix(".")
	if name.is_empty():
		return false
	_override_tls_name = name
	for raw in addresses:
		var address := str(raw).strip_edges()
		if address.is_valid_ip_address() and not _address_override.has(address):
			_address_override.append(address)
	return not _address_override.is_empty()

func _reset(qr: Dictionary, device: String) -> bool:
	_host_candidates.clear()
	_address_override.clear()
	_override_tls_name = ""
	_endpoints.clear()
	_endpoints_resolved = false
	_active_index = -1
	_token = PackedByteArray()
	_pair_started = false
	last_error = ""
	last_status = 0
	last_body = {}
	last_attempts = 0
	last_addresses_tried.clear()
	var port := int(qr.get("port", 0))
	if Pair.tls_options_from_qr(str(qr.get("cert_der_b64", "")), "localhost") == null:
		return false
	if port < 1 or port > 65535 or not Server._safe_component(device):
		return false
	_qr = qr.duplicate()
	_device = device
	_nonce = Crypto.new().generate_random_bytes(16)
	return true

func pairing_code() -> String:
	var challenge := Marshalls.base64_to_raw(str(_qr.get("challenge", "")))
	if challenge.size() != 32 or str(_qr.get("sid", "")).is_empty() or str(_qr.get("cert_der_b64", "")).is_empty():
		return ""
	return Pair.pin6(challenge, Marshalls.base64_to_raw(_qr.cert_der_b64), _nonce)

func start_pairing() -> bool:
	if pairing_code().is_empty():
		last_error = "invalid_qr"
		return false
	if _pair_started:
		return true
	var started := await _post_json("/pair/start", {"sid": _qr.sid, "client_device_id": _device,
		"client_nonce": Marshalls.raw_to_base64(_nonce)}, 200, false)
	var had_network_error := last_status == 0 or last_error == "unreachable"
	if not bool(started.get("started", false)) and had_network_error:
		await get_tree().create_timer(0.3).timeout
		started = await _post_json("/pair/start", {"sid": _qr.sid, "client_device_id": _device,
			"client_nonce": Marshalls.raw_to_base64(_nonce)}, 200, false)
	_pair_started = bool(started.get("started", false))
	if not _pair_started:
		if last_status == 400:
			if had_network_error:
				# The first request may have reached the PC and set pending before
				# its response was lost; the same device and nonce are registered.
				_pair_started = true
				last_error = ""
				return true
			last_error = "pair_started"
		elif last_status == 403:
			last_error = "expired"
		elif last_error.is_empty():
			last_error = "connect_failed"
	return _pair_started

func pair(confirmed_code: String) -> Dictionary:
	if not _pair_started or confirmed_code.is_empty() or confirmed_code != pairing_code():
		last_error = "code_mismatch"
		return {}
	var key := confirmed_code.to_utf8_buffer() + Marshalls.base64_to_raw(_qr.challenge)
	var proof := Protocol._hmac(key, _device.to_utf8_buffer() + _nonce + str(_qr.sid).to_utf8_buffer())
	var verified := await _post_json("/pair/verify", {"sid": _qr.sid, "client_mac": Marshalls.raw_to_base64(proof)}, 200, false)
	if verified.is_empty():
		if last_status == 403:
			last_error = str(last_body.get("error", "bad_mac"))
		elif last_status == 400:
			last_error = "pair_started"
		elif last_status == 503:
			last_error = str(last_body.get("error", "credential_save_failed"))
		elif last_error.is_empty():
			last_error = "connect_failed"
		return {}
	var token := Marshalls.base64_to_raw(str(verified.get("lan_bind_token", "")))
	var expected := Protocol._hmac(key, str(_qr.pc_id).to_utf8_buffer() + _nonce + token)
	if token.size() != 32 or not Crypto.new().constant_time_compare(expected, Marshalls.base64_to_raw(str(verified.get("server_mac", "")))):
		last_error = "server_proof"
		return {}
	_token = token
	return {"token": Marshalls.raw_to_base64(token)}

func restore_token(token_b64: String) -> bool:
	_token = Marshalls.base64_to_raw(token_b64)
	return _token.size() == 32 and not _qr.is_empty() and (not _host_candidates.is_empty() or not _address_override.is_empty())

func reset_endpoints() -> void:
	for host in _host_candidates:
		IP.clear_cache(host)
	_endpoints.clear()
	_endpoints_resolved = false
	_active_index = -1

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

func fetch_homes() -> Dictionary:
	var homes := await _get_signed("/homes", 200)
	if homes.is_empty() and last_error.is_empty():
		last_error = "no_homes"
	return homes

func fetch_home_meta(home: String) -> Dictionary:
	if not Server._safe_component(home):
		last_error = "bad_home"
		return {}
	var package := await _get_signed("/homes/%s/map" % home, 200)
	if package.is_empty() or not package.get("files") is Dictionary:
		if last_error.is_empty():
			last_error = "no_map"
		return {}
	var raw := Marshalls.base64_to_raw(str(package.files.get("house.json", "")))
	if raw.is_empty():
		last_error = "no_house"
		return {}
	var house: Variant = JSON.parse_string(raw.get_string_from_utf8())
	if not house is Dictionary:
		last_error = "bad_house"
		return {}
	var rooms := {}
	for floor in house.get("floors", []):
		if not floor is Dictionary:
			continue
		for room in floor.get("rooms", []):
			if not room is Dictionary:
				continue
			var id := str(room.get("room_id", ""))
			var title := str(room.get("name", "")).strip_edges()
			if Server._safe_component(id) and not title.is_empty():
				rooms[id] = title
	if rooms.is_empty():
		last_error = "no_rooms"
		return {}
	var home_name := str(house.get("home_name", house.get("name", ""))).strip_edges()
	return {"name": home_name, "rooms": rooms}

func fetch_rooms(home: String) -> Dictionary:
	var meta := await fetch_home_meta(home)
	return meta.get("rooms", {})

func check_connection() -> bool:
	last_error = ""
	var homes := await fetch_homes()
	return not homes.is_empty()

func _ensure_endpoints() -> void:
	if _endpoints_resolved:
		return
	var entries: Array = []
	if not _address_override.is_empty():
		for address in _address_override:
			entries.append({"address": address, "server_name": _override_tls_name})
	else:
		for host in _host_candidates:
			var resolved: Array[String] = []
			if host.is_valid_ip_address():
				resolved.append(host)
			else:
				resolved = await _resolve_host_async(host)
			for address in resolved:
				entries.append({"address": address, "server_name": host})
	var local := IP.get_local_addresses()
	var scored: Array = []
	for i in range(entries.size()):
		var entry: Dictionary = entries[i]
		var address := str(entry.address)
		if address.is_empty():
			continue
		scored.append({"entry": entry, "score": _address_score(address, local), "order": i})
	scored.sort_custom(func(a, b):
		if a.score != b.score:
			return a.score < b.score
		return a.order < b.order)
	var port := int(_qr.get("port", 0))
	var cert := str(_qr.get("cert_der_b64", ""))
	var seen := {}
	var found: Array[Dictionary] = []
	for item in scored:
		var entry: Dictionary = item.entry
		var address := str(entry.address)
		var server_name := str(entry.server_name)
		var key := address + "|" + str(port) + "|" + server_name
		if seen.has(key):
			continue
		seen[key] = true
		var tls := Pair.tls_options_from_qr(cert, server_name)
		if tls == null:
			continue
		var url_host := address
		if ":" in address and not address.begins_with("["):
			url_host = "[" + address + "]"
		found.append({"url": "https://%s:%d" % [url_host, port], "tls": tls,
			"address": address, "server_name": server_name})
	# 解析结果为空不缓存，下次请求重新解析。
	_endpoints = found
	_endpoints_resolved = not found.is_empty()
	_active_index = 0 if _endpoints_resolved else -1

func _resolve_host_async(host: String) -> Array[String]:
	var result: Array[String] = []
	if host == "localhost":
		result.append("127.0.0.1")
		return result
	for ip_type in [IP.TYPE_IPV4, IP.TYPE_ANY]:
		var item := IP.resolve_hostname_queue_item(host, ip_type)
		if item == IP.RESOLVER_INVALID_ID:
			continue
		var started := Time.get_ticks_msec()
		var done := false
		while Time.get_ticks_msec() - started < RESOLVE_TIMEOUT_MS:
			var state := IP.get_resolve_item_status(item)
			if state == IP.RESOLVER_STATUS_DONE:
				done = true
				break
			if state == IP.RESOLVER_STATUS_ERROR:
				break
			await get_tree().process_frame
		if done:
			var addresses: PackedStringArray = IP.get_resolve_item_addresses(item)
			if addresses.is_empty():
				var single := IP.get_resolve_item_address(item)
				if not single.is_empty():
					addresses = PackedStringArray([single])
			for address in addresses:
				var clean := str(address).strip_edges()
				if clean.is_empty():
					continue
				if not clean.is_valid_ip_address():
					continue
				if not result.has(clean):
					result.append(clean)
		IP.erase_resolve_item(item)
		if not result.is_empty():
			break
	if result.is_empty() and not host.is_valid_ip_address():
		# Queue resolver unavailable/timed out: resolve in a worker thread so the UI
		# thread keeps running while DNS/mDNS is queried.
		var thread := Thread.new()
		var started := thread.start(func() -> PackedStringArray:
			return IP.resolve_hostname_addresses(host, IP.TYPE_IPV4))
		if started == OK:
			while thread.is_alive():
				await get_tree().process_frame
			var fallback: Variant = thread.wait_to_finish()
			if fallback is PackedStringArray:
				for address in fallback:
					var clean := str(address).strip_edges()
					if clean.is_valid_ip_address() and not result.has(clean):
						result.append(clean)
	return result

static func order_addresses(addresses: Array, local_ips: Array) -> Array[String]:
	var local := PackedStringArray()
	for ip in local_ips:
		local.append(str(ip))
	var scored: Array = []
	for i in range(addresses.size()):
		var address := str(addresses[i]).strip_edges()
		if address.is_empty():
			continue
		scored.append({"address": address, "score": _address_score(address, local), "order": i})
	scored.sort_custom(func(a, b):
		if a.score != b.score:
			return a.score < b.score
		return a.order < b.order)
	var ordered: Array[String] = []
	for item in scored:
		if not ordered.has(item.address):
			ordered.append(item.address)
	return ordered

static func _address_score(address: String, local_ips: PackedStringArray) -> int:
	if ":" in address:
		return 5
	if _same_subnet(address, local_ips):
		return 0
	if _is_private_v4(address):
		return 1
	if address.begins_with("127."):
		return 2
	if address.begins_with("169.254."):
		return 3
	return 4

static func _same_subnet(address: String, local_ips: PackedStringArray) -> bool:
	if not address.contains("."):
		return false
	var prefix := address.get_slice(".", 3)
	if prefix.count(".") != 2:
		return false
	var head := ".".join([address.get_slice(".", 0), address.get_slice(".", 1), address.get_slice(".", 2)])
	for ip in local_ips:
		var clean := str(ip)
		if not clean.contains(".") or clean.begins_with("127.") or clean.begins_with("169.254."):
			continue
		var other := ".".join([clean.get_slice(".", 0), clean.get_slice(".", 1), clean.get_slice(".", 2)])
		if head == other and head != "":
			return true
	return false

static func _is_private_v4(address: String) -> bool:
	if address.begins_with("10.") or address.begins_with("192.168."):
		return true
	if address.begins_with("172."):
		var second := address.get_slice(".", 1)
		if second.is_valid_int() and int(second) >= 16 and int(second) <= 31:
			return true
	return false

func _post_json(path: String, value: Dictionary, status: int, signed: bool) -> Dictionary:
	return await _post(path, JSON.stringify(value).to_utf8_buffer(), status, signed)

func _post(path: String, body: PackedByteArray, status: int, signed: bool) -> Dictionary:
	return await _request(HTTPClient.METHOD_POST, path, body, status, signed)

func _get_signed(path: String, status: int) -> Dictionary:
	var result := await _request(HTTPClient.METHOD_GET, path, PackedByteArray(), status, true)
	if result.is_empty() and last_status == 0 and last_error == "unreachable":
		await get_tree().create_timer(0.3).timeout
		result = await _request(HTTPClient.METHOD_GET, path, PackedByteArray(), status, true)
	return result

func _request(method: int, path: String, body: PackedByteArray, status: int, signed: bool) -> Dictionary:
	last_error = ""
	last_status = 0
	last_body = {}
	last_attempts = 0
	last_addresses_tried.clear()
	await _ensure_endpoints()
	if _endpoints.is_empty():
		last_error = "unreachable"
		return {}
	# 请求途中别处可能 reset_endpoints()，本次请求用自己的副本。
	var endpoints := _endpoints.duplicate()
	var order: Array[int] = []
	if _active_index >= 0 and _active_index < endpoints.size():
		order.append(_active_index)
	for i in range(endpoints.size()):
		if i != _active_index:
			order.append(i)
	var total := order.size()
	for step in range(total):
		var idx: int = order[step]
		var endpoint: Dictionary = endpoints[idx]
		var headers := PackedStringArray(["Content-Type: application/octet-stream"])
		if signed:
			var timestamp := str(int(Time.get_unix_time_from_system()))
			var nonce := Crypto.new().generate_random_bytes(16).hex_encode()
			var method_name := "POST" if method == HTTPClient.METHOD_POST else "GET"
			var message := method_name + path + timestamp + nonce + _body_hash(body)
			var signature := Marshalls.raw_to_base64(Protocol._hmac(_token, message.to_utf8_buffer()))
			headers.append_array(["X-SH-Device: " + _device, "X-SH-Timestamp: " + timestamp,
				"X-SH-Nonce: " + nonce, "X-SH-Sig: " + signature])
		var request := HTTPRequest.new()
		request.timeout = UPLOAD_TIMEOUT if "/captures" in path else ATTEMPT_TIMEOUT
		request.max_redirects = 0
		request.body_size_limit = 2 * 1024 * 1024
		add_child(request)
		request.set_tls_options(endpoint.tls)
		last_attempts += 1
		last_addresses_tried.append(str(endpoint.address))
		attempt.emit(str(endpoint.address), step + 1, total)
		var started_ok := request.request_raw(str(endpoint.url) + path, headers, method, body) == OK
		var response: Array = []
		if started_ok:
			response = await request.request_completed
		request.queue_free()
		await get_tree().process_frame
		if started_ok:
			last_response = Vector2i(response[0], response[1])
		if not started_ok or response[0] != HTTPRequest.RESULT_SUCCESS:
			last_error = "unreachable"
			continue
		last_status = int(response[1])
		var parsed: Variant = JSON.parse_string(response[3].get_string_from_utf8())
		last_body = parsed if parsed is Dictionary else {}
		_active_index = idx
		if last_status != status:
			if last_status == 403:
				last_error = str(last_body.get("error", "expired"))
			elif last_status == 401:
				last_error = "unauthorized"
			elif last_status == 400:
				last_error = str(last_body.get("error", "bad_request"))
			elif last_status == 503:
				last_error = str(last_body.get("error", "service_unavailable"))
			return {}
		return last_body
	# 全部地址不通：电脑可能换了地址，下次重新解析。
	reset_endpoints()
	last_status = 0
	last_error = "unreachable"
	last_body = {}
	return {}

func _body_hash(body: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	if not body.is_empty():
		h.update(body)
	return h.finish().hex_encode()
