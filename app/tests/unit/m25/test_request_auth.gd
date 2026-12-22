extends "res://addons/gut/gut_test.gd"
const Auth = preload("res://core/sync/request_auth.gd")
var auth := Auth.new()
var body := "{}".to_utf8_buffer()

func _headers(ts := 1000) -> Dictionary:
	if not auth.credentials.has("phone"): auth.credentials.phone = Crypto.new().generate_random_bytes(32)
	var key: PackedByteArray = auth.credentials.phone

	auth.credentials.other = Crypto.new().generate_random_bytes(32)
	var message := "POST/homes" + str(ts) + "n1" + "{}".sha256_text()
	var mac := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key, message.to_utf8_buffer())
	return {"x-sh-device":"phone","x-sh-timestamp":str(ts),"x-sh-nonce":"n1","x-sh-sig":Marshalls.raw_to_base64(mac)}

func test_cross_endpoint_signature_before_nonce_consumption() -> void:
	var h := _headers()
	assert_eq(auth.verify_headers("POST","/map",h,body,1000), "signature")
	assert_eq(auth.verify_headers("GET","/homes",h,body,1000), "signature")
	assert_eq(auth.verify_headers("POST","/homes",h,PackedByteArray([1]),1000), "signature")
	assert_eq(auth.verify_headers("POST","/homes",h,body,1000), "")

func test_same_nonce_full_window() -> void:
	var h := _headers()
	for now in [939,1061]:
		assert_eq(auth.verify_headers("POST","/homes",h,body,now), "timestamp")
	assert_eq(auth.verify_headers("POST","/homes",h,body,940), "")
	assert_eq(auth.verify_headers("POST","/homes",h,body,1060), "replay")
	assert_eq(auth.verify_headers("POST","/homes",_headers(1061),body,1061), "")

func test_device_binding() -> void:
	var h := _headers()
	h["x-sh-device"] = "missing"
	assert_eq(auth.verify_headers("POST","/homes",h,body,1000), "device")
	h["x-sh-device"] = "other"
	assert_eq(auth.verify_headers("POST","/homes",h,body,1000), "signature")
	h["x-sh-device"] = "phone"
	assert_eq(auth.verify_headers("POST","/homes",h,body,1000), "")
