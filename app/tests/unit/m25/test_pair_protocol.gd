extends "res://addons/gut/gut_test.gd"
const Pair = preload("res://core/sync/lan_pairing.gd")
const Protocol = preload("res://core/sync/pair_protocol.gd")
var der := PackedByteArray([4,5,6])
var nonce := "0123456789abcdef".to_utf8_buffer()
var protocol := Protocol.new("pc", der)

func test_pin_known_vector_and_field_changes() -> void:
	var c := PackedByteArray([0,1,2,3])
	var n := PackedByteArray([7,8,9])
	var p := Pair.pin6(c, der, n)
	assert_eq(p, "350094")
	assert_false(Pair.pin6(PackedByteArray([1,1,2,3]), der, n) == p)
	assert_false(Pair.pin6(c, PackedByteArray([4,5,7]), n) == p)
	assert_false(Pair.pin6(c, der, PackedByteArray([7,8,10])) == p)

func _mac(s: Dictionary, wrong := false) -> PackedByteArray:
	var pin := Pair.pin6(s.challenge, der, nonce)
	if wrong: pin = "%06d" % ((int(pin) + 1) % 1000000)
	return Protocol._hmac(pin.to_utf8_buffer() + s.challenge, "phone".to_utf8_buffer() + nonce + s.sid.to_utf8_buffer())

func test_correct_mac_and_one_shot() -> void:
	var s := protocol.begin(100)
	assert_eq(s.challenge.size(), 32)
	var result := protocol.verify(s.sid, _mac(s), "ignored", "phone", nonce, 101)
	assert_eq(result.lan_bind_token.size(), 32)
	var key: PackedByteArray = Pair.pin6(s.challenge, der, nonce).to_utf8_buffer() + s.challenge
	assert_true(Crypto.new().constant_time_compare(result.server_mac, Protocol._hmac(key, "pc".to_utf8_buffer() + nonce + result.lan_bind_token)))
	assert_true(protocol.verify(s.sid, _mac(s), "", "phone", nonce, 102).is_empty())
	assert_eq(protocol.last_error, "used")

func test_third_bad_mac_invalidates_session() -> void:
	var s := protocol.begin(100)
	var wrong := "%06d" % ((int(Pair.pin6(s.challenge, der, nonce)) + 1) % 1000000)
	for i in 3:
		assert_true(protocol.verify(s.sid, _mac(s, true), wrong, "phone", nonce, 101+i).is_empty())
		assert_eq(protocol.last_error, "bad_mac")
		assert_eq(protocol.sessions[s.sid].failures, i+1)
		assert_eq(protocol.sessions[s.sid].used, i == 2)
	assert_true(protocol.verify(s.sid, _mac(s), "", "phone", nonce, 104).is_empty())
	assert_eq(protocol.last_error, "used")

func test_expired_valid_mac() -> void:
	var s := protocol.begin(100)
	assert_true(protocol.verify(s.sid, _mac(s), "", "phone", nonce, 281).is_empty())
	assert_eq(protocol.last_error, "expired")
	assert_eq(protocol.sessions[s.sid].failures, 0)

func test_abort() -> void:
	var s := protocol.begin(100)
	protocol.abort(s.sid)
	assert_true(protocol.verify(s.sid, _mac(s), "", "phone", nonce, 101).is_empty())
	assert_eq(protocol.last_error, "used")
