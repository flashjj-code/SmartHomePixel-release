extends RefCounted
class_name LanPairing

const PIN_MOD := 1000000

static func cert_fingerprint(cert_der: PackedByteArray) -> String:
	return _sha(cert_der).hex_encode()

static func pin6(challenge: PackedByteArray, cert_der: PackedByteArray, client_nonce: PackedByteArray) -> String:
	var digest: PackedByteArray = _sha(challenge + _sha(cert_der) + client_nonce)
	var n := (int(digest[0]) << 24) | (int(digest[1]) << 16) | (int(digest[2]) << 8) | int(digest[3])
	return "%06d" % (n % PIN_MOD)

static func _sha(data: PackedByteArray) -> PackedByteArray:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	return h.finish()

static func qr_payload(pc_id: String, port: int, cert_der: PackedByteArray, challenge: PackedByteArray, sid: String) -> Dictionary:
	return {"v": 1, "pc_id": pc_id, "port": port, "cert_der_b64": Marshalls.raw_to_base64(cert_der), "challenge": Marshalls.raw_to_base64(challenge), "sid": sid}

static func tls_options_from_qr(cert_der_b64: String, server_name: String = "") -> TLSOptions:
	var cert := X509Certificate.new()
	var der := Marshalls.base64_to_raw(cert_der_b64)
	if der.is_empty() or Marshalls.raw_to_base64(der) != cert_der_b64:
		return null
	var lines := PackedStringArray(["-----BEGIN CERTIFICATE-----"])
	for offset in range(0, cert_der_b64.length(), 64):
		lines.append(cert_der_b64.substr(offset, 64))
	lines.append("-----END CERTIFICATE-----")
	if cert.load_from_string("\n".join(lines) + "\n") != OK:
		return null
	return TLSOptions.client(cert, server_name)

static func consume_challenge(challenges: Dictionary, sid: String, now: int) -> bool:
	var entry: Dictionary = challenges.get(sid, {})
	if entry.is_empty() or int(entry.get("expires", 0)) < now or bool(entry.get("used", false)) or int(entry.get("failures", 0)) >= 3:
		return false
	entry["used"] = true
	challenges[sid] = entry
	return true

static func txt(pc_id: String, cert_fp: String, homes: Dictionary) -> Dictionary:
	var versions: Array[String] = []
	for home_id in homes:
		versions.append("%s:%s" % [home_id, homes[home_id]])
	return {"v": "1", "pc_id": pc_id, "cert_fp": cert_fp.substr(0, 32), "proto": "https-tls", "homes_ver": ",".join(versions)}
