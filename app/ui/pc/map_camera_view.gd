extends Control

const Labels = preload("map_labels.gd")
const ZOOM_STEP := 1.15
const DRAG_THRESHOLD := 4.0
const WALL_HEIGHT := 120.0
var pc
var camera: Dictionary
var origin := Vector2.ZERO
var ratio := 1.0
var labels
var buttons := []
var gesture := {}

static func plane(cm: Vector2) -> Vector2:
	return Vector2(cm.x-cm.y,(cm.x+cm.y)*0.5)

static func cm_at(point: Vector2) -> Vector2:
	return Vector2(point.y+point.x*0.5,point.y-point.x*0.5)

static func xy(p) -> Vector2:
	return Vector2(p[0],p[1])

static func fit_rooms(rooms: Array) -> Array:
	var real := rooms.filter(func(r): return not r.get("placeholder",false) and not r.polygon_cm.is_empty())
	return rooms if real.is_empty() else real

static func room_bounds(rooms: Array) -> Rect2:
	var bounds := Rect2()
	var started := false
	for room in fit_rooms(rooms):
		for point in room.polygon_cm:
			var projected := plane(xy(point))
			bounds = bounds.expand(projected) if started else Rect2(projected,Vector2.ZERO)
			started = true
	return bounds

func project_cm(p) -> Vector2:
	return origin+plane(xy(p))*ratio

func point_cm(point: Vector2) -> Vector2:
	return cm_at((point-origin)/ratio)

func map_rooms() -> Array:
	return pc.ws.rooms()

func configure_camera(overlay_z := 0):
	clip_contents = true
	var id: String = pc.ws.home.home_id
	if not pc.map_cameras.has(id): pc.map_cameras[id] = {}
	camera = pc.map_cameras[id]
	if not camera.has("fit") or pc.camera_home != id:
		update_fit()
		pc.camera_home = id
	if not camera.has("scale"):
		camera.scale = camera.fit
		camera.center = camera.fit_center
	labels = Labels.new()
	labels.board = self
	labels.tier = camera.get("tier",-1)
	add_child(labels)
	labels.mouse_filter = MOUSE_FILTER_IGNORE
	labels.z_index = overlay_z
	labels.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for spec in [["−",zoom_steps.bind(-1)],["适应",fit_house],["＋",zoom_steps.bind(1)]]:
		var button = pc.ui.button(self,spec[0],0,0,36,36,spec[1],"surface",13)
		button.focus_mode = FOCUS_NONE
		button.z_index = overlay_z
		button.mouse_filter = MOUSE_FILTER_PASS
		buttons.append(button)
	resized.connect(apply_camera)
	mouse_exited.connect(func(): labels.hover_at(Vector2.INF))
	apply_camera()

func fit_area(bounds: Rect2) -> Rect2:
	return bounds.expand(bounds.position-Vector2(0,WALL_HEIGHT)).expand(bounds.end+Vector2(0,24))

func fit_scale(area: Rect2) -> float:
	var available := (size-Vector2(80,80)).max(Vector2.ONE)
	return minf(available.x/maxf(area.size.x,1),available.y/maxf(area.size.y,1))

func update_fit():
	var area := fit_area(room_bounds(pc.ws.rooms()))
	camera.fit = fit_scale(area)
	camera.fit_center = cm_at(area.get_center())

func fit_house():
	update_fit()
	set_camera(camera.fit,camera.fit_center)

func focus_map_room(id):
	for room in map_rooms():
		if room.room_id != id or room.polygon_cm.is_empty(): continue
		var area := fit_area(room_bounds([room]))
		set_camera(clampf(fit_scale(area),camera.fit*0.8,camera.fit*4),cm_at(area.get_center()))
		return

func zoom_steps(steps: float):
	zoom_at(size*0.5,steps)

func zoom_at(anchor: Vector2, steps: float):
	var next := clampf(ratio*pow(ZOOM_STEP,steps),camera.fit*0.8,camera.fit*4)
	if is_equal_approx(ratio,next):
		pc.ui.select("")
		labels.relayout()
		return
	set_camera(next,point_cm(anchor)-cm_at((anchor-size*0.5)/next))

func set_camera(next: float, center: Vector2):
	camera.scale = next
	camera.center = cm_at(limit_center(plane(center),next))
	pc.ui.select("")
	apply_camera()

