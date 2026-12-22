extends "res://addons/gut/gut_test.gd"

const Pair = preload("res://core/sync/lan_pairing.gd")
const Manifest = preload("res://core/sync/map_manifest.gd")
const Server = preload("res://core/sync/lan_sync_server.gd")
const CaptureSchema = preload("res://core/schema/capture_package_schema.gd")

const Receiver = preload("res://core/sync/map_receiver.gd")

func test_qr_der_base64_and_pin_are_deterministic() -> void:
	var cert := PackedByteArray([1, 2, 3, 4, 5])
	var challenge := PackedByteArray([9, 8, 7])
	var nonce := PackedByteArray([6, 5, 4])
	var qr := Pair.qr_payload("pc", 48271, cert, challenge, "sid")
	assert_eq(Marshalls.base64_to_raw(qr.cert_der_b64), cert)
	assert_eq(Pair.pin6(challenge, cert, nonce), Pair.pin6(challenge, cert, nonce))
	assert_eq(qr.v, 1)

func test_challenge_and_token_are_one_shot() -> void:
	var challenges := {"s": {"expires": 9999999999, "used": false, "failures": 0}}
	assert_true(Pair.consume_challenge(challenges, "s", 1))
	assert_false(Pair.consume_challenge(challenges, "s", 1))
	var server := Server.new()
	assert_true(server.accept_token("token"))
	assert_false(server.accept_token("token"))

func test_bonjour_contract_is_tls_only() -> void:
	var server := Server.new()
	server.configure_home("home", 3, "user://m25/home")
	var txt := server.bonjour_txt("abcdef0123456789", "0123456789abcdef0123456789abcdef")
	assert_eq(txt.proto, "https-tls")
	assert_false(txt.has("service"))
	assert_eq(txt.homes_ver, "home:3")

func test_manifest_rejects_extra_or_tampered_files() -> void:
	var root := "user://m25_manifest"
	DirAccess.remove_absolute(root.path_join("extra"))
	DirAccess.make_dir_recursive_absolute(root)
	var f := FileAccess.open(root.path_join("a.bin"), FileAccess.WRITE)
	f.store_buffer(PackedByteArray([1, 2, 3]))
	var m := Manifest.create(root, ["a.bin"])
	assert_true(Manifest.verify(root, m))
	var extra := FileAccess.open(root.path_join("extra"), FileAccess.WRITE)
	extra.store_string("x")
	extra.close()
	assert_false(Manifest.verify(root, m))

func test_capture_schema_rejects_bytes_hash_package_tamper() -> void:
	var data := PackedByteArray([1, 2, 3])
	var h := HashingContext.new(); h.start(HashingContext.HASH_SHA256); h.update(data)
	var manifest := {"version": 1, "files": [{"path": "capture", "bytes": 3, "sha256": h.finish().hex_encode()}]}
	assert_true(CaptureSchema.validate(manifest, {"capture": data}))
	assert_false(CaptureSchema.validate(manifest, {"capture": PackedByteArray([1, 2])}))
	assert_false(CaptureSchema.validate(manifest, {"capture": data, "extra": data}))

func test_capture_upload_and_unknown_home_rejection() -> void:
	var server := Server.new()
	server.configure_home("home-a", 1, "user://m25_capture")
	assert_false(server.accept_capture("missing", "ok", {"file": PackedByteArray([1])}))
	assert_true(server.accept_capture("home-a", "cap_1", {"file_1": PackedByteArray([1])}))
	assert_false(server.accept_capture("home-a", "../escape", {"file": PackedByteArray([1])}))

func test_recover_apply_two_versions_and_tampered_active_fallback() -> void:
	var root := "user://m25_recover_contract"
	var v1 := root.path_join("incoming_v1"); var v2 := root.path_join("incoming_v2")
	_cleanup(root)
	_make_map(v1, "one")
	assert_true(Receiver.apply(root, "home-a", v1, Manifest.create(v1, ["map.json"])))
	assert_eq(Receiver.recover(root, "home-a"), root.path_join("synced_maps/active/home-a"))
	_make_map(v2, "two")
	assert_true(Receiver.apply(root, "home-a", v2, Manifest.create(v2, ["map.json"])))
	assert_eq(FileAccess.get_file_as_string(root.path_join("synced_maps/active/home-a/map.json")), "two")
	var tamper := FileAccess.open(root.path_join("synced_maps/active/home-a/map.json"), FileAccess.WRITE); tamper.store_string("tampered"); tamper.close()
	assert_eq(Receiver.recover(root, "home-a"), root.path_join("synced_maps/previous_good/home-a"))

func test_multi_home_versions_are_independent() -> void:
	var server := Server.new(); var root := "user://m25_homes"
	_cleanup(root); server.configure_home("a", 3, root.path_join("a")); server.configure_home("b", 9, root.path_join("b"))
	assert_eq(server.bonjour_txt("pc", "fp").homes_ver, "a:3,b:9")
	assert_eq(server.versions("missing"), [])

func _make_map(path: String, value: String) -> void:
	DirAccess.make_dir_recursive_absolute(path)
	var f := FileAccess.open(path.path_join("map.json"), FileAccess.WRITE); f.store_string(value); f.close()

func _cleanup(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null: return
	for f in d.get_files(): DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories(): _cleanup(path.path_join(sub))
	DirAccess.remove_absolute(path)
