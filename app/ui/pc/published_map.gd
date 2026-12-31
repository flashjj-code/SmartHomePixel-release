extends "map_camera_view.gd"

const Art = preload("map_art.gd")
const Geo = preload("map_geometry.gd")
const ScanFurniture = preload("scan_furniture.gd")
const Fx = preload("res://render/anim/device_fx_manager.gd")
const Lighting = preload("res://render/shaders/room_lighting.gdshader")
var data = {}
var bases = {}
var fixtures = {}
var effects = {}
var chips = {}
var world = Node2D.new()
var masks = RoomIdBufferPass.new()
var illumination = ShaderMaterial.new()
var previous_camera = Transform2D.IDENTITY
var previous_size = Vector2i.ZERO
var levels = {}
var lights_dirty = true
var vector_furniture := false

func setup(owner_pc):
	pc = owner_pc
	clip_contents = true
	add_child(world)
	add_child(masks)
	var ws = pc.ws
	var version = ws.server.homes[ws.home.home_id].version
	if version<1:
		pc.ui.label_at(self,"尚未发布地图",size.x/2-54,size.y/2,165,36,16,"contrast")
		return
	var folder = ws.directory.path_join("v%d"%version)
	if not load_map(folder,version):
		pc.ui.notice("地图文件校验失败")
		return
	var rooms = data.floors[0].rooms
	var areas = {}
	for r in rooms:
		var poly = CoordTransform.polygon_cm_to_world(r.polygon_cm)
		var area = Rect2(poly[0],Vector2.ZERO)
		for p in poly: area = area.expand(p)
		for f in data.furniture:
			if vector_furniture or f.room_id!=r.room_id: continue
			var position := Geo.position(f)
			var x := position.x
			var y := position.y
			for p in CoordTransform.polygon_cm_to_world([[x-30,y],[x,y-25],[x+30,y],[x,y+25]]):
				area = area.expand(p)
		areas[r.room_id] = area
	if areas.is_empty(): return
	illumination.shader = Lighting
	update_camera()
	illumination.set_shader_parameter("room_mask_tex",masks.room_id_subviewport.get_texture())
	illumination.set_shader_parameter("night_power",1.0 if pc.night else 0.35)
	for r in rooms:
		masks.draw_room(r)
		var area = areas[r.room_id]
		var key = "night_base" if pc.night else "day_base"
		var file = folder.path_join(r.room_id+"-"+key+".png")
		if not FileAccess.file_exists(file):
			pc.ui.notice("缺少房间底图")
			continue
		var img = Image.load_from_file(file)
		if not img: continue
		var sprite = Sprite2D.new()
		sprite.texture = ImageTexture.create_from_image(img)
		sprite.centered = false
		sprite.position = area.position
		sprite.scale = Vector2.ONE/minf(1.0,minf(1024.0/area.size.x,640.0/area.size.y))
		sprite.material = illumination
		world.add_child(sprite)
		bases[r.room_id] = sprite
	var structure := Node2D.new()
	world.add_child(structure)
	structure.draw.connect(func():
		var rows := Art.furniture_rows(structure,data.furniture,project_vector,0.5,pc.night,
			pc.ui.wood.tone("accent")) if vector_furniture else []
		Art.draw_structure(structure,data.floors[0],project_vector,0.5,pc.night,rows))
	for spec in data.light_fixtures:
		var fixture = LightFixtureNode.new()
		world.add_child(fixture)
		fixture.position = project(spec.position_cm)
		fixture.setup(spec,null,null,Node2D.new())
		fixture.add_child(fixture.light_layer)
		fixture.level_changed.connect(mark_lights_dirty)
		fixtures[spec.fixture_id] = fixture
	for d in data.devices:
		var id = d.device_key
		var fx = Fx.new()
		world.add_child(fx)
		fx.position = project(d.position_cm)
		if pc.category(id)=="curtain": fx.position.y -= 52
		draw_appliance(pc.category(id),fx.position)
		fx.bounds = Rect2(fx.position-Vector2(32,32),Vector2(64,64))
		effects[id] = fx
		chips[id] = {"text":""}
	configure_camera(2)
	update_devices()

