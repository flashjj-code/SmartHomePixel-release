extends Node

const Fx = preload("res://render/anim/device_fx_manager.gd")
const Fixture = preload("res://render/light_fixture_node.gd")
const Router = preload("res://render/anim/fx_switch_router.gd")
const ROOM = [Vector2(158,117),Vector2(320,40),Vector2(482,117),Vector2(482,251),Vector2(320,330),Vector2(158,251)]
const SPOTS = {"ac":Vector2(297,79),"air":Vector2(462,222),"tv":Vector2(417,176),
	"curtain":Vector2(225,105),"switch":Vector2(167,228),"lamp":Vector2(181,176),
	"strip":Vector2(397,84),"vacuum":Vector2(350,283),"heater":Vector2(402,124),
	"washer":Vector2(386,225),"speaker":Vector2(438,201),"security":Vector2(301,132),
	"fan":Vector2(380,210),"humidifier":Vector2(266,230)}
var room := Node2D.new()
var interior := Polygon2D.new()
var lamps := {}
var devices := {}
var states := {}
var lighting = preload("res://render/living_room_lighting.gd").new()
var uniform_updates: int:
	get: return lighting.writes
var reduced := false
var night := false
var base: Sprite2D
var night_base: Texture2D
const DAY = preload("res://assets/living-room-day.png")
var _phone := false
var _control: Object
var _control_visible := false
var _capture: Capture
var _capture_diagnostics := false

func background():
	var sprite := Sprite2D.new()
	sprite.texture = DAY
	sprite.centered = false
	sprite.scale = Vector2(640,360)/Vector2(sprite.texture.get_size())
	return sprite

func _ready():
	Engine.max_fps = 30
	get_tree().auto_accept_quit = false
	_phone = _phone_mode()
	if _phone:
		get_window().size_changed.connect(_update_phone_canvas)
		_update_phone_canvas()
		var smoke := not OS.get_environment("SMARTHOME_UI_SMOKE").is_empty()
		var direct := smoke or "--capture" in OS.get_cmdline_user_args()
		if OS.get_environment("SMARTHOME_I1_DIAGNOSTIC") == "1":
			print("I1_ENTRY_PROBE phone=true direct=%s bridge=%s" % [direct, Engine.has_singleton("MijiaControlBridge")])
		if not direct and Engine.has_singleton("MijiaControlBridge"):
			_control = Engine.get_singleton("MijiaControlBridge")
		else:
			_open_capture()
		if smoke:
			add_child(load("res://tests/ui/phone/ios_smoke.gd").new())
		return
	add_child(room)
	night_base = RoomBaseBaker.living_night(self,Vector2i(640,360))
	base = background()
	room.add_child(base)
	interior.polygon = PackedVector2Array(ROOM)
	interior.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	room.add_child(interior)
	resize_room()
	add_child(lighting)
	lighting.setup(self)
	for id in lighting.FIXTURES:
		var light = Fixture.new()
		interior.add_child(light)
		light.set_process(false)
		var halo = Node2D.new()
		halo.material = lighting.material
		light.add_child(halo)
		if id=="lamp":
			RoomBaseBaker.shape(light,[Vector2(180,185),Vector2(182,185),Vector2(182,248),Vector2(180,248)],Color("292b3c"))
			RoomBaseBaker.shape(light,[Vector2(172,248),Vector2(181,245),Vector2(190,248),Vector2(190,251),Vector2(181,254),Vector2(172,251)],Color("36394a"))
		var shape = [Vector2(173,166),Vector2(189,166),Vector2(194,187),Vector2(181,190),Vector2(168,187)]
		if id=="strip": shape = [Vector2(321,44),Vector2(478,120),Vector2(478,122),Vector2(321,46)]
		var off = RoomBaseBaker.shape(light,shape,Color("34394c"))
		var on = RoomBaseBaker.shape(light,shape,Color("ffecaa",0.65))
		light.setup(lighting.FIXTURES[id],off,on,halo)
		lamps[id] = light
		light.level_changed.connect(sync_light.bind(id))
		apply_device(id,{"on":false,"brightness":80})
	apply_device("ac",{"on":true,"mode":"cool","temperature":24})
	apply_device("curtain",{"current_position":100})
	apply_device("air",{"offline":true})
	apply_device("tv",{"on":false})
	get_viewport().size_changed.connect(resize_room)
	add_child(preload("res://ui/controls.gd").new())

