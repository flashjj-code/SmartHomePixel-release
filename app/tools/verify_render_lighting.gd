extends SceneTree

const Baker = preload("res://render/room_base_baker.gd")
const Mask = preload("res://render/room_id_buffer_pass.gd")
const Fixture = preload("res://render/light_fixture_node.gd")
const Iso = preload("res://core/schema/coord_transform.gd")
const ROOMS = [
	{"room_id":"living","room_mask_id":1,"polygon_cm":[[0,0],[900,0],[900,500],[700,500],[700,700],[0,700]]},
	{"room_id":"east","room_mask_id":2,"polygon_cm":[[900,0],[1200,0],[1200,700],[900,700]]},
	{"room_id":"front","room_mask_id":3,"polygon_cm":[[0,700],[900,700],[900,1000],[0,1000]]}
]
const CABINET = [Vector2(-40,0),Vector2(-40,-120),Vector2(24,-120),Vector2(40,-106),Vector2(40,0)]
const FOOT = Vector2(-90,315)
const ORIGIN = Vector2(600,90)
var base := SubViewport.new()
var rid_pass := Mask.new()
var mat := ShaderMaterial.new()
var lamps := []
var report := {"scenes":[],"errors":[],"profiles":[]}
var folder := "artifacts/verify/m3_lighting"
var camera := Transform2D.IDENTITY

func check(ok: bool, label: String):
	if not ok:
		report.errors.append(label)

func save(image: Image, filename: String):
	check(image.save_png(folder.path_join(filename+".png"))==OK,filename)

func _initialize():
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i].begins_with("--out="):
			folder = args[i].trim_prefix("--out=")
		elif args[i]=="--out" and i+1<args.size():
			folder = args[i+1]
	if not folder.is_absolute_path():
		folder = ProjectSettings.globalize_path("res://../").path_join(folder).simplify_path()
	if DirAccess.make_dir_recursive_absolute(folder)!=OK:
		push_error(folder)
		quit(2)
		return
	report.status = "FAIL"
	if not write_report():
		quit(2)
		return
	create_timer(60).timeout.connect(func(): quit(2))
	await process_frame
	await run_checks()
	report.status = "PASS" if report.errors.is_empty() else "FAIL"
	print(JSON.stringify(report))
	quit(0 if write_report() and report.status=="PASS" else 1)

func write_report() -> bool:
	var path := folder.path_join("report.json")
	var file := FileAccess.open(path,FileAccess.WRITE)
	if not file:
		return false
	var data := JSON.stringify(report,"  ")
	file.store_string(data)
	file.close()
	return FileAccess.get_file_as_string(path)==data

func build_base():
	var baker := Baker.new()
	var tiles := {"night_base":[Color("405480"),Color("40587e")]}
	var chair := {"room_id":"living","polygon":PackedVector2Array([Vector2(80,115),Vector2(140,145),Vector2(110,160),Vector2(50,130)]),"night_base":Color("273558"),"day_base":Color("b88763")}
	var original = await baker.bake_room(ROOMS[0],tiles,[chair])
	var tiled = await baker.bake_room(ROOMS[0],{"night_base":[Color("394c74")]},[chair])
	var empty = await baker.bake_room(ROOMS[0],tiles,[])
	report.tile_delta = changed(original.night_base,tiled.night_base)
	report.furniture_delta = changed(original.night_base,empty.night_base)
	check(report.tile_delta>0 and report.furniture_delta>0,"bake inputs")
	save(original.night_base,"night_base")
	var night: Image = original.night_base
	var count := 0
	var maximum := 0.0
	for y in night.get_height():
		for x in night.get_width():
			var pixel := night.get_pixel(x,y)
			if pixel.a > 0.99:
				count += 1
				maximum = maxf(maximum,pixel.get_luminance())
	report.night_max_luminance = maximum
	report.night_opaque_pixels = count
	var sprite := Sprite2D.new()
	sprite.centered = false
	sprite.position = original.origin
	sprite.texture = ImageTexture.create_from_image(original.night_base)
	base.add_child(sprite)
	for room in ROOMS:
		rid_pass.draw_room(room)
		if room.room_mask_id != 1:
			Baker.shape(base,Iso.polygon_cm_to_world(room.polygon_cm),Color("283553") if room.room_mask_id==2 else Color("32476a"))
	var layer := Node2D.new()
	layer.y_sort_enabled = true
	base.add_child(layer)
	var cabinet := Baker.shape(layer,CABINET,Color("526992"))
	cabinet.position = FOOT
	rid_pass.add_occluder(cabinet,3)
	for pos in [Vector2(0,150),Vector2(195,155)]:
		var lamp := Fixture.new()
		layer.add_child(lamp)
		lamp.position = pos
		var shade := PackedVector2Array([Vector2(-10,0),Vector2(-6,-14),Vector2(6,-14),Vector2(10,0)])
		var dark := Baker.shape(lamp,shade,Color("1c2c48"))
		var warm := Baker.shape(lamp,shade,Color("ffca68"))
		var light := Node2D.new()
		lamp.add_child(light)
		lamp.setup({"fixture_id":str(lamps.size()),"room_id":"living"},dark,warm,light)
		lamps.append(lamp)