func map_rooms() -> Array:
	return data.floors[0].rooms if not data.is_empty() else []

func camera_changed():
	world.scale = Vector2.ONE*ratio*2.0
	world.position = origin
	update_camera()

func label_entities() -> Array:
	var items := []
	for d in data.devices:
		var id: String = d.device_key
		items.append({"kind":"device","id":id,"room_id":d.room_id,"name":d.name,
			"point":project_cm(d.position_cm),"category":pc.category(id),"metric":chips[id].text,
			"on":pc.states.get(id,{}).get("on",false) and not pc.states.get(id,{}).get("offline",false)})
	var floor_data: Dictionary = data.floors[0]
	var layout := Art.opening_layout(floor_data)
	for row in layout.openings:
		items.append({"kind":"opening","id":row.opening.opening_id,"name":row.opening.get("name","门"),
			"point":project_structure_cm(row.center),
			"regions":Art.opening_hit_regions(row,project_structure_cm,ratio),
			"hit_size":(plane(row.b-row.a)*ratio).abs()+Vector2(12,12)})
	for item in data.furniture:
		var position := Geo.position(item)
		items.append({"kind":"furniture","id":item.furn_id,"name":item.get("name","家具"),
			"point":project_structure_cm(position),"hit_size":Vector2.ZERO if vector_furniture else Vector2(60,40)*ratio,
			"regions":Art.furniture_hit_regions(item,project_structure_cm,ratio) if vector_furniture else []})
	return items

func begin_primary(at: Vector2, hit: Dictionary) -> bool:
	if hit.get("kind")!="device" or not super.begin_primary(at,hit): return false
	labels.relayout()
	return true

func load_map(folder,version):
	var path = folder.path_join("manifest.json")
	if not FileAccess.file_exists(path): return false
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not manifest is Dictionary or not MapManifest.verify(folder,manifest): return false
	var files = {}
	for filename in ["house.json","furniture.json","devices.json","light_fixtures.json"]:
		var file = folder.path_join(filename)
		if not FileAccess.file_exists(file): return false
		files[filename] = JSON.parse_string(FileAccess.get_file_as_string(file))
	vector_furniture = files["house.json"].get("vector_furniture",false)
	data = MapPackageSchema.from_snapshot(files)
	if data.home_id!=pc.ws.home.home_id or data.map_version!=version: return false
	pc.ws.convert_positions(data,false)
	data.furniture = data.furniture.map(ScanFurniture.mapped)
	return true

func project(pos):
	return CoordTransform.cm_to_world_px(int(pos[0]),int(pos[1]),0)

func project_vector(pos: Vector2) -> Vector2:
	return plane(pos)*0.5

func project_structure_cm(pos: Vector2) -> Vector2:
	return origin+plane(pos)*ratio

func draw_appliance(kind,at):
	var body = Node2D.new()
	body.position = at
	world.add_child(body)
	world.move_child(body,world.get_child_count()-2)
	var trim = Color("553e32") if not pc.night else Color("28263a")
	var white = Color("fff1d9") if not pc.night else Color("a7abc6")
	if kind=="ac":
		for i in range(-22,23):
			var x = Vector2(i,roundi(-i*0.5))
			add_line(body,x-Vector2(0,15),x,trim,2)
			if abs(i)<21: add_line(body,x-Vector2(0,13),x-Vector2(0,3),white,1)
		add_line(body,Vector2(13,-11),Vector2(17,-13),Color("68a8a4"),1)
	elif kind=="lamp":
		add_line(body,Vector2(0,2),Vector2(0,33),trim,4)
		add_line(body,Vector2(-8,33),Vector2(8,33),trim,4)
		RoomBaseBaker.shape(body,[Vector2(-8,-9),Vector2(8,-9),Vector2(12,5),Vector2(-12,5)],trim)
		RoomBaseBaker.shape(body,[Vector2(-7,-8),Vector2(7,-8),Vector2(10,3),Vector2(-10,3)],white)

