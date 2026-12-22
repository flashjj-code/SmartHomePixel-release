extends SceneTree

const Schema = preload("res://core/schema/capture_package_schema.gd")
const CLIENT = "m5-test-phone"

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	if not ResourceLoader.exists("res://ui/capture/capture_sync.gd"):
		fail("missing Godot capture TLS client")
		return
	var script: Script = load("res://ui/capture/capture_sync.gd")
	if script == null or not script.can_instantiate():
		fail("capture TLS client cannot load")
		return
	var client: Variant = script.new()
	root.add_child(client)
	var args := OS.get_cmdline_user_args()
	var qr: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var geometry := {"room_id": "living", "unit": "cm", "walls": [{"a": [0, 0], "b": [350, 0]}]}
	var video := PackedByteArray([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50])
	video.resize(4 * 1024 * 1024 + 12)
	var package := Schema.single_room("living", JSON.stringify(geometry).to_utf8_buffer(), video)
	client.configure("localhost", qr, CLIENT)
	if not await client.start_pairing():
		fail("TLS pair start failed: %s" % client.last_response)
		return
	var pairing: Dictionary = await client.pair(client.pairing_code())
	if pairing.is_empty():
		fail("TLS pairing failed: %s" % client.last_response)
		return
	var result: Dictionary = await client.upload("home-a", "living", package)
	if not result.get("stored", false) or result.get("preview", {}).get("walls") != [[0.0, 0.0, 350.0, 0.0]]:
		fail("server preview or upload failed")
		return
	var stored := args[1].path_join("captures/living")
	if FileAccess.get_file_as_bytes(stored.path_join("room.mp4")) != video:
		fail("server MP4 bytes differ")
		return
	if FileAccess.get_file_as_bytes(stored.path_join("room.json")) != package.files["room.json"]:
		fail("server cm JSON bytes differ")
		return
	print("PASS: Godot pinned TLS pairing, signed multi-chunk upload, server preview, both disk files byte-identical")
	quit()

func fail(reason: String) -> void:
	print("FAIL: " + reason)
	quit(1)