func move_camera(origin: Vector2, zoom: float):
	camera = Transform2D(0,origin).scaled_local(Vector2.ONE*zoom)
	base.canvas_transform = camera
	rid_pass.update_if_needed(camera,"")
	mat.set_shader_parameter("camera_origin_px",origin)
	mat.set_shader_parameter("zoom",zoom)

func bind(points: Dictionary, bands: Dictionary):
	var pp := PackedVector2Array()
	var pc := PackedColorArray()
	var pr := PackedInt32Array()
	pp.resize(16)
	pc.resize(16)
	pr.resize(16)
	for i in points:
		pp[i] = points[i][0]
		pc[i] = Color(1,0.48,0.16,points[i][2])
		pr[i] = points[i][1]
	var bp := PackedVector4Array()
	var bc := PackedColorArray()
	var br := PackedInt32Array()
	bp.resize(8)
	bc.resize(8)
	br.resize(8)
	for i in bands:
		bp[i] = bands[i][0]
		bc[i] = Color(1,0.48,0.16,bands[i][2])
		br[i] = bands[i][1]
	mat.set_shader_parameter("point_positions",pp)
	mat.set_shader_parameter("point_colors",pc)
	mat.set_shader_parameter("point_room_id",pr)
	mat.set_shader_parameter("band_positions",bp)
	mat.set_shader_parameter("band_colors",bc)
	mat.set_shader_parameter("band_room_id",br)

func frame(label: String) -> Image:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	check(img.get_size()==root.size and root.size==base.size and base.size==rid_pass.room_id_subviewport.size,label+" size")
	check(camera==base.canvas_transform and camera==rid_pass.room_id_subviewport.canvas_transform,label+" camera")
	save(img,label)
	return img

func changed(a: Image,b: Image) -> int:
	var count := 0
	for y in a.get_height():
		for x in a.get_width():
			if a.get_pixel(x,y)!=b.get_pixel(x,y):
				count += 1
	return count

# Half-pixel centers inverted independently of the mask and rendered polygons.
func compare(a: Image,b: Image, target: int) -> Dictionary:
	var counts := [0,0,0,0,0]
	var leaks := 0
	var blocked := 0
	var overlap := 0
	var missing := 0
	var bright := 0
	var maximum := 0
	var differences := 0
	var inv := camera.affine_inverse()
	var outline := PackedVector2Array(CABINET)
	for y in a.get_height():
		for x in a.get_width():
			var p := inv*Vector2(x+0.5,y+0.5)
			var u := p.x+2*p.y
			var v := 2*p.y-p.x
			var zone := 0
			if u>=0 and u<900 and v>=0 and v<700 and (u<700 or v<500):
				zone = 1
			elif u>=900 and u<1200 and v>=0 and v<700:
				zone = 2
			elif u>=0 and u<900 and v>=700 and v<1000:
				zone = 3
			if absf(p.x-FOOT.x)<41 and Geometry2D.is_point_in_polygon(p-FOOT,outline):
				if zone==1:
					overlap += 1
				zone = 4
			counts[zone] += 1
			var ca := a.get_pixel(x,y)
			var cb := b.get_pixel(x,y)
			if (zone==4 and cb.to_html(false)!="526992") or (zone==2 and target==1 and cb.to_html(false)!="283553") or (zone==3 and cb.to_html(false)!="32476a"):
				missing += 1
			var d := maxi(absi(ca.r8-cb.r8),maxi(absi(ca.g8-cb.g8),absi(ca.b8-cb.b8)))
			if d==0:
				continue
			differences += 1
			maximum = maxi(maximum,d)
			if zone==4:
				blocked += 1
			elif zone!=target:
				leaks += 1
			elif ca.r8>cb.r8:
				bright += 1
	return {"missing":missing,"samples":counts,"adjacent_samples":counts[2],"overlap_samples":overlap,"bright":bright,"changed_pixels":differences,"max_delta_rgb":maximum,"leak_pixels":leaks,"occluder_leak_pixels":blocked}

func evaluate(label: String,a: Image,b: Image,target:=1):
	var s := compare(a,b,target)
	s.label = label
	s.camera = str(camera)
	report.scenes.append(s)
	check(s.missing==0 and s.samples.min()>0 and s.overlap_samples>0 and s.bright>0 and s.leak_pixels==0 and s.occluder_leak_pixels==0,label)
	return s