func limit_center(requested: Vector2, scale: float) -> Vector2:
	var reach := (size*0.5-Vector2(80,80)).max(Vector2.ZERO)/scale
	var offsets := [reach,Vector2(-reach.x,reach.y),-reach,Vector2(reach.x,-reach.y)]
	var result := requested
	var best := INF
	# A center inside one expanded room outline keeps its floor inside the viewport margins.
	for room in map_rooms():
		var poly := PackedVector2Array()
		for p in room.polygon_cm: poly.append(plane(xy(p)))
		var indices := Geometry2D.triangulate_polygon(poly)
		for i in range(0,indices.size(),3):
			var points := PackedVector2Array()
			for j in 3:
				for offset in offsets: points.append(poly[indices[i+j]]+offset)
			var allowed := Geometry2D.convex_hull(points)
			if Geometry2D.is_point_in_polygon(requested,allowed): return requested
			for j in range(1,allowed.size()):
				var point := Geometry2D.get_closest_point_to_segment(requested,allowed[j-1],allowed[j])
				var distance := point.distance_squared_to(requested)
				if distance<best:
					best = distance
					result = point
	return result

func apply_camera():
	ratio = camera.scale
	origin = size*0.5-plane(camera.center)*ratio
	for i in buttons.size():
		buttons[i].position = size-Vector2(132-40*i,48)
	camera_changed()
	labels.relayout()
	queue_redraw()

func camera_changed():
	pass

func room_at(point: Vector2) -> String:
	var cm := point_cm(point)
	var rooms := map_rooms()
	for i in range(rooms.size()-1,-1,-1):
		var room: Dictionary = rooms[i]
		var poly := PackedVector2Array()
		for p in room.polygon_cm: poly.append(xy(p))
		if Geometry2D.is_point_in_polygon(cm,poly): return room.room_id
	return ""

func _gui_input(event):
	if not is_instance_valid(labels) or pc.ws.busy: return
	if event is InputEventMouseMotion:
		if gesture:
			if gesture.has("pan"):
				var delta: Vector2 = event.position-gesture.start
				if gesture.moved or delta.length()>=DRAG_THRESHOLD:
					gesture.moved = true
					set_camera(ratio,gesture.center-cm_at(delta/ratio))
			else:
				move_primary(event.position)
		labels.hover_at(event.position)
		return
	if not event is InputEventMouseButton: return
	var at: Vector2 = event.position
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		if event.pressed:
			var steps: float = event.factor if event.factor>0 else 1.0
			zoom_at(at,steps if event.button_index==MOUSE_BUTTON_WHEEL_UP else -steps)
			labels.hover_at(at)
		accept_event()
		return
	if event.button_index not in [MOUSE_BUTTON_LEFT,MOUSE_BUTTON_MIDDLE]: return
	var middle: bool = event.button_index==MOUSE_BUTTON_MIDDLE
	if event.pressed:
		if gesture: return
		var placing: bool = pc.placing!=""
		if not middle and placing and begin_primary(at,{}):
			gesture = {"button":event.button_index}
			return
		var hit: Dictionary = labels.hit_at(at)
		var focus: String = room_at(at)
		if not middle and hit.get("kind")=="room":
			pc.focus_room(hit.id)
			return
		if not middle and hit.has("members"):
			open_cluster(hit)
			return
		if not middle and not placing and begin_primary(at,hit):
			gesture = {"button":event.button_index}
			return
		if not middle and event.double_click and not focus.is_empty():
			pc.focus_room(focus)
			return
		gesture = {"pan":true,"button":event.button_index,"start":at,"center":camera.center,"moved":false}
	elif gesture.get("button")==event.button_index:
		var finished := gesture
		gesture = {}
		if not finished.has("pan"):
			end_primary(at)
		elif not middle and not finished.moved:
			clear_selection()

func begin_primary(_at: Vector2, hit: Dictionary) -> bool:
	if hit.is_empty(): return false
	pc.choose(hit.kind,hit.id)
	return true

func move_primary(_at: Vector2):
	pass

func end_primary(_at: Vector2):
	pass

func clear_selection():
	pc.ui.select("")
	labels.relayout()

func open_cluster(hit: Dictionary):
	var members: Array = hit.members
	var maximum: float = camera.fit*4
	if ratio<maximum and not is_equal_approx(ratio,maximum):
		var spacing := INF
		for i in members.size():
			for j in range(i):
				spacing = minf(spacing,members[i].point.distance_to(members[j].point))
		var next := minf(maximum,maxf(ratio*ZOOM_STEP,ratio*22.1/maxf(spacing,0.01)))
		var center := Vector2.ZERO
		for member in members: center += member.point
		set_camera(next,point_cm(center/members.size()))
		return
	var current: String = pc.selected if pc.editing else pc.ui.selected
	var index := members.find_custom(func(member): return member.id==current)
	var member: Dictionary = members[(index+1)%members.size()]
	pc.choose(member.kind,member.id)

func label_entities() -> Array:
	return []

func pending_count(_id: String) -> int:
	return 0
