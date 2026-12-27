extends RefCounted

const SNAP_CM := 15.0
const PAIR_CM := 30.0
const BACK_CM := 120.0
const BACK_NEIGHBOR_CM := 60.0
const LOW_CM := 24.0
const EDGE_CM := 8.0
const THICKNESS_CM := 10.0

static func xy(point: Array) -> Vector2:
	return Vector2(point[0],point[1])

static func cm(point: Vector2) -> Array:
	return [roundi(point.x),roundi(point.y)]

static func position(item: Dictionary) -> Vector2:
	var point = item.get("position_cm",item.get("origin_cm",[0,0]))
	return Vector2(point.x,point.y) if point is Dictionary else xy(point)

static func is_door(opening: Dictionary) -> bool:
	return opening.get("kind",opening.get("type",""))=="door"

static func polygon_edges(poly: Array, room_id: String) -> Array:
	var points := PackedVector2Array(poly.map(xy))
	var sign := -1.0 if Geometry2D.is_polygon_clockwise(points) else 1.0
	var walls := []
	for i in points.size():
		var a := points[i-1]
		var b := points[i]
		if a==b: continue
		var axis := (b-a).normalized()
		walls.append({"a":a,"b":b,"axis":axis,"out":Vector2(axis.y,-axis.x)*sign,"room_id":room_id})
	return walls

static func walls_for(floor_plan: Dictionary) -> Array:
	var walls := []
	for room in floor_plan.rooms:
		walls.append_array(polygon_edges(room.polygon_cm,room.room_id))
	for wall in floor_plan.get("walls",[]):
		if wall.get("role")!="interior" or not wall.has("room_id"): continue
		var a := xy(wall.start_cm)
		var b := xy(wall.end_cm)
		if a==b: continue
		var axis := (b-a).normalized()
		walls.append({"a":a,"b":b,"axis":axis,"out":Vector2(axis.y,-axis.x),
			"room_id":wall.room_id,"interior":true,"wall_id":wall.wall_id})
	return walls

static func nearest(walls: Array, point: Vector2, room_id := "", limit := SNAP_CM) -> Dictionary:
	var best := {}
	var distance := limit
	for wall in walls:
		if room_id!="" and wall.room_id!=room_id: continue
		var hit := Geometry2D.get_closest_point_to_segment(point,wall.a,wall.b)
		var gap := point.distance_to(hit)
		if gap>distance or (gap==distance and not best.is_empty()): continue
		distance = gap
		best = {"wall":wall,"point":hit}
	return best

static func fit_center(hit: Dictionary, width: float) -> Vector2:
	var wall: Dictionary = hit.wall
	var length: float = wall.a.distance_to(wall.b)
	var half := minf(width*0.5,length*0.5)
	return wall.a+wall.axis*clampf(wall.a.distance_to(hit.point),half,length-half)

static func opposite_wall(wall: Dictionary, other: Dictionary, limit: float) -> bool:
	return (not wall.get("interior",false) and not other.get("interior",false)
		and wall.out.dot(other.out)<=-0.98 and absf((wall.a-other.a).dot(other.out))<=limit+0.001)

# The closest reciprocal candidates take precedence. Index order breaks exact ties.
static func door_pairs(openings: Array, walls := []) -> Dictionary:
	var candidates := []
	var anchors := {}
	for opening in openings:
		if is_door(opening) and opening.get("target_room_id","")!="":
			anchors[opening.opening_id] = nearest(walls,position(opening),opening.room_id)
	for i in openings.size():
		var a: Dictionary = openings[i]
		if not is_door(a) or a.get("target_room_id","")=="" or a.target_room_id==a.room_id: continue
		for j in range(i+1,openings.size()):
			var b: Dictionary = openings[j]
			if not is_door(b) or a.target_room_id!=b.room_id or b.get("target_room_id")!=a.room_id: continue
			var distance := position(a).distance_to(position(b))
			var first: Dictionary = anchors[a.opening_id]
			var second: Dictionary = anchors[b.opening_id]
			if not first.is_empty() and not second.is_empty() and opposite_wall(first.wall,second.wall,INF):
				# A small offset along the wall must not reduce the allowed gap between walls.
				var delta: Vector2 = first.point-second.point
				if absf(delta.dot(first.wall.axis))>PAIR_CM or absf(delta.dot(second.wall.axis))>PAIR_CM: continue
				if absf(delta.dot(first.wall.out))>PAIR_CM or absf(delta.dot(second.wall.out))>PAIR_CM: continue
			elif distance>PAIR_CM:
				continue
			candidates.append([distance,i,j])
	candidates.sort()
	var pairs := {}
	for row in candidates:
		var a: Dictionary = openings[row[1]]
		var b: Dictionary = openings[row[2]]
		if pairs.has(a.opening_id) or pairs.has(b.opening_id): continue
		pairs[a.opening_id] = b
		pairs[b.opening_id] = a
	return pairs