func _open_capture(diagnostics_only := false) -> void:
	if is_instance_valid(_capture):
		return
	var capture := Capture.new()
	capture.name = "Capture"
	capture.diagnostics_only = diagnostics_only
	_capture_diagnostics = diagnostics_only
	if OS.get_environment("SMARTHOME_UI_SMOKE_SUPPORTED") == "1":
		capture._bridge = load("res://tests/ui/phone/smoke_bridge.gd").new()
	if OS.get_environment("SMARTHOME_UI_SMOKE_KEYCHAIN") == "1":
		capture._keychain = load("res://tests/ui/phone/smoke_keychain.gd").new()
	if _control:
		capture.return_to_control.connect(_close_capture)
		capture.control_available = true
	_capture = capture
	add_child(capture)

func _close_capture() -> void:
	if not is_instance_valid(_capture) or not (_capture_diagnostics or _capture.can_return_to_control()):
		return
	remove_child(_capture)
	_capture.queue_free()
	_capture = null
	_capture_diagnostics = false

func _phone_mode() -> bool:
	return OS.has_feature("mobile") or "--capture" in OS.get_cmdline_user_args()

func _update_phone_canvas() -> void:
	var size := get_window().size
	if size.x <= 0 or size.y <= 0:
		return
	var target := Vector2i(844, 390) if size.x > size.y else Vector2i(390, 844)
	if get_window().content_scale_size != target:
		get_window().content_scale_size = target
	get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND

func resize_room(zoom := 1.0):
	var size = get_viewport().get_visible_rect().size
	room.scale = Vector2.ONE*minf(size.x/360,size.y/360)*zoom
	room.position = size/2-Vector2(320,180)*room.scale

func in_view() -> bool:
	return room.visible and Rect2(room.position+Vector2(150,22)*room.scale,Vector2(340,322)*room.scale).intersects(get_viewport().get_visible_rect())

func sync_light(id):
	if not in_view(): return
	var halo = lamps[id].light_layer
	var power = halo.modulate.a*states[id].get("brightness",100)/100.0
	lighting.set_power(id,power)

func apply_device(id, data):
	states[id] = data.duplicate(true)
	if id in lamps:
		lamps[id].set_light(data.on,reduced)
		sync_light(id)
		return
	if id=="switch":
		for key in Router.targets(data):
			if key in lamps:
				apply_device(key,{"on":data.on,"brightness":states[key].brightness})
	if not devices.has(id):
		var node = Fx.new()
		node.position = SPOTS[id]
		node.bounds = Rect2(150,22,340,322)
		interior.add_child(node)
		devices[id] = node
	devices[id].configure(id,data)

func set_reduced(value):
	reduced = value
	for node in devices.values(): node.reduced = value
	for lamp in lamps.values(): lamp.set_light(lamp.is_on,true)

func set_night(value):
	night = value
	base.texture = night_base if night else DAY
	base.scale = Vector2(640,360)/base.texture.get_size()
	var curtain = states.curtain.duplicate()
	curtain.night = night
	apply_device("curtain",curtain)
	devices.curtain.modulate = Color("566287") if night else Color.WHITE

func _process(delta):
	if not _phone:
		tick(delta)
	elif _control and not is_instance_valid(_capture):
		if not _control_visible:
			_control_visible = _control.show_control()
		elif _control.take_diagnostics_request():
			_control.hide_control()
			_control_visible = false
			_open_capture(true)
		elif _control.take_capture_request():
			_control.hide_control()
			_control_visible = false
			_open_capture()

func _exit_tree() -> void:
	if _control_visible and _control:
		_control.hide_control()
	if _phone:
		room.free()
		interior.free()
		lighting.free()

func tick(delta):
	var visible_room := in_view()
	var view := Rect2(150,22,340,322) if visible_room else Rect2()
	for node in devices.values(): node.advance(delta,view)
	if visible_room:
		lighting.camera(room)
		for id in lamps:
			lamps[id]._process(delta)
			sync_light(id)

var save_failed := false

func restore_session(result: Dictionary):
	if not has_node("Controls"):
		return
	if result.get("ok") and result.get("crashed_last_time"):
		var summary = result.recovery
		var utc = Time.get_unix_time_from_datetime_string(summary.recovered_at_utc.trim_suffix("Z"))
		var local = Time.get_time_string_from_unix_time(utc+8*3600).left(5)
		$Controls.recovered(local,summary.room_count,summary.furniture_count,summary.device_count)

func can_exit() -> bool:
	if not has_node("Controls"):
		return true
	var pending = states.values().any(func(s): return s.get("pending",false))
	return $Controls.request_exit(pending,save_failed)

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_node_ready() and can_exit():
		get_tree().quit()

const Capture = preload("res://ui/capture/capture_flow.gd")
