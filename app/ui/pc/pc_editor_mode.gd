extends "map_camera_view.gd"

const Art = preload("map_art.gd")
const Geo = preload("map_geometry.gd")
const Furniture = preload("furniture_geometry.gd")
var drag = {}
var grips := Node2D.new()
var handles = []
var furniture_handles := []

func project(p) -> Vector2:
	return project_cm(p)

func world(point):
	var cm := point_cm(point)
	return [snappedi(roundi(cm.x),5),snappedi(roundi(cm.y),5)]

func _ready():
	add_child(grips)
	grips.z_index = 1
	grips.draw.connect(draw_handles)

func project_vector(cm: Vector2) -> Vector2:
	return origin+plane(cm)*ratio

func floor_plan() -> Dictionary:
	var floor_data: Dictionary = pc.ws.home.floors[0]
	if drag.get("kind")!="opening" or not drag.has("destination"): return floor_data
	var moved := floor_data.duplicate()
	var hit: Dictionary = drag.destination
	moved.openings = floor_data.openings.map(func(opening):
		if opening.opening_id==drag.id:
			return opening.merged({"position_cm":Geo.cm(hit.point),"room_id":hit.wall.room_id},true)
		if opening.opening_id==hit.get("mate_id"):
			return opening.merged({"position_cm":Geo.cm(hit.mate_point)},true)
		return opening)
	return moved

func room_passes(ws):
	var floors = []
	var walls = []
	for r in ws.rooms():
		var poly = PackedVector2Array()
		var center = Vector2.ZERO
		for p in r.polygon_cm:
			var pt = project(p)
			poly.append(pt)
			center += pt
		if poly.size()>0: center /= poly.size()
		floors.append({"room":r,"poly":poly,"center":center,"depth":center.y})
		for i in poly.size():
			var a = poly[i-1]
			var b = poly[i]
			if b.x>a.x:
				walls.append({"room_id":r.room_id,"a":a,"b":b,"depth":(a.y+b.y)*0.5,"max_y":maxf(a.y,b.y),"min_x":minf(a.x,b.x)})
	floors.sort_custom(func(u,v):
		if u.depth!=v.depth: return u.depth<v.depth
		return u.room.room_id<v.room.room_id)
	# Projected base y increases toward the viewer.
	walls.sort_custom(func(u,v):
		if u.depth!=v.depth: return u.depth<v.depth
		if u.max_y!=v.max_y: return u.max_y<v.max_y
		return u.min_x<v.min_x)
	return {"floors":floors,"walls":walls}

func _draw():
	var face := Color("59444b") if pc.night else Color("dba36e")
	for entry in room_passes(pc.ws).floors:
		var poly: PackedVector2Array = entry.poly
		if poly.size()<3: continue
		draw_colored_polygon(poly,face)
		if poly.size()!=4: continue
		for row in 18:
			var near := poly[0].lerp(poly[3],row/18.0)
			var far := poly[1].lerp(poly[2],row/18.0)
			var step := (poly[3]-poly[0])/18.0
			draw_line(near,far,face.darkened(0.13),2)
			draw_line(near+Vector2(0,2),far+Vector2(0,2),face.lightened(0.10),1)
			for j in 4:
				var seam := near.lerp(far,(j+0.25+0.5*(row%2))/4.0)
				draw_line(seam,seam+step,face.darkened(0.14),1)
				draw_line(seam+step*0.6,seam+step*0.6+(far-near)*0.07,face.lightened(0.06),2)
	var items := label_entities()
	var furniture := Art.furniture_rows(self,furniture_items(),project_vector,ratio,pc.night,pc.ui.wood.tone("accent"))
	var selected: String = pc.selected if pc.editing and pc.kind=="opening" else ""
	Art.draw_structure(self,floor_plan(),project_vector,ratio,pc.night,furniture,selected)
	for item in items:
		if item.kind!="fixture": continue
		draw_circle(item.point,12*ratio,Color("613c28"))
		draw_circle(item.point,9*ratio,Color("fff1b8"))
	if pc.location: draw_circle(project(pc.location),12,pc.ui.wood.tone("accent"))
	grips.queue_redraw()

func furniture_items() -> Array:
	return pc.ws.items("furniture").map(func(item):
		return drag.spec if drag.get("id")==item.furn_id and drag.has("spec") else item)

