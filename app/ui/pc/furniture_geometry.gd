extends RefCounted

const Geo = preload("map_geometry.gd")
const TYPES := {
	"bed":["床",180,200,45], "wardrobe":["衣柜",160,60,220], "sofa":["沙发",210,90,80],
	"table":["桌子",140,80,75], "chair":["椅子",45,45,85], "cabinet":["矮柜",120,40,80],
	"fridge":["冰箱",70,70,180], "washer":["洗衣机",60,60,85], "other":["其他",80,60,75]
}
const MIN_CM := 20
const MAX_CM := 400
const STEP_CM := 5

static func typed(item: Dictionary, type := "") -> Dictionary:
	if item.has("size_cm") and TYPES.has(item.get("type")): return item
	if not TYPES.has(type):
		var name: String = item.get("name","")
		type = "other"
		for pair in [["洗衣","washer"],["冰箱","fridge"],["衣柜","wardrobe"],["沙发","sofa"],
				["床","bed"],["椅","chair"],["桌","table"],["柜","cabinet"]]:
			if name.contains(pair[0]):
				type = pair[1]
				break
	var row: Array = TYPES[type]
	var size: Dictionary = item.get("size_cm",{"w":row[1],"d":row[2],"h":row[3]}).duplicate()
	size.h = row[3]
	return item.merged({"type":type,"size_cm":size},true)

static func size_axis(value: float) -> int:
	return snappedi(roundi(clampf(value,MIN_CM,MAX_CM)),STEP_CM)

static func dimensions(item: Dictionary) -> Vector2:
	var spec := typed(item)
	return Vector2(spec.size_cm.w,spec.size_cm.d)

static func footprint(item: Dictionary) -> Rect2:
	var size := dimensions(item)
	if posmod(roundi(item.get("rotation_deg",0)/90.0),2): size = Vector2(size.y,size.x)
	return Rect2(Geo.position(item)-(size*0.5).floor(),size)

static func corners(box: Rect2) -> PackedVector2Array:
	return PackedVector2Array([box.position,Vector2(box.end.x,box.position.y),
		box.end,Vector2(box.position.x,box.end.y)])

static func fits(center: Vector2, size: Vector2, polygon: PackedVector2Array) -> bool:
	# A tiny inset tolerates polygon clipping's quantization at coincident edges.
	var box := Rect2(center-size*0.5,size).grow(-0.001)
	return Geometry2D.clip_polygons(corners(box),polygon).is_empty()

static func contact_surfaces(size: Vector2, room_id: String, walls: Array) -> Array:
	var faces := []
	for wall in walls:
		if wall.room_id!=room_id: continue
		var interior: bool = wall.get("interior",false)
		var support: float = wall.out.abs().dot(size*0.5)
		if interior: support += Geo.THICKNESS_CM*0.5
		for sign in [-1,1] if interior else [-1]:
			var normal: Vector2 = wall.out*sign
			var offset := normal*support
			faces.append({"a":wall.a+offset,"b":wall.b+offset,"normal":normal,
				"axis":wall.axis,"wall":wall,"interior":interior})
	return faces

static func overlaps_wall(center: Vector2, size: Vector2, face: Dictionary) -> bool:
	var along: float = (center-face.a).dot(face.axis)
	var reach: float = face.axis.abs().dot(size*0.5)
	return along>=-reach and along<=face.a.distance_to(face.b)+reach

static func snap_center(requested: Vector2, grid: Vector2, size: Vector2,
		polygon: PackedVector2Array, faces: Array) -> Vector2:
	var horizontal := []
	var vertical := []
	var single := {"center":Vector2.INF,"gap":INF}
	var bias := size*0.5-(size*0.5).floor()
	for face in faces:
		var shift: float = (requested-face.a).dot(face.normal)
		var gap := absf(shift)
		if gap>Geo.SNAP_CM: continue
		if face.interior and (requested-face.wall.a).dot(face.normal)<0: continue
		var projected: Vector2 = requested-face.normal*shift
		var one := projected
		if is_zero_approx(face.normal.y):
			horizontal.append({"value":projected.x,"gap":gap,"face":face})
			one.y = grid.y
		elif is_zero_approx(face.normal.x):
			vertical.append({"value":projected.y,"gap":gap,"face":face})
			one.x = grid.x
		one = (one-bias).round()+bias
		if gap<single.gap and overlaps_wall(one,size,face) and fits(one,size,polygon):
			single = {"center":one,"gap":gap}
	var corner := Vector2.INF
	var nearest := INF
	for x in horizontal:
		for y in vertical:
			var gap: float = x.gap+y.gap
			if gap>=nearest: continue
			var center := (Vector2(x.value,y.value)-bias).round()+bias
			if not overlaps_wall(center,size,x.face) or not overlaps_wall(center,size,y.face): continue
			if not fits(center,size,polygon): continue
			corner = center
			nearest = gap
	return corner if corner.is_finite() else single.center

