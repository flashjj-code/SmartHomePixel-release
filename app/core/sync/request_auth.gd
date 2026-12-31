extends RefCounted

const Manifest = preload("res://core/sync/map_manifest.gd")
var credentials := {}
var seen := {}

func verify_headers(method: String, path: String, headers: Dictionary, body: PackedByteArray, now: int) -> String:
	var device := String(headers.get("x-sh-device", ""))
	if not credentials.has(device): return "device"
	var stamp := String(headers.get("x-sh-timestamp", ""))
	if str(int(stamp)) != stamp or int(stamp) < now - 60 or int(stamp) > now + 60: return "timestamp"
	var nonce := String(headers.get("x-sh-nonce", ""))
	if nonce.is_empty(): return "nonce"
	var message := method + path + stamp + nonce + Manifest._sha(body).hex_encode()
	var crypto := Crypto.new()
	var mac := crypto.hmac_digest(HashingContext.HASH_SHA256, credentials[device], message.to_utf8_buffer())
	var sig := String(headers.get("x-sh-sig", ""))
	if not crypto.constant_time_compare(Marshalls.raw_to_base64(mac).to_utf8_buffer(), sig.to_utf8_buffer()):
		return "signature"
	if not seen.has(device): seen[device] = {}
	var cache: Dictionary = seen[device]
	for key in cache.keys():
		if cache[key] < now: cache.erase(key)
	if cache.has(nonce): return "replay"
	cache[nonce] = int(stamp) + 60
	return ""
