extends RefCounted
class_name PairProtocol

const TTL_SEC := 180
var sessions: Dictionary = {}

func begin(now: int = -1) -> Dictionary:
	var c := Crypto.new().generate_random_bytes(32)
	var sid := Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(16))
	var t: int = int(Time.get_unix_time_from_system()) if now < 0 else now
	sessions[sid] = {"challenge": c, "expires": t + TTL_SEC, "failures": 0, "used": false}
	return {"sid": sid, "challenge": c, "expires": t + TTL_SEC}

func abort(sid: String) -> void:
	if sessions.has(sid):
		var s: Dictionary = sessions[sid]
		s["used"] = true
		sessions[sid] = s

func record_failure(sid: String) -> bool:
	if not sessions.has(sid): return false
	var s: Dictionary = sessions[sid]
	s["failures"] = int(s.get("failures", 0)) + 1
	if int(s["failures"]) >= 3: s["used"] = true
	sessions[sid] = s
	return true

const Pair = preload("res://core/sync/lan_pairing.gd")
var pc_id: String
var cert_der: PackedByteArray
var last_error := ""

func _init(pc: String, der: PackedByteArray) -> void:
	pc_id = pc
	cert_der = der.duplicate()

func verify(sid: String, client_mac: PackedByteArray, expected_pin: String, client_id: String, nonce: PackedByteArray, now: int = -1) -> Dictionary:
	# Legacy argument is deliberately ignored. Only local certificate and session state determine the PIN.
	var s: Dictionary = sessions.get(sid, {})
	if now < 0: now = int(Time.get_unix_time_from_system())
	if s.is_empty(): return _reject("unknown")
	if s.used: return _reject("used")
	if now >= s.expires: return _reject("expired")
	if nonce.size() != 16 or client_id.is_empty(): return _reject("invalid_identity")
	var pin := Pair.pin6(s.challenge, cert_der, nonce)
	var key: PackedByteArray = pin.to_utf8_buffer() + s.challenge
	var expected := _hmac(key, client_id.to_utf8_buffer() + nonce + sid.to_utf8_buffer())
	if not Crypto.new().constant_time_compare(expected, client_mac):
		record_failure(sid)
		return _reject("bad_mac")
	last_error = ""
	s.used = true
	var token := Crypto.new().generate_random_bytes(32)
	return {"lan_bind_token": token, "server_mac": _hmac(key, pc_id.to_utf8_buffer() + nonce + token)}

func _reject(reason: String) -> Dictionary:
	last_error = reason
	return {}

static func _hmac(key: PackedByteArray, message: PackedByteArray) -> PackedByteArray:
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key, message)
