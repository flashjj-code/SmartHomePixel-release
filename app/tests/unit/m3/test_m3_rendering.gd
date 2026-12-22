extends "res://addons/gut/gut_test.gd"

const ROOM = {"room_id":"living","polygon_cm":[[0,0],[900,0],[900,700],[0,700]],"room_mask_id":7}

func test_snapshot_after_projection() -> void:
	var schema = preload("res://core/schema/map_package_schema.gd")
	var home = schema.empty_home("m3")
	home.floors = [{"rooms":[ROOM.duplicate(true)]}]
	var renderer = preload("res://render/room_id_buffer_pass.gd").new()
	var geometry = renderer.derive_room_geometry(home.floors[0].rooms[0])
	assert_eq(geometry.polygon[2], Vector2(100,400))
	var files = schema.to_snapshot(home)
	var house = JSON.parse_string(JSON.stringify(files["house.json"]))
	assert_eq(house.floors[0].rooms[0].polygon_cm.size(),4)
	var forbidden := RegEx.create_from_string('(?i)"[^"]*(pixel|px|uv)[^"]*"\\s*:')
	assert_true(forbidden.search(JSON.stringify(files)) == null)
	renderer.free()

func test_camera_updates_and_idle() -> void:
	var renderer = preload("res://render/room_id_buffer_pass.gd").new()
	Engine.get_main_loop().root.add_child(renderer)
	renderer.configure(Vector2i(640,480), Transform2D.IDENTITY,0)
	var camera := Transform2D(0,Vector2(32,16))
	assert_true(renderer.update_if_needed(camera,"one"))
	assert_eq(renderer.room_id_subviewport.canvas_transform,camera)
	assert_false(renderer.update_if_needed(camera,"one"))
	assert_true(renderer.update_if_needed(camera,"two"))
	renderer.free()

func test_transition() -> void:
	var lamp = preload("res://render/light_fixture_node.gd").new()
	lamp.setup({},Node2D.new(),Node2D.new(),Node2D.new())
	lamp.set_light(true,true)
	lamp.set_light(false)
	lamp._process(0.15)
	assert_eq(lamp.sprite_on.modulate.a,0.5)
	assert_eq(lamp.light_layer.modulate.a,0.5)
	lamp._process(0.15)
	assert_eq(lamp.sprite_on.modulate.a,0.0)
	assert_eq(lamp.sprite_off.modulate.a,1.0)
	assert_eq(lamp.light_layer.modulate.a,0.0)
	for n in [lamp.sprite_off,lamp.sprite_on,lamp.light_layer,lamp]:
		n.free()

func test_streamer_one_hop() -> void:
	var streamer = preload("res://render/vram_room_streamer.gd").new()
	var graph = {"r0":["r1","r2"],"r1":["r0","r3"],"r2":["r4"],"r3":["r1"],"r4":["r2"]}
	streamer.update_visible("r1",graph)
	var result = streamer.update_visible("r0",graph)
	assert_eq(result.resident,["r0","r1","r2"])
	assert_eq(result.unloaded,["r3","r4"])

func test_budget_before_bake() -> void:
	var baker = preload("res://render/room_base_baker.gd").new()
	baker._cache["resident"] = {"vram_bytes":baker.MAX_VRAM_BYTES-1}
	var rejected = await baker.bake_room(ROOM)
	assert_eq(rejected.get("reason"),"vram_budget_exceeded")
	assert_false(baker._cache.has("living"))

func test_gpu_production_pan_bake_and_occlusion() -> void:
	var output: Array[String] = []
	var folder := "artifacts/verify/r3/gut-" + str(OS.get_process_id())
	var args := PackedStringArray(["--path",ProjectSettings.globalize_path("res://"),"--rendering-driver","opengl3","--script","res://tools/verify_render_lighting.gd","--","--out",folder])
	var code := OS.execute(OS.get_executable_path(),args,output,true)
	assert_eq(code,0,str(output))
	assert_false(str(output).contains("SHADER ERROR"))
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://../"+folder+"/report.json"))
	var cameras := {}
	for scene in data.scenes:
		cameras[scene.label] = scene.camera
	assert_true(cameras.home!=cameras.pan)
	assert_eq(data.status,"PASS")
	for scene in data.get("scenes",[]):
		assert_true(scene.changed_pixels>0 and scene.overlap_samples>0 and scene.adjacent_samples>0)
		assert_eq(scene.leak_pixels,0.0)
		assert_eq(scene.occluder_leak_pixels,0.0)
	assert_true(data.get("tile_delta",0)>0 and data.get("furniture_delta",0)>0)
	assert_true(data.get("night_max_luminance",1.0)<0.36)
	assert_true(data.get("night_opaque_pixels",0)>10000)