static func resize_on_walls(before: Dictionary, after: Dictionary, room: Dictionary, walls: Array) -> Dictionary:
	if room.is_empty(): return {}
	var box := footprint(before)
	var size := footprint(after).size
	var center := box.get_center()
	var anchored := [false,false]
	for face in contact_surfaces(box.size,room.room_id,walls):
		if absf((box.get_center()-face.a).dot(face.normal))>0.001: continue
		if not overlaps_wall(box.get_center(),box.size,face): continue
		if not (is_zero_approx(face.normal.x) or is_zero_approx(face.normal.y)): continue
		var axis := 0 if is_zero_approx(face.normal.y) else 1
		if not anchored[axis]:
			center += face.normal*face.normal.abs().dot((size-box.size)*0.5)
			anchored[axis] = true
	if not anchored.has(true): return place(after,Geo.position(before),room,walls,false)
	var bias := size*0.5-(size*0.5).floor()
	center = (center-bias).round()+bias
	var polygon := PackedVector2Array(room.polygon_cm.map(Geo.xy))
	if not fits(center,size,polygon):
		if anchored[0] and anchored[1]: return {}
		center = slide_along_wall(center,size,bias,polygon,0 if anchored[0] else 1)
		if not center.is_finite(): return {}
	return placed(after,center-bias,room.room_id)

static func slide_along_wall(center: Vector2, size: Vector2, bias: Vector2,
		polygon: PackedVector2Array, fixed_axis: int) -> Vector2:
	var free_axis := 1-fixed_axis
	var half := size*0.5
	var low := center[fixed_axis]-half[fixed_axis]
	var high := center[fixed_axis]+half[fixed_axis]
	var contacts: Array[float] = []
	# Inside the fixed-width strip, a room boundary can meet the footprint at
	# a polygon vertex or where it crosses either fixed edge of the strip.
	for i in polygon.size():
		var a := polygon[i-1]
		var b := polygon[i]
		if a[fixed_axis]>=low and a[fixed_axis]<=high:
			contacts.append(a[free_axis])
		for edge in [low,high]:
			if edge<=minf(a[fixed_axis],b[fixed_axis]) or edge>=maxf(a[fixed_axis],b[fixed_axis]):
				continue
			var t := inverse_lerp(a[fixed_axis],b[fixed_axis],edge)
			contacts.append(lerpf(a[free_axis],b[free_axis],t))
	var nearest := Vector2.INF
	var best := INF
	for contact in contacts:
		for edge in [contact-half[free_axis],contact+half[free_axis]]:
			var cm: float = edge-bias[free_axis]
			for along in [floorf(cm),ceilf(cm)]:
				var candidate := center
				candidate[free_axis] = along+bias[free_axis]
				var distance := absf(candidate[free_axis]-center[free_axis])
				if distance<best and fits(candidate,size,polygon):
					nearest = candidate
					best = distance
	return nearest

static func place(item: Dictionary, requested: Vector2, room: Dictionary, walls: Array,
		snap := true) -> Dictionary:
	if room.is_empty(): return {}
	var size := footprint(item).size
	var bias := size*0.5-(size*0.5).floor()
	var polygon := PackedVector2Array(room.polygon_cm.map(Geo.xy))
	var grid := (requested.snapped(Vector2.ONE*STEP_CM) if snap else requested.round())+bias
	var faces := contact_surfaces(size,room.room_id,walls)
	if snap:
		var contact := snap_center(requested+bias,grid,size,polygon,faces)
		if contact.is_finite(): return placed(item,contact-bias,room.room_id)
	if fits(grid,size,polygon): return placed(item,grid-bias,room.room_id)
	var surfaces := faces.map(func(face): return [face.a,face.b])
	# A valid center can touch either a room edge or a concave corner.
	var boundary := Geo.polygon_edges(room.polygon_cm,room.room_id)
	for wall in boundary:
		for offset in corners(Rect2(-size*0.5,size)):
			surfaces.append([wall.a+offset,wall.b+offset])
	var candidates := []
	for i in surfaces.size():
		var line: Array = surfaces[i]
		candidates.append(Geometry2D.get_closest_point_to_segment(grid,line[0],line[1]))
		candidates.append_array(line)
		for j in i:
			var other: Array = surfaces[j]
			var cross_point = Geometry2D.segment_intersects_segment(line[0],line[1],other[0],other[1])
			if cross_point != null: candidates.append(cross_point)
	var best := INF
	var result := {}
	for candidate in candidates:
		if grid.distance_to(candidate)>best+2: continue
		for dy in [floorf(candidate.y-bias.y),ceilf(candidate.y-bias.y)]:
			for dx in [floorf(candidate.x-bias.x),ceilf(candidate.x-bias.x)]:
				var point := Vector2(dx,dy)+bias
				var distance := grid.distance_to(point)
				if distance>=best or not fits(point,size,polygon): continue
				best = distance
				result = placed(item,point-bias,room.room_id)
	return result

static func placed(item: Dictionary, point: Vector2, room_id: String) -> Dictionary:
	return item.merged({"position_cm":Geo.cm(point),"room_id":room_id},true)