func profile(zoom: float):
	move_camera(Vector2(640,360)-Vector2(25,90)*zoom,zoom)
	mat.set_shader_parameter("wall_profile",Vector3(96,1.65,1))
	mat.set_shader_parameter("floor_profile",Vector3(340,1.75,0))
	bind({}, {})
	var off := await frame("profile-off-"+str(zoom))
	bind({0:[Vector2(337,287),1,1]}, {})
	var on := await frame("profile-on-"+str(zoom))
	var c := Vector2i(640,360)
	var peak := on.get_pixelv(c).r8-off.get_pixelv(c).r8
	var widths := []
	var centers := []
	for axis in [Vector2i.RIGHT,Vector2i.DOWN]:
		var ends := []
		for sign_value in [-1,1]:
			var extent := 0
			for step in range(1,180):
				var pos: Vector2i = c+axis*step*sign_value
				if 2*(on.get_pixelv(pos).r8-off.get_pixelv(pos).r8)<peak:
					break
				extent = step
			ends.append(extent)
		widths.append(ends[0]+ends[1]+1)
		centers.append((ends[1]-ends[0])*0.5+0.5)
	var ratio: float = float(widths[0])/widths[1]
	report.profiles.append({"zoom":zoom,"widths":widths,"ratio":ratio,"center_error_px":centers,"peak":peak})
	check(peak>0 and absf(ratio-2)<0.1 and absf(centers[0])<=1 and absf(centers[1])<=1 and absf(widths[0]-88*zoom)<5,"profile "+str(zoom))

func run_checks():
	base.size = root.size
	base.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	base.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	root.add_child(base)
	root.add_child(rid_pass)
	rid_pass.configure(base.size,Transform2D.IDENTITY,0)
	await build_base()
	var screen := TextureRect.new()
	screen.texture = base.get_texture()
	screen.size = Vector2(base.size)
	screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mat.shader = preload("res://render/shaders/room_lighting.gdshader")
	mat.set_shader_parameter("room_mask_tex",rid_pass.room_id_subviewport.get_texture())
	mat.set_shader_parameter("viewport_size_px",Vector2(base.size))
	mat.set_shader_parameter("k_iso",Iso.ISO_X_PER_CM)
	mat.set_shader_parameter("night_power",1.0)
	screen.material = mat
	root.add_child(screen)
	report.size = [base.size.x,base.size.y]
	var point := [Vector2(300,300),1,1.0]
	var band := [Vector4(400,40,740,380),1,1.0]
	for origin in [ORIGIN,ORIGIN+Vector2(46,-32)]:
		move_camera(origin,1)
		var tag := "home" if origin==ORIGIN else "pan"
		bind({}, {})
		var off := await frame(tag+"-off")
		check(off.get_pixelv(Vector2i(origin)+Vector2i(30,150)).r8>0,"black")
		bind({0:point},{0:band})
		var on := await frame(tag+"-lit")
		var control := await frame(tag+"-repeat")
		check(changed(control,on)==0,"unstable frame")
		mat.set_shader_parameter("night_power",0.0)
		var power_off := await frame(tag+"-power-off")
		check(changed(power_off,off)==0,"night_power")
		mat.set_shader_parameter("night_power",1.0)
		evaluate(tag,on,off)
		if tag=="pan":
			continue
		var mask := rid_pass.room_id_subviewport.get_texture().get_image()
		save(mask,"room-id")
		report.mask_format = "RGBA8" if mask.get_format()==Image.FORMAT_RGBA8 else str(mask.get_format())
		bind({0:point},{})
		var single := await frame("point0")
		evaluate("point0",single,off)
		bind({0:point,1:[Vector2(540,460),1,1]}, {})
		evaluate("point1_added",await frame("point01"),single)
		bind({0:point,1:[Vector2(1000,400),2,1]}, {})
		evaluate("east_added",await frame("east"),single,2)
		bind({15:point},{})
		evaluate("point15",await frame("point15"),off)
		bind({}, {7:band})
		evaluate("band7",await frame("band7"),off)
		for lamp in lamps:
			lamp.level_changed.connect(sync_light)
			lamp.set_light(true,true)
			var lit := await frame("lamp"+lamp.fixture_id)
			check(lit.get_pixelv(Vector2i(camera*(lamp.position+Vector2(0,-5)))).r8>200,"lamp shade")
			evaluate("lamp"+lamp.fixture_id,lit,off)
			lamp.set_light(false)
			await create_timer(0.3).timeout
			var dark := await frame("dark"+lamp.fixture_id)
			var residual := compare(dark,off,1)
			report.scenes.back().off_max_delta = residual.max_delta_rgb
			report.scenes.back().off_alpha = lamp.light_layer.modulate.a
			check(residual.max_delta_rgb==0 and lamp.light_layer.modulate.a==0,"residual")
		for lamp in lamps:
			lamp.set_light(true,true)
		var all_on := await frame("m3-living-room-night")
		evaluate("both",all_on,off)
		for lamp in lamps:
			lamp.set_light(false)
		await create_timer(0.3).timeout
		var restored := await frame("m3-living-room-night-off")
		check(changed(restored,off)==0,"all off")
	for metric in ["changed_pixels","leak_pixels","occluder_leak_pixels"]:
		report[metric] = 0
		for scene in report.scenes:
			report[metric] = report[metric]+scene[metric]
	report.total_changed_samples = report.changed_pixels
	report.changed_pixels = report.scenes[0].changed_pixels
	report.max_delta_rgb = report.scenes[0].max_delta_rgb
	await profile(1.0)
	await profile(2.0)

func sync_light():
	bind({0:[Vector2(300,300),1,lamps[0].light_layer.modulate.a]}, {0:[Vector4(400,40,740,380),1,lamps[1].light_layer.modulate.a]})