static func visible_openings(openings: Array, rooms: Array, selected := "", walls := []) -> Array:
	var pairs := door_pairs(openings,walls)
	var names := {}
	for room in rooms: names[room.room_id] = room.name
	var visible := []
	var seen := {}
	for opening in openings:
		var id: String = opening.opening_id
		if seen.has(id): continue
		var mate: Dictionary = pairs.get(id,{})
		if mate.is_empty():
			visible.append(opening)
			continue
		seen[mate.opening_id] = true
		var shown: Dictionary = opening.duplicate()
		if mate.opening_id==selected:
			shown.opening_id = selected
			shown.rotation_deg = mate.get("rotation_deg",0)
		shown.name = names.get(opening.room_id,"房间")+" ↔ "+names.get(mate.room_id,"房间")
		visible.append(shown)
	return visible

static func wall_height(wall: Dictionary, rooms: Array) -> float:
	var neighbors := []
	for room in rooms:
		if room.room_id==wall.room_id or room.get("placeholder",false): continue
		neighbors.append_array(polygon_edges(room.polygon_cm,room.room_id))
	var middle: float = wall.a.distance_to(wall.b)*0.5
	for section in wall_sections(wall,neighbors):
		if middle<=section.span.y: return section.height
	return exterior_height(wall)

static func exterior_height(wall: Dictionary) -> float:
	return BACK_CM if wall.out.x+wall.out.y<0 else EDGE_CM

static func shared_wall_span(wall: Dictionary, other: Dictionary, reach := THICKNESS_CM) -> Vector2:
	if wall.room_id==other.room_id or not opposite_wall(wall,other,reach): return Vector2.ZERO
	for endpoint in [other.a,other.b]:
		var gap: float = (endpoint-wall.a).dot(wall.out)
		if gap>reach+0.001 or gap< -THICKNESS_CM-0.001: return Vector2.ZERO
	var length: float = wall.a.distance_to(wall.b)
	var a: float = (other.a-wall.a).dot(wall.axis)
	var b: float = (other.b-wall.a).dot(wall.axis)
	return Vector2(clampf(minf(a,b),0,length),clampf(maxf(a,b),0,length))

static func wall_sections(wall: Dictionary, neighbors: Array) -> Array:
	var length: float = wall.a.distance_to(wall.b)
	if wall.get("interior",false): return [{"span":Vector2(0,length),"height":LOW_CM}]
	var exterior := exterior_height(wall)
	var reach := BACK_NEIGHBOR_CM if exterior==BACK_CM else THICKNESS_CM
	var shared := []
	for other in neighbors:
		var span := shared_wall_span(wall,other,reach)
		if span.y-span.x<=0.001: continue
		if span.x<=THICKNESS_CM+0.001: span.x = 0
		if length-span.y<=THICKNESS_CM+0.001: span.y = length
		shared.append(span)
	shared.sort_custom(func(a,b): return a.x<b.x)
	var sections := []
	var cursor := 0.0
	for span in shared:
		if not sections.is_empty() and span.x<=cursor+THICKNESS_CM+0.001:
			sections.back().span.y = maxf(cursor,span.y)
		else:
			if span.x>cursor+0.001:
				sections.append({"span":Vector2(cursor,span.x),"height":exterior})
			sections.append({"span":span,"height":LOW_CM})
		cursor = maxf(cursor,span.y)
	if cursor<length-0.001: sections.append({"span":Vector2(cursor,length),"height":exterior})
	return sections


static func clip_segment(a: Vector2, b: Vector2, polygon: Array) -> Array:
	var outline := PackedVector2Array(polygon.map(xy))
	var axis := (b-a).normalized()
	var length := a.distance_to(b)
	var cuts := [0.0,length]
	for i in outline.size():
		var hit = Geometry2D.segment_intersects_segment(a,b,outline[i-1],outline[i])
		if hit!=null: cuts.append((hit-a).dot(axis))
	cuts.sort()
	var spans := []
	for i in range(1,cuts.size()):
		var start: float = cuts[i-1]
		var end: float = cuts[i]
		if is_equal_approx(start,end): continue
		if not Geometry2D.is_point_in_polygon(a+axis*((start+end)*0.5),outline): continue
		if not spans.is_empty() and spans.back()[1].is_equal_approx(a+axis*start):
			spans.back()[1] = a+axis*end
		else:
			spans.append([a+axis*start,a+axis*end])
	return spans
