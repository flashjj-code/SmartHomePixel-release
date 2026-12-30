extends Node

const Night = preload("living_room_night.gd")
const ORIGIN = Vector2(320,40)
const ROOM_ID = 1
const OCCLUDERS = [Night.TABLE,Night.SHELF]
const FIXTURES = {
	"lamp":{"fixture_id":"lamp","room_id":"living","transition_sec":0.3,
		"position_cm":{"x":277,"y":555,"z":0},
		"light_profile":{"emitter_type":"point_dual","color_rgb":[1.0,0.48,0.16],
			"wall_offset_cm":[0,0,132],"floor_offset_cm":[143,63,0],
			"wall_sigma_cm":200,"wall_falloff_k":1.65,"wall_weight":0.54,
			"floor_sigma_cm":340,"floor_falloff_k":1.75,"floor_weight":0.22}},
	"strip":{"fixture_id":"strip","room_id":"living","transition_sec":0.3,
		"position_cm":{"x":277,"y":277,"z":264},
		"light_profile":{"emitter_type":"segment_pair","color_rgb":[1.0,0.48,0.16],
			"segments_local_cm":[[[0,0,0],[307,-7,0]]],
			"sigma_cm":70,"falloff_k":1.35,"weight":0.24}}
}
var ids := RoomIdBufferPass.new()
var material := ShaderMaterial.new()
var writes := 0
var powers := {}
var last_camera: Transform2D
var last_size := Vector2i.ZERO

func bind(key, value):
	material.set_shader_parameter(key,value)
	writes += 1

func setup(home):
	ids.name = "RoomIds"
	home.add_child(ids)
	material.shader = preload("shaders/room_lighting.gdshader")
	home.base.material = material
	camera(home.room)
	var cm := []
	for v in home.ROOM:
		cm.append([2*v.y+v.x,2*v.y-v.x])
	ids.draw_room({"room_mask_id":ROOM_ID,"polygon_cm":cm})
	for polygon in OCCLUDERS:
		var source := Polygon2D.new()
		source.polygon = PackedVector2Array(polygon)
		source.color = Color.TRANSPARENT
		home.room.add_child(source)
		ids.add_occluder(source,2)
	bind("room_mask_tex",ids.room_id_subviewport.get_texture())
	for spec in FIXTURES.values(): configure_fixture(spec)

func camera(room):
	var transform: Transform2D = room.get_viewport().get_final_transform()*room.global_transform
	var size: Vector2i = room.get_viewport().size
	if size == last_size and transform == last_camera: return
	if size != last_size:
		ids.configure(size,transform,0)
		bind("viewport_size_px",Vector2(size))
	else:
		ids.update_if_needed(transform,"")
	bind("camera_origin_px",transform*ORIGIN)
	bind("zoom",transform.x.length())
	last_camera = transform
	last_size = size

static func ground(v) -> Vector2:
	return Vector2(v[0]-v[2],v[1]-v[2])

func configure_fixture(spec):
	var pos = spec.position_cm
	var p := ground([pos.x,pos.y,pos.z])
	var profile = spec.light_profile
	if profile.emitter_type=="point_dual":
		var points := PackedVector2Array()
		points.resize(16)
		points[0] = p
		var rooms := PackedInt32Array()
		rooms.resize(16)
		rooms[0] = ROOM_ID
		bind("point_positions",points)
		bind("point_room_id",rooms)
		for key in ["wall","floor"]:
			bind(key+"_offset_cm",ground(profile[key+"_offset_cm"]))
			bind(key+"_profile",Vector3(profile[key+"_sigma_cm"],profile[key+"_falloff_k"],profile[key+"_weight"]))
	else:
		var lines := PackedVector4Array()
		lines.resize(8)
		var rooms := PackedInt32Array()
		rooms.resize(8)
		for i in profile.segments_local_cm.size():
			var pair = profile.segments_local_cm[i]
			var a := p+ground(pair[0])
			var b := p+ground(pair[1])
			lines[i] = Vector4(a.x,a.y,b.x,b.y)
			rooms[i] = ROOM_ID
		bind("band_positions",lines)
		bind("band_room_id",rooms)
		bind("band_profile",Vector3(profile.sigma_cm,profile.falloff_k,profile.weight))

func set_power(id, power):
	if powers.get(id)==power: return
	powers[id] = power
	var profile = FIXTURES[id].light_profile
	var rgb = profile.color_rgb
	var point = profile.emitter_type=="point_dual"
	var colors := PackedColorArray()
	colors.resize(16 if point else 8)
	for i in (1 if point else profile.segments_local_cm.size()):
		colors[i] = Color(rgb[0],rgb[1],rgb[2],power)
	bind("point_colors" if point else "band_colors",colors)
