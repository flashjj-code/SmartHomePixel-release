extends SceneTree

var folder := "artifacts/verify/m4_fx"
var home
var ui
var report := {"errors":[],"sequences":{}}

func _initialize():
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="): folder = arg.trim_prefix("--out=")
	if not folder.is_absolute_path(): folder = ProjectSettings.globalize_path("res://../").path_join(folder).simplify_path()
	DirAccess.make_dir_recursive_absolute(folder)
	create_timer(75).timeout.connect(quit.bind(2))
	await process_frame
	home = load("res://main.tscn").instantiate()
	root.add_child(home)
	ui = home.get_node("Controls")
	await process_frame
	await capture("room")
	await click(ui.buttons.ac[0])
	check(ui.selected=="ac","hotspot")
	ui.notice("电脑未开机，地图暂不更新")
	await create_timer(0.35).timeout
	await capture("day")
	await click(ui.card.get_child(2))
	check(not home.states.ac.on,"off")
	await click(ui.card.get_child(2))
	check(home.states.ac.on,"on")
	await click(ui.card.find_child("heat",true,false))
	check(home.states.ac.mode=="heat","heat")
	await create_timer(0.25).timeout
	await capture("heat-card")
	await click(ui.card.find_child("cool",true,false))
	check(home.states.ac.mode=="cool","cool")
	await click(ui.clock)
	await capture("night")
	ui.notice("电脑未开机，地图暂不更新")
	await create_timer(3.95).timeout
	check(not ui.toast.visible,"toast")
	await capture("hidden")
	ui.select("")
	await capture("night-entry")
	await click(ui.clock)
	ui.select("lamp")
	await capture("lamp")
	ui.select("air")
	await capture("offline")
	ui.select("curtain")
	await capture("curtain")
	ui.show_menu()
	await capture("menu")
	await click(ui.menu.get_child(-1))
	check(home.reduced,"menu reduce")
	await click(ui.menu.get_child(-1))
	check(not home.reduced,"menu restore")
	ui.menu.hide()
	ui.select("")
	ui.recovered("05:39",3,5,6)
	await process_frame
	await capture("recovery")
	ui.finish("知道了")
	ui.request_exit(false,true)
	await process_frame
	await capture("save-failure")
	ui.finish("返回重试")
	ui.request_exit(true,false)
	await process_frame
	await capture("pending")
	ui.finish("稍后")
	root.content_scale_size = Vector2i(390,360)
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.size = Vector2i(390,844)
	await process_frame
	ui.select("ac")
	ui.notice("电脑未开机，地图暂不更新")
	await create_timer(0.35).timeout
	await capture("portrait")
	ui.select("")
	root.size = Vector2i(1280,720)
	root.content_scale_size = Vector2i(1280,720)
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	await process_frame
	ui.hide()
	home.apply_device("ac",{"on":false})
	for mode in ["cool","heat","dry","fan"]:
		await sequence("ac",{"on":true,"mode":mode},"A1-"+mode)
	home.apply_device("ac",{"on":false})
	for id in ["air","fan"]:
		await sequence(id,{"on":true,"speed":3},"A2-"+id)
		home.apply_device(id,{"on":false})
		if id=="fan": home.devices[id].hide()
	home.set_night(true)
	await verify_fixtures()
	await sequence("lamp",{"on":true,"brightness":100},"A3")
	home.apply_device("lamp",{"on":false,"brightness":80})
	await create_timer(0.4).timeout
	await sequence("switch",{"on":true,"controls_light":true,"bound_fixture_ids":["lamp","strip"]},"C1-bound")
	await sequence("switch",{"on":false},"C1-static",true)
	home.set_night(false)
	await sequence("curtain",{"current_position":0},"A4")
	home.apply_device("curtain",{"current_position":100})
	await create_timer(2.7).timeout
	for pair in [["vacuum","cleaning"],["heater","heating"],["washer","working"],["humidifier","working"]]:
		await sequence(pair[0],{"status":pair[1]},"A5-"+pair[0])
		home.apply_device(pair[0],{"status":"idle"})
		home.devices[pair[0]].hide()
	await sequence("tv",{"on":true},"A6")
	home.apply_device("tv",{"on":false})
	await sequence("security",{"alarm":true},"A7")
	home.apply_device("security",{})
	await sequence("speaker",{"playing_state":"playing"},"B1")
	await sequence("speaker",{},"B1-unknown",true)
	home.apply_device("air",{"on":true})
	home.devices.air.position = Vector2(320,50)
	var edge0 = await capture("edge0")
	await create_timer(0.45).timeout
	var edge1 = await capture("edge1")
	var leaks = 0
	var changed = 0
	var poly = home.room.transform * home.interior.polygon
	for y in 720:
		for x in 1280:
			var offset = (y*1280+x)*4
			if edge0.decode_u32(offset) != edge1.decode_u32(offset):
				changed += 1
				if not Geometry2D.is_point_in_polygon(Vector2(x+0.5,y+0.5),poly): leaks += 1
	report.edge_changes = changed
	report.leak_pixels = leaks
	check(changed>0 and leaks==0,"clip")
	home.set_reduced(true)
	var before = metrics()
	await sequence("ac",{"on":true},"reduced",true)
	report.reduced = diff(before)
	check(report.reduced.frames==0 and report.reduced.writes==0,"reduced")
	home.set_reduced(false)
	home.room.position.x += 5000
	home.apply_device("lamp",{"on":false})
	before = metrics()
	await create_timer(0.55).timeout
	report.culled = diff(before)
	for v in report.culled.values(): check(v==0,"culled")
	await create_timer(1.5).timeout
	report.fps = Engine.get_frames_per_second()
	check(report.fps<=30,"fps")
	report.renderer = RenderingServer.get_video_adapter_name()
	var output = JSON.stringify(report,"  ")
	FileAccess.open(folder.path_join("report.json"),FileAccess.WRITE).store_string(output)
	print(output)
	quit(int(not report.errors.is_empty()))

