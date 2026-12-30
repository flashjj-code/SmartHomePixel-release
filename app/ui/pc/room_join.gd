extends RefCounted

const Geo = preload("map_geometry.gd")
const EPSILON := 0.01
const CHECKED := "legacy_room_join_checked"

static func plan(floor_plan: Dictionary) -> Dictionary:
	var rooms := {}
	var walls := []
	for room in floor_plan.rooms:
		if room.get("placeholder",false): continue
		rooms[room.room_id] = room
		walls.append_array(Geo.polygon_edges(room.polygon_cm,room.room_id))
	var links := door_links(floor_plan.openings,rooms,walls)
	var graph := {}
	for link in links:
		var a: String = link.a
		var b: String = link.b
		if not graph.has(a): graph[a] = []
		if not graph.has(b): graph[b] = []
		graph[a].append({"room":b,"shift":link.shift,"error":link.error})
		graph[b].append({"room":a,"shift":-link.shift,"error":link.error})
	var visited := {}
	var applied := {}
	var notice := ""
	for id in graph:
		if visited.has(id): continue
		var component := solve(id,graph)
		visited.merge(component.shifts)
		if component.error!="":
			notice = component.error
			continue
		var shifts: Dictionary = component.shifts
		var anchor := stationary_room(rooms,shifts)
		var offset: Vector2 = shifts[anchor]
		for room_id in shifts:
			var shift: Vector2 = shifts[room_id]-offset
			shifts[room_id] = shift.round()
		if has_overlap(rooms,applied.merged(shifts)):
			notice = "房间重叠，未贴合"
		else:
			applied.merge(shifts)
	return {"shifts":applied,"notice":notice}

static func door_links(openings: Array, rooms: Dictionary, walls: Array) -> Array:
	var outgoing := {}
	for opening in openings:
		var from: String = opening.room_id
		var to: String = opening.get("target_room_id","")
		if from==to or not rooms.has(from) or not rooms.has(to) or not Geo.is_door(opening): continue
		if not outgoing.has(from): outgoing[from] = {}
		if not outgoing[from].has(to): outgoing[from][to] = []
		outgoing[from][to].append(opening)
	var links := []
	for a in outgoing:
		for b in outgoing[a]:
			if a>=b or not outgoing.get(b,{}).has(a): continue
			var first: Array = outgoing[a][b].duplicate()
			var second: Array = outgoing[b][a].duplicate()
			var pairs := Geo.door_pairs(first+second,walls)
			var joined := false
			for door in first:
				var mate: Dictionary = pairs.get(door.opening_id,{})
				if mate.is_empty(): continue
				var link := door_link(a,b,door,mate,walls)
				if link.error!="" or link.shift!=Vector2.ZERO: continue
				links.append(link)
				joined = true
				break
			if joined: continue
			if first.size()==1 and second.size()==1:
				links.append(door_link(a,b,first[0],second[0],walls))
			elif not first.is_empty() and not second.is_empty():
				links.append({"a":a,"b":b,"shift":Vector2.ZERO,"error":"多门对应不明确，未贴合"})
	return links

static func door_link(a: String,b: String,door: Dictionary,mate: Dictionary,walls: Array) -> Dictionary:
	var first := Geo.nearest(walls,Geo.position(door),a)
	var second := Geo.nearest(walls,Geo.position(mate),b)
	var link := {"a":a,"b":b,"shift":Vector2.ZERO,"error":""}
	if first.is_empty() or second.is_empty() or not Geo.opposite_wall(first.wall,second.wall,INF):
		link.error = "门的朝向不符，未贴合"
		return link
	var delta: Vector2 = first.point-second.point
	if absf(delta.dot(first.wall.axis))<=Geo.PAIR_CM and absf(delta.dot(first.wall.out))<=Geo.PAIR_CM:
		return link
	for side in [[first,door],[second,mate]]:
		var hit: Dictionary = side[0]
		var width: float = side[1].get("width_cm",90)
		if hit.point.distance_to(hit.wall.a)+EPSILON<width*0.5 or hit.point.distance_to(hit.wall.b)+EPSILON<width*0.5:
			link.error = "门靠近墙角，未贴合"
			return link
	link.shift = delta
	return link

static func solve(start: String, graph: Dictionary) -> Dictionary:
	var shifts := {start:Vector2.ZERO}
	var queue := [start]
	var error := ""
	while not queue.is_empty():
		var id: String = queue.pop_front()
		for edge in graph[id]:
			var next: Vector2 = shifts[id]+edge.shift
			if edge.error!="":
				error = edge.error
			if not shifts.has(edge.room):
				shifts[edge.room] = next
				queue.append(edge.room)
			elif next.distance_to(shifts[edge.room])>EPSILON and error=="":
				error = "房间连接冲突，未贴合"
	return {"shifts":shifts,"error":error}

static func stationary_room(rooms: Dictionary, shifts: Dictionary) -> String:
	var groups := {}
	for shift in shifts.values():
		groups[shift] = groups.get(shift,0)+1
	var best := ""
	for id in rooms:
		if not shifts.has(id): continue
		if best=="" or groups[shifts[id]]>groups[shifts[best]]:
			best = id
	return best

static func has_overlap(rooms: Dictionary, shifts: Dictionary) -> bool:
	var polygons := {}
	for id in rooms:
		var shift: Vector2 = shifts.get(id,Vector2.ZERO)
		var poly := PackedVector2Array(rooms[id].polygon_cm.map(func(p):
			return Geo.xy(p if shift==Vector2.ZERO else shift_point(p,shift))))
		for other in polygons:
			if shift.is_equal_approx(shifts.get(other,Vector2.ZERO)): continue
			for overlap in Geometry2D.intersect_polygons(poly,polygons[other]):
				var area := 0.0
				for i in overlap.size():
					area += (overlap[i-1]-overlap[0]).cross(overlap[i]-overlap[0])
				if absf(area)>EPSILON: return true
		polygons[id] = poly
	return false

static func translate(kind: String, item: Dictionary, shift: Vector2) -> Dictionary:
	var moved := item.duplicate(true)
	match kind:
		"room":
			moved.polygon_cm = item.polygon_cm.map(func(p): return shift_point(p,shift))
			for scan in moved.get("unmatched_scan_furniture",[]):
				scan.center_cm = shift_point(scan.center_cm,shift)
		"wall":
			moved.start_cm = shift_point(item.start_cm,shift)
			moved.end_cm = shift_point(item.end_cm,shift)
		_:
			if item.has("position_cm"): moved.position_cm = shift_point(item.position_cm,shift)
			if item.has("origin_cm"): moved.origin_cm = shift_point(item.origin_cm,shift)
			if item.has("scan_measurement"):
				moved.scan_measurement.center_cm = shift_point(item.scan_measurement.center_cm,shift)
	return moved

static func shift_point(point: Array, shift: Vector2) -> Array:
	var x: float = point[0]+shift.x
	var y: float = point[1]+shift.y
	return [int(x) if x==floorf(x) else x,int(y) if y==floorf(y) else y]