func draw_handles():
	handles.clear()
	furniture_handles.clear()
	var ws = pc.ws
	if not pc.editing or not ws.pending().is_empty(): return
	var room: Dictionary = ws.find("room",pc.room_id)
	if room.is_empty(): return
	var poly := PackedVector2Array(room.polygon_cm.map(project))
	if poly.is_empty(): return
	var center := Vector2.ZERO
	for b in poly: center += b
	center /= poly.size()
	for i in poly.size():
		var mid := (poly[i-1]+poly[i])/2
		var delta := mid-center
		var edge := (0 if delta.x<0 else 1) if delta.x*delta.y>0 else (3 if delta.x>0 else 2)
		handles.append([mid,edge])
		grips.draw_rect(Rect2(mid-Vector2(9,9),Vector2(18,18)),Color("583723"))
		grips.draw_rect(Rect2(mid-Vector2(6,6),Vector2(12,12)),Color("fff8ec"))

	var item: Dictionary = pc.ws.find("furniture",pc.selected) if pc.kind=="furniture" else {}
	if drag.has("spec") and drag.id==item.get("furn_id"): item = drag.spec
	if item.is_empty(): return
	var box := Furniture.footprint(item)
	if (box.size.x+box.size.y)*ratio<40 and not drag.has("resize_axis"): return
	for x_axis in [true,false]:
		var point := project_vector(Vector2(box.end.x,box.get_center().y) if x_axis else Vector2(box.get_center().x,box.end.y))
		furniture_handles.append({"point":point,"axis":0 if x_axis else 1})
		grips.draw_rect(Rect2(point-Vector2(9,9),Vector2(18,18)),pc.ui.wood.tone("line"))
		grips.draw_rect(Rect2(point-Vector2(6,6),Vector2(12,12)),pc.ui.wood.tone("knob"))
	if drag.has("resize_axis"):
		var size := Furniture.dimensions(item)
		var text := "%d × %d"%[size.x,size.y]
		var pos: Vector2 = furniture_handles[drag.resize_axis].point+Vector2(12,0)
		var font: Font = pc.ui.wood.default_font
		var width := font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x
		grips.draw_rect(Rect2(pos-Vector2(3,14),Vector2(width+6,20)),pc.ui.wood.tone("surface"))
		grips.draw_string(font,pos,text,HORIZONTAL_ALIGNMENT_LEFT,-1,13,pc.ui.wood.tone("ink"))

func pending_count(id: String) -> int:
	return pc.ws.pending().filter(func(d): return (pc.target if d.device_key==pc.placing else d.room_id)==id).size()

func label_entities() -> Array:
	var items := []
	var ws = pc.ws
	var floor_data := floor_plan()
	var layout := Art.opening_layout(floor_data,pc.selected)
	for kind in ["opening","furniture","fixture","device"]:
		var source: Array = ws.items(kind)
		if kind=="opening": source = Geo.visible_openings(floor_data.openings,floor_data.rooms,pc.selected,layout.walls)
		if kind=="furniture": source = furniture_items()
		for item in source:
			if item.get("pending",false): continue
			var id: String = item[ws.keys[kind]]
			var point: Vector2 = drag.point if drag.get("id")==id and drag.has("point") else project_vector(Geo.position(item))
			var entry := {"point":point,"kind":kind,"id":id,"name":item.name,"room_id":item.room_id,
				"rotation":item.get("rotation_deg",0)}
			match kind:
				"device": entry.category = pc.category(id)
				"opening":
					entry.hit_size = Vector2(28,28)
					for row in layout.openings:
						if row.opening.opening_id!=id: continue
						entry.point = project_vector(row.center)
						entry.hit_size = (project_vector(row.b)-project_vector(row.a)).abs()+Vector2(12,12)
						entry.regions = Art.opening_hit_regions(row,floor_data.rooms,project_vector,ratio)
						break
				"furniture":
					entry.point = project_vector(Geo.position(item))
					entry.hit_size = Vector2.ZERO
					entry.regions = Art.furniture_hit_regions(item,project_vector,ratio)
				"fixture": entry.hit_size = (Vector2.ONE*24*ratio).max(Vector2(28,28))
			items.append(entry)
	return items

func begin_primary(at: Vector2, hit: Dictionary) -> bool:
	if pc.placing!="":
		var cm := point_cm(at)
		if not pc.ws.inside(pc.target,[cm.x,cm.y]): return false
		drag = {"place":true,"start":at,"point":at}
		return true
	for handle in furniture_handles:
		if Rect2(handle.point-Vector2(9,9),Vector2(18,18)).has_point(at):
			var item: Dictionary = Furniture.typed(pc.ws.find("furniture",pc.selected))
			drag = {"id":pc.selected,"resize_axis":handle.axis,"start":at,"base":item,"spec":item}
			return true
	for handle in handles:
		if Rect2(handle[0]-Vector2(9,9),Vector2(18,18)).has_point(at):
			drag = {"edge":handle[1],"start":at}
			return true
	if hit.is_empty(): return false
	if not pc.editing: return super.begin_primary(at,hit)
	var item: Dictionary = pc.ws.find(hit.kind,hit.id)
	var point := project_vector(Geo.position(item))
	drag = {"kind":hit.kind,"id":hit.id,"point":point,"offset":point-at,"start":at}
	return true