func metrics():
	var m = {"frames":0,"writes":home.uniform_updates,"active_fx_nodes":0,"fx_cpu_ms":0.0}
	for node in home.devices.values():
		m.frames += node.frames
		m.active_fx_nodes += node.active_fx_nodes
		m.fx_cpu_ms += node.fx_cpu_ms
	return m

func diff(before):
	var m = metrics()
	m.frames -= before.frames
	m.writes -= before.writes
	return m

func check(ok,key):
	if not ok: report.errors.append(key)

func click(b):
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = b.get_global_rect().get_center()
		event.pressed = down
		root.push_input(event,true)
		await process_frame

func capture(key,region := Rect2i()):
	await RenderingServer.frame_post_draw
	var img = root.get_texture().get_image()
	if region.has_area(): img = img.get_region(region)
	check(img.save_png(folder.path_join(key+".png"))==OK,key)
	img.convert(Image.FORMAT_RGBA8)
	return img.get_data()

func sequence(id,data,key,still := false):
	home.apply_device(id,data)
	var center = home.room.transform*home.SPOTS[id]
	var region = Rect2i(Vector2i(center)-Vector2i(160,140),Vector2i(320,280))
	if id in ["lamp","switch"]: region = Rect2i(300,44,680,640)
	var first = await capture(key+"0",region)
	var changed := 0
	for i in range(1,4):
		await create_timer(0.08 if key in ["A3","C1-bound"] else 0.27).timeout
		if await capture(key+str(i),region)!=first: changed += 1
	report.sequences[key] = changed
	check((changed==0)==still,key)