func add_line(parent,a,b,color,width):
	var line = Line2D.new()
	line.points = PackedVector2Array([a,b])
	line.width = width
	line.default_color = color
	parent.add_child(line)

func update_camera():
	var transform_px = get_viewport().get_final_transform()*world.global_transform
	var viewport_size = get_viewport().size
	if transform_px==previous_camera and viewport_size==previous_size: return
	previous_camera = transform_px
	previous_size = viewport_size
	masks.configure(viewport_size,transform_px,0)
	illumination.set_shader_parameter("viewport_size_px",Vector2(viewport_size))
	illumination.set_shader_parameter("camera_origin_px",transform_px.origin)
	illumination.set_shader_parameter("zoom",transform_px.x.length())

func update_devices():
	if data.is_empty() or not is_instance_valid(labels): return
	levels.clear()
	for d in data.devices:
		var id = d.device_key
		var state = pc.state_for(d)
		var kind = pc.category(id)
		chips[id].text = pc.device_metric(id)
		effects[id].visible = chips[id].text not in ["未知","状态未知","离线"] and d.get("model","") not in CloudMiotTransport.APPLIANCES
		if not effects[id].visible: continue
		effects[id].reduced = pc.reduced
		effects[id].configure(kind,state.merged({"night":pc.night},true))
		for key in pc.ws.fixture_ids(d):
			if state.get("on",false): levels[key] = maxf(levels.get(key,0),state.get("brightness",100)/100.0)
	for id in fixtures:
		fixtures[id].set_light(levels.get(id,0)>0,pc.reduced)
	mark_lights_dirty()
	labels.relayout()

func mark_lights_dirty():
	lights_dirty = true

func bind_lights():
	var points = PackedVector2Array()
	var colors = PackedColorArray()
	var rooms = PackedInt32Array()
	var bands = PackedVector4Array()
	var band_colors = PackedColorArray()
	var band_rooms = PackedInt32Array()
	var room_masks = {}
	for r in data.floors[0].rooms: room_masks[r.room_id] = int(r.room_mask_id)
	for spec in data.light_fixtures:
		var id = spec.fixture_id
		var power = levels.get(id,0)*fixtures[id].light_layer.modulate.a
		if power<=0: continue
		var profile = spec.get("light_profile",{})
		var rgb = profile.get("color_rgb",[1,0.48,0.16])
		var color = Color(rgb[0],rgb[1],rgb[2],power)
		var pos = Vector2(spec.position_cm[0],spec.position_cm[1])
		if profile.get("emitter_type")=="segment_pair":
			for segment in profile.get("segments_local_cm",[]):
				if bands.size()>=8: break
				var a = pos+Vector2(segment[0][0],segment[0][1])
				var b = pos+Vector2(segment[1][0],segment[1][1])
				bands.append(Vector4(a.x,a.y,b.x,b.y))
				band_colors.append(color)
				band_rooms.append(room_masks[spec.room_id])
		elif points.size()<16:
			points.append(pos)
			colors.append(color)
			rooms.append(room_masks[spec.room_id])
	for values in [points,colors,rooms]: values.resize(16)
	for values in [bands,band_colors,band_rooms]: values.resize(8)
	for pair in [["point_positions",points],["point_colors",colors],["point_room_id",rooms],
			["band_positions",bands],["band_colors",band_colors],["band_room_id",band_rooms]]:
		illumination.set_shader_parameter(pair[0],pair[1])
	lights_dirty = false

func _process(delta):
	if data.is_empty(): return
	update_camera()
	if lights_dirty: bind_lights()
	var visible_area = world.transform.affine_inverse()*Rect2(Vector2.ZERO,size)
	for fx in effects.values(): fx.advance(delta,visible_area)