func furniture_resize_at(at: Vector2) -> Dictionary:
	var axis: int = drag.resize_axis
	var base: Dictionary = drag.base
	var box := Furniture.footprint(base)
	var delta := point_cm(at)-point_cm(drag.start)
	var width := Furniture.size_axis(box.size[axis]+delta[axis])
	var field := "w" if (axis+posmod(roundi(base.get("rotation_deg",0)/90.0),2))%2==0 else "d"
	var room: Dictionary = pc.ws.find("room",base.room_id)
	var polygon := PackedVector2Array(room.polygon_cm.map(Geo.xy))
	var next := size_from_fixed_edge(base,box,axis,field,width)
	var footprint := Furniture.footprint(next)
	if Furniture.fits(footprint.get_center(),footprint.size,polygon): return next
	var first := ceili(box.size[axis]/Furniture.STEP_CM)
	var last := floori(width/float(Furniture.STEP_CM))
	var best: Dictionary = drag.spec
	while first<=last:
		var middle := floori((first+last)*0.5)
		next = size_from_fixed_edge(base,box,axis,field,middle*Furniture.STEP_CM)
		footprint = Furniture.footprint(next)
		if Furniture.fits(footprint.get_center(),footprint.size,polygon):
			best = next
			first = middle+1
		else:
			last = middle-1
	return best

func size_from_fixed_edge(base: Dictionary, box: Rect2, axis: int, field: String, length: int) -> Dictionary:
	var next := base.duplicate(true)
	next.size_cm[field] = length
	var position := Geo.position(base)
	position[axis] = box.position[axis]+floorf(length*0.5)
	next.position_cm = Geo.cm(position)
	return next

func move_primary(at: Vector2):
	if drag.has("resize_axis"):
		drag.spec = furniture_resize_at(at)
		labels.relayout()
		queue_redraw()
		return
	if drag.has("offset") and (drag.get("moved",false) or at.distance_to(drag.start)>=DRAG_THRESHOLD):
		drag.moved = true
		var point: Vector2 = at+drag.offset
		if drag.kind=="opening":
			var hit: Dictionary = pc.ws.opening_destination(pc.ws.find("opening",drag.id),point_cm(point))
			if hit.is_empty():
				drag.erase("destination")
				drag.point = project(pc.ws.find("opening",drag.id).get("position_cm",[0,0]))
			else:
				drag.destination = hit
				drag.point = project_vector(hit.point)
		elif drag.kind=="furniture":
			var item: Dictionary = pc.ws.find("furniture",drag.id)
			var next: Dictionary = pc.ws.furniture_destination(Furniture.typed(item),point_cm(point))
			if not next.is_empty(): drag.spec = next
		else:
			drag.point = point
		labels.relayout()
		queue_redraw()

func end_primary(at: Vector2):
	if drag.has("resize_axis") and at.distance_to(drag.start)>=DRAG_THRESHOLD:
		drag.spec = furniture_resize_at(at)
	var completed: Dictionary = drag
	drag = {}
	var pos = world(at)
	if completed.has("place"):
		if pc.ws.inside(pc.target,pos): pc.location = pos
	elif completed.has("resize_axis"):
		if at.distance_to(completed.start)>=DRAG_THRESHOLD and completed.spec!=completed.base:
			pc.ws.edit("furniture",completed.id,completed.spec)
		pc.refresh()
		return
	elif completed.has("edge"):
		if at.distance_to(completed.start)>=DRAG_THRESHOLD:
			if not pc.ws.resize(completed.edge,pos[0 if completed.edge<2 else 1],pc.room_index()) and pc.ws.resize_blocked_by_furniture:
				pc.ui.notice("房间放不下")
	else:
		pc.kind = completed.kind
		pc.selected = completed.id
		if at.distance_to(completed.start)>=DRAG_THRESHOLD:
			var point: Vector2 = at+completed.offset
			if pc.kind=="furniture":
				var item: Dictionary = pc.ws.find("furniture",pc.selected)
				var next: Dictionary = pc.ws.furniture_destination(Furniture.typed(item),point_cm(point))
				if not next.is_empty() and next!=item: pc.ws.edit("furniture",pc.selected,next)
			else:
				pc.ws.move(pc.kind,pc.selected,[point_cm(point).x,point_cm(point).y] if pc.kind=="opening" else world(point))
		var item = pc.ws.find(pc.kind,pc.selected)
		pc.room_id = item.room_id
	pc.refresh()

func clear_selection():
	if pc.selected!="":
		pc.selected = ""
		pc.refresh()
	else:
		super.clear_selection()