func verify_fixtures():
	# No UI, airflow, fades or active appliances during this three-frame comparison.
	await create_timer(0.45).timeout
	var ids = home.lighting.ids.room_id_subviewport.get_texture().get_image()
	check(ids.get_size()==root.size,"room mask size")
	ids.save_png(folder.path_join("room-ids.png"))
	var classes := PackedByteArray()
	classes.resize(root.size.x*root.size.y)
	var foreground := 0
	var outside := 0
	var mask_errors := 0
	var room_poly = home.room.transform*home.interior.polygon
	var table = home.room.transform*PackedVector2Array(home.lighting.OCCLUDERS[0])
	var shelf = home.room.transform*PackedVector2Array(home.lighting.OCCLUDERS[1])
	var expected := PackedByteArray()
	expected.resize(classes.size())
	rasterize(expected,room_poly,1)
	rasterize(expected,table,2)
	rasterize(expected,shelf,2)
	for y in root.size.y:
		for x in root.size.x:
			var code: int = ids.get_pixel(x,y).r8
			var index = y*root.size.x+x
			classes[index] = code
			if code==2: foreground += 1
			if code==0: outside += 1
			if code!=expected[index]: mask_errors += 1
	report.mask = {"foreground":foreground,"outside":outside,"mismatches":mask_errors}
	check(foreground>10000 and outside>0 and mask_errors==0,"mask geometry")
	report.fixtures = {}
	for id in ["lamp","strip"]:
		var before = await capture(id+"-off")
		home.apply_device(id,{"on":true,"brightness":100})
		await create_timer(0.4).timeout
		var lit = await capture(id+"-on")
		# Negative control: change only the Room-ID foreground, leave all artwork in place.
		var mask = home.lighting.ids
		for source in mask.mirrors: source.hide()
		mask.update_if_needed(mask.room_id_subviewport.canvas_transform,"")
		await process_frame
		var exposed = await capture(id+"-unmasked")
		for source in mask.mirrors: source.show()
		mask.update_if_needed(mask.room_id_subviewport.canvas_transform,"")
		await process_frame
		home.apply_device(id,{"on":false,"brightness":80})
		await create_timer(0.4).timeout
		var after = await capture(id+"-restored")
		var counts := [0,0,0]
		var residual := 0
		var blocked := 0
		var peak := 0
		var spill := 0
		var emitter = home.room.transform*home.lamps[id].sprite_on.polygon
		for i in classes.size():
			var j = i*4
			if classes[i]==2 and before.decode_u32(j)!=exposed.decode_u32(j): blocked += 1
			if before.decode_u32(j)!=after.decode_u32(j): residual += 1
			if before.decode_u32(j)==lit.decode_u32(j): continue
			counts[classes[i]] += 1
			var delta = int(lit[j])-int(before[j])
			if classes[i]==1 and delta>0:
				peak = maxi(peak,delta)
				# Ignore emitter pixels when establishing that reflected light is present.
				var pos = Vector2(i%root.size.x,i/root.size.x)
				if not Geometry2D.is_point_in_polygon(pos,emitter):
					spill += 1
		report.fixtures[id] = {"blocked_pixels":blocked,"outside_changes":counts[0],"inside_changes":counts[1],"foreground_changes":counts[2],"restored_changes":residual,"reflected_pixels":spill,"peak_red_delta":peak}
		check(blocked>0,id+" occlusion control")
		check(counts[0]==0 and counts[2]==0 and residual==0 and spill>1000,id+" differential")

# Independent scanline reference. Intersect pixel centers and fill half-open spans.
func rasterize(buffer: PackedByteArray, polygon: PackedVector2Array, value: int):
	for y in root.size.y:
		var crossings := PackedFloat64Array()
		for i in polygon.size():
			var a := polygon[i-1]
			var b := polygon[i]
			if (a.y>y+0.5)==(b.y>y+0.5): continue
			crossings.append(a.x+(y+0.5-a.y)*(b.x-a.x)/(b.y-a.y))
		crossings.sort()
		for j in range(0,crossings.size(),2):
			for x in range(ceili(crossings[j]-0.5),ceili(crossings[j+1]-0.5)):
				buffer[y*root.size.x+x] = value
