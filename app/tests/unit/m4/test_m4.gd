extends "res://addons/gut/gut_test.gd"

func test_unlit_night_palette():
	var baker = preload("res://render/room_base_baker.gd").new()
	assert_true(baker.has_method("base_color"))
	if baker.has_method("base_color"):
		assert_true(baker.base_color("night_base").get_luminance() < 0.30)
		assert_true(baker.base_color("day_base").get_luminance() > 0.5)
	assert_false(FileAccess.file_exists("res://assets/living-room-night-off.png"))


func test_clock_and_culling():
	var fx = load("res://render/anim/device_fx_manager.gd").new()
	fx.bounds = Rect2(0,0,100,100)
	fx.configure("ac", {"on":true})
	for i in 30:
		fx.advance(1.0/30, Rect2(0,0,50,50))
	assert_eq(fx.frames,6)
	fx.advance(1.0,Rect2(200,0,100,100))
	assert_eq(fx.active_fx_nodes,0)
	assert_eq(fx.fx_cpu_ms,0.0)
	fx.reduced = true
	fx.advance(1.0,Rect2(0,0,50,50))
	assert_eq(fx.frames,6)
	fx.free()

func test_device_modes_and_static_fallbacks():
	var fx = load("res://render/anim/device_fx_manager.gd").new()
	for row in [
		["ac",{},0],["fan",{"on":true,"speed":3},8],["air",{"on":true,"speed":1},4],
		["curtain",{"current_position":70},0],["curtain",{"current_position":20},8],
		["vacuum",{"status":"cleaning"},6],["heater",{"status":"heating"},6],
		["washer",{"status":"idle"},0],["tv",{"on":true},4],["security",{"bell":true},6],
		["speaker",{"on":true},0],["speaker",{"playing_state":"playing"},5],
		["speaker",{"playing_state":"unknown"},0],["switch",{"on":true},0]]:
		fx.configure(row[0],row[1])
		assert_eq(fx.rate(),row[2],row[0])
	fx.free()

func test_room_switch_and_hidden_transition():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	assert_true(home.has_method("apply_device"))
	if home.has_method("apply_device"):
		home.apply_device("switch",{"on":true,"controls_light":true,"bound_fixture_ids":["lamp","strip"]})
		home.tick(0.15)
		for lamp in home.lamps.values():
			assert_true(is_equal_approx(lamp.light_layer.modulate.a,0.5))
		home.room.position.x = 5000
		var writes = home.uniform_updates
		home.tick(0.4)
		assert_eq(home.uniform_updates,writes)
		home.set_reduced(true)
		home.apply_device("switch",{"on":false,"controls_light":true,"bound_fixture_ids":["lamp","strip"]})
		assert_eq(home.lamps.lamp.light_layer.modulate.a,0.0)
	home.free()

func test_app_controls():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	var ui = home.get_node_or_null("Controls")
	assert_true(ui != null)
	if ui:
		ui.select("ac")
		assert_eq(ui.card.size.x,244.0)
		ui.change("temperature",40)
		assert_eq(home.states.ac.temperature,30)
		ui.select("air")
		ui.change("on",true)
		assert_false(home.states.air.get("on",false))
		home.states.ac.pending = true
		ui.select("ac")
		ui.change("on",false)
		assert_true(home.states.ac.on)
		ui.notice("甲")
		ui.notice("乙")
		assert_eq(ui.toast.text,"乙")
		assert_false(ui.request_exit(true,false))
		assert_true(ui.modal.visible)
	home.free()

func test_recovery_and_exit_guard():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	var ui = home.get_node("Controls")
	assert_true(home.has_method("restore_session"))
	if home.has_method("restore_session"):
		home.restore_session({"ok":true,"crashed_last_time":true,"recovery":{"recovered_at_utc":"2026-12-19T21:39:00Z","room_count":3,"furniture_count":5,"device_count":6}})
		assert_true(ui.modal.visible)
		assert_true(ui.modal.find_children("*","Label",true,false)[1].text.contains("05:39"))
		ui.finish("知道了")
		home.states.lamp.pending = true
		assert_false(home.can_exit())
		home.states.lamp.pending = false
		home.save_failed = true
		assert_false(home.can_exit())
	home.free()

func test_narrow_layout_and_menu():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	var ui = home.get_node("Controls")
	ui.size = Vector2(390,350)
	ui.select("ac")
	ui.notice("电脑未开机，地图暂不更新")
	assert_false(ui.toast.get_rect().intersects(ui.card.get_rect()))
	ui.show_menu()
	assert_false(ui.toast.visible and ui.toast.get_rect().intersects(ui.menu.get_rect()))
	ui.calm()
	assert_true(home.reduced)
	home.free()

func test_portrait_keeps_badges_clear():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	var ui = home.get_node("Controls")
	ui.size = Vector2(390,844)
	home.room.scale = Vector2.ONE*390/360
	home.room.position = ui.size/2-Vector2(320,180)*home.room.scale
	ui.select("ac")
	var badge = ui.buttons.lamp[1]
	assert_false(badge.visible and badge.get_rect().intersects(ui.card.get_rect()))
	ui.select("")
	assert_true(badge.visible)
	home.free()

func test_night_source():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	var day = home.base.texture
	home.set_night(true)
	assert_true(home.base.texture != day,"night must have independent materials")
	assert_eq(home.base.modulate,Color.WHITE)
	home.set_night(false)
	assert_eq(home.base.texture,day)
	home.free()

func test_room_lighting():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	home.set_night(true)
	for lamp in home.lamps.values():
		var mat = lamp.light_layer.material
		assert_eq(mat.shader,preload("res://render/shaders/room_lighting.gdshader"))
		assert_true(mat.get_shader_parameter("room_mask_tex") is ViewportTexture)
		assert_eq(mat,home.base.material)
	assert_true(home.get_node_or_null("RoomIds") is RoomIdBufferPass)
	home.free()

func test_panel_buttons():
	var home = load("res://main.tscn").instantiate()
	Engine.get_main_loop().root.add_child(home)
	var ui = home.get_node("Controls")
	for night in [false,true]:
		for b in [ui.clock,ui.more,ui.back,ui.buttons.ac[1]]:
			var style = b.get_theme_stylebox("normal")
			assert_eq(style.corner_radius_top_left,6)
			assert_eq(style.shadow_size,22)
			assert_eq(style.shadow_offset,Vector2(0,10))
		for i in [1,2]:
			assert_eq(ui.menu.get_child(i).alignment,HORIZONTAL_ALIGNMENT_LEFT)
		ui.flip()
	home.free()
