extends RefCounted

var ws
var queue = []
var counted = false
var confirmed = {}
var targets = {}
var anchors = {}
var exits = {}
var snap_index = -1
var problem = ""
var offset = Vector2i.ZERO
var unsnapped_offset = Vector2i.ZERO
var moved = 0
var loose = {}
var packs = {}
var videos = {}
var accepted_scans := {}
const Geo = preload("map_geometry.gd")
const Furniture = preload("furniture_geometry.gd")
const ScanWindows = preload("scan_windows.gd")
const ScanFurniture = preload("scan_furniture.gd")
const WINDOWS_CHECKED := "legacy_windows_checked"

const JOIN_CM = 15.0
const MIN_SIDE_CM = 60
const DOOR_CM = 90.0
const SHAPE = ["polygon_cm","walls","doors","windows","furniture"]

func _init(workspace):
	ws = workspace

func valid_point(p):
	return p is Array and p.size()==2 and p.all(func(v): return (v is int or v is float) and absf(v)<100000)

func valid_room(room):
	if not room is Dictionary or not room.get("room_id") is String or not LanSyncServer._safe_component(room.room_id): return false
	if not room.get("name") is String or not room.get("polygon_cm") is Array: return false
	var poly = room.polygon_cm
	if poly.size()<3 or poly.size()>512 or not poly.all(valid_point): return false
	if Geometry2D.triangulate_polygon(CoordTransform.polygon_cm_to_world(poly)).is_empty(): return false
	for field in ["furniture","doors"]:
		if not room.get(field,[]) is Array: return false
		for item in room.get(field,[]):
			if not item is Dictionary or not valid_point(item.get("position_cm")): return false
			if field=="furniture" and not item.get("name") is String: return false
	return true

func convert_m5(folder):
	# The upload path already verified the manifest. Poll only the MP4 header here.
	var path = folder.path_join(CapturePackageSchema.ROOM_JSON)
	if not FileAccess.file_exists(path): return {}
	var video = FileAccess.open(folder.path_join(CapturePackageSchema.ROOM_VIDEO),FileAccess.READ)
	if not video or video.get_length()<12: return {}
	video.seek(4)
	if video.get_buffer(4).get_string_from_ascii()!="ftyp": return {}
	var bytes = FileAccess.get_file_as_bytes(path)
	var raw = JSON.parse_string(bytes.get_string_from_utf8())
	if not raw is Dictionary or not raw.get("room_id") is String or not LanSyncServer._safe_component(raw.room_id): return {}
	var title = raw.get("name","采集房间")
	if not title is String: title = "采集房间"
	var room = {"room_id":raw.room_id,"name":title,"unclosed":true}
	var pack = {"fallback":true,"rooms":[room]}
	var preview = CapturePackageSchema.preview({"room.json":bytes})
	if not preview: return pack
	if not raw.get("doors",[]) is Array or not raw.get("openings",[]) is Array: return {}
	var doors := []
	var widths := []
	for door in raw.get("doors",[])+raw.get("openings",[]):
		if not door is Dictionary or not valid_point(door.get("a")) or not valid_point(door.get("b")): return {}
		doors.append([(door.a[0]+door.b[0])/2.0,(door.a[1]+door.b[1])/2.0])
		widths.append(maxi(1,roundi(gap(door.a,door.b))))
	var windows := []
	var floor_y = ScanWindows.floor_level(raw.walls)
	var detected = raw.get("windows",[])
	if detected is Array:
		for window in detected:
			if not window is Dictionary or not valid_point(window.get("a")) or not valid_point(window.get("b")): continue
			var width := roundi(gap(window.a,window.b))
			if width<=0: continue
			windows.append(ScanWindows.measurements(window,floor_y).merged(
				{"a":window.a,"b":window.b,"width_cm":width}))
	var shape = {"polygon_cm":closed_outline(preview.walls.duplicate()),"doors":doors}
	if shape.polygon_cm.is_empty() or Geometry2D.triangulate_polygon(CoordTransform.polygon_cm_to_world(shape.polygon_cm)).is_empty():
		shape = complete_outline(preview.walls,doors,windows)
		if not shape: return pack
	else:
		shape.scanned = shape.polygon_cm.duplicate(true)
		shape.walls = preview.walls
	var done = room.merged(shape,true)
	done.erase("unclosed")
	# Doors come first, then openings. The outline keeps this order, so the index still tells them apart.
	done.doors = range(doors.size()).map(func(i):
		return {"position_cm":[roundi(shape.doors[i][0]),roundi(shape.doors[i][1])],
			"width_cm":widths[i],"passage":i>=raw.get("doors",[]).size()})
	done.video = folder.path_join("room.mp4")
	done.windows = windows
	done.furniture = scan_objects(raw.get("furniture",[]))
	if done.get("autoclosed",false):
		turn_objects(done.furniture,shape.angle)
		done.erase("angle")
	if done.has("scanned"): straighten(done,-heading(edges(done.polygon_cm)))
	if valid_room(done): pack.rooms = [done]
	return pack

func scan_objects(objects) -> Array:
	var rows := []
	if not objects is Array: return rows
	for item in objects:
		if not item is Dictionary or not valid_point(item.get("position_cm")): continue
		if not ScanFurniture.measured(item): continue
		var scan: Dictionary = item.duplicate(true)
		if not ScanFurniture.number(scan.get("rotation_deg")): scan.rotation_deg = 0
		if scan.get("confidence") not in ["low","medium","high"]: scan.confidence = "unknown"
		if not ScanFurniture.number(scan.get("center_height_cm")): scan.erase("center_height_cm")
		scan.uncertain = scan.get("uncertain",false)==true or scan.confidence in ["low","unknown"]
		rows.append(ScanFurniture.mapped(scan))
	return rows

func closed_outline(walls):
	if walls.size()<3 or walls.size()>512: return []
	var first = walls.pop_front()
	var points = [[first[0],first[1]]]
	var cursor = [first[2],first[3]]
	while walls:
		if cursor in points: return []
		var best = JOIN_CM
		var index = -1
		var next = []
		for i in walls.size():
			var line = walls[i]
			for start in [0,2]:
				var distance = Vector2(cursor[0],cursor[1]).distance_to(Vector2(line[start],line[start+1]))
				if distance>best: continue
				best = distance
				index = i
				next = [line[2-start],line[3-start]]
		if index<0: return []
		points.append(cursor)
		cursor = next
		walls.remove_at(index)
	return points if Vector2(cursor[0],cursor[1]).distance_to(Vector2(first[0],first[1]))<=JOIN_CM else []

func edges(poly):
	return range(poly.size()).map(func(i): return [Vector2(poly[i-1][0],poly[i-1][1]),Vector2(poly[i][0],poly[i][1])])

# Tilt of the longest wall against the nearest axis, between -45 and 45 degrees.
func heading(lines):
	var longest = lines[0]
	for w in lines:
		if w[0].distance_to(w[1])>longest[0].distance_to(longest[1]): longest = w
	return wrapf((longest[1]-longest[0]).angle(),-PI/4,PI/4)

# Turn everything the scan contains, so outline, walls, doors and furniture stay together.
func turn(raw,angle):
	var spin = func(x,y):
		var p = Vector2(x,y).rotated(angle).round()
		return [int(p.x),int(p.y)]
	raw.polygon_cm = raw.polygon_cm.map(func(p): return spin.call(p[0],p[1]))
	if raw.has("walls"): raw.walls = raw.walls.map(func(w): return spin.call(w[0],w[1])+spin.call(w[2],w[3]))
	for item in raw.get("doors",[]): item.position_cm = spin.call(item.position_cm[0],item.position_cm[1])
	turn_objects(raw.get("furniture",[]),angle)
	for window in raw.get("windows",[]):
		window.a = spin.call(window.a[0],window.a[1])
		window.b = spin.call(window.b[0],window.b[1])

func turn_objects(items: Array, angle: float) -> void:
	for item in items:
		item.position_cm = Geo.cm(Geo.xy(item.position_cm).rotated(angle).round())
		if item.has("raw_category") and ScanFurniture.number(item.get("rotation_deg")):
			item.rotation_deg = fposmod(item.rotation_deg+rad_to_deg(angle),360)

func straighten(raw,angle):
	if is_zero_approx(angle): return
	turn(raw,angle)
	# Whole centimetres leave the ends of a wall slightly apart. Drag handles need them equal.
	var lines = edges(raw.polygon_cm)
	for axis in 2: align_axis(lines,axis,3.0)
	raw.polygon_cm = lines.map(func(w): return [int(w[1].x),int(w[1].y)])

# Drag handles move axis-aligned edges, so completed outlines are straightened to the longest wall.
func complete_outline(raw_walls,doors,windows):
	var lines = raw_walls.map(func(w): return [Vector2(w[0],w[1]),Vector2(w[2],w[3])])
	lines = lines.filter(func(w): return w[0]!=w[1])
	if lines.is_empty(): return {}
	lines.sort_custom(func(a,b): return a[0].distance_to(a[1])>b[0].distance_to(b[1]))
	var angle = heading(lines)
	for w in lines:
		for i in 2: w[i] = w[i].rotated(-angle).round()
	for axis in 2: align_axis(lines,axis)
	lines = lines.filter(func(w): return w[0]!=w[1])
	if lines.is_empty(): return {}
	var box = Rect2(lines[0][0],Vector2.ZERO)
	for w in lines: box = box.expand(w[0]).expand(w[1])
	if box.size.x<MIN_SIDE_CM or box.size.y<MIN_SIDE_CM: return {}
	var outline = []
	if lines.size()>=4 and lines.size()<=64:
		var best = {"cost":INF,"points":[]}
		for start in 4:
			best.steps = 1500
			extend_loop([lines[start]],lines.slice(0,start)+lines.slice(start+1),0.0,lines,best)
		outline = best.points
	if outline.is_empty(): outline = [box.position,Vector2(box.end.x,box.position.y),box.end,Vector2(box.position.x,box.end.y)]
	for window in windows:
		window.a = Geo.cm(Geo.xy(window.a).rotated(-angle))
		window.b = Geo.cm(Geo.xy(window.b).rotated(-angle))
	return {"autoclosed":true,"angle":-angle,"polygon_cm":outline.map(func(p): return [int(p.x),int(p.y)]),
		"walls":lines.map(func(w): return [w[0].x,w[0].y,w[1].x,w[1].y]),
		"doors":doors.map(func(p):
			var turned = Vector2(p[0],p[1]).rotated(-angle)
			return [turned.x,turned.y])}

# Coordinates closer than the joining tolerance belong to the same wall line.
func align_axis(lines,axis,tolerance=JOIN_CM):
	var values = []
	for w in lines: values += [w[0][axis],w[1][axis]]
	values.sort()
	var target = {}
	while values:
		var low = values[0]
		var group = values.filter(func(v): return v-low<=tolerance)
		for v in group: target[v] = group[group.size()/2]
		values = values.slice(group.size())
	for w in lines:
		for i in 2: w[i][axis] = target[w[i][axis]]

# Find the ordering with the least bridged length. Walls left out must lie inside the outline.
func extend_loop(chain,rest,cost,lines,best):
	best.steps -= 1
	if best.steps<0: return
	var cursor = chain.back()[1]
	if chain.size()>=3:
		var total = cost+cursor.distance_to(chain[0][0])
		var length = 0.0
		for w in chain: length += w[0].distance_to(w[1])
		if total<best.cost and total<=length:
			var points = trace_outline(chain)
			if points and lines.all(func(w): return near_polygon(points,w[0]) and near_polygon(points,w[1])):
				best.cost = total
				best.points = points
	var options = []
	for i in rest.size():
		for start in 2: options.append([cursor.distance_to(rest[i][start]),i,start])
	options.sort()
	for option in options:
		if cost+option[0]>=best.cost: break
		var w = rest[option[1]]
		extend_loop(chain+[[w[option[2]],w[1-option[2]]]],rest.slice(0,option[1])+rest.slice(option[1]+1),cost+option[0],lines,best)

func trace_outline(chain):
	var points = []
	for i in chain.size():
		var a = chain[i-1]
		var b = chain[i]
		var p = a[1]
		var q = b[0]
		var flat = [a[0].y==p.y,q.y==b[1].y]
		var upright = [a[0].x==p.x,q.x==b[1].x]
		if p==q: points.append(p)
		elif flat[0] and upright[1]: points.append(Vector2(q.x,p.y))
		elif upright[0] and flat[1]: points.append(Vector2(p.x,q.y))
		elif (flat[0] and flat[1]) or (upright[0] and upright[1]):
			var axis = 0 if flat[0] else 1
			var ahead = signf(p[axis]-a[0][axis])
			# Opposite walls: run the shorter one out to meet the longer one.
			var edge = p[axis]
			if ahead!=signf(b[1][axis]-q[axis]): edge = maxf(p[axis]*ahead,q[axis]*ahead)*ahead
			var turn = p
			var back = q
			turn[axis] = edge
			back[axis] = edge
			points += [p,turn,back,q]
		else: points += [p,q]
	var i = 0
	while i<points.size() and points.size()>2:
		if is_zero_approx((points[i]-points[i-1]).cross(points[(i+1)%points.size()]-points[i])):
			points.remove_at(i)
			i = maxi(i-2,0)
		else: i += 1
	if points.size()<3: return []
	for a in points.size():
		for b in range(a+2,points.size()):
			if a==0 and b==points.size()-1: continue
			if Geometry2D.segment_intersects_segment(points[a],points[a+1],points[b],points[(b+1)%points.size()])!=null: return []
	if Geometry2D.triangulate_polygon(PackedVector2Array(points)).is_empty(): return []
	# Keep the winding of hand-made rooms so the board draws the same back walls.
	if Geometry2D.is_polygon_clockwise(PackedVector2Array(points))!=Geometry2D.is_polygon_clockwise(PackedVector2Array([Vector2.ZERO,Vector2(1,0),Vector2.ONE,Vector2(0,1)])): points.reverse()
	return points

func nearest_edge(points,p):
	var best = points[0]
	for i in points.size():
		var hit = Geometry2D.get_closest_point_to_segment(p,points[i-1],points[i])
		if hit.distance_to(p)<best.distance_to(p): best = hit
	return best

func near_polygon(points,p):
	return Geometry2D.is_point_in_polygon(p,PackedVector2Array(points)) or nearest_edge(points,p).distance_to(p)<=JOIN_CM

# The phone reuses the room id as capture id, so only the content tells a new scan from an old one.
func fingerprint(folder):
	var video = folder.path_join(CapturePackageSchema.ROOM_VIDEO)
	var stamp = [FileAccess.get_modified_time(video),FileAccess.get_size(video)]
	var sum = videos[video][1] if videos.get(video,[null])[0]==stamp else FileAccess.get_sha256(video)
	# File times count whole seconds, so a video written just now may still be replaced unnoticed.
	if Time.get_unix_time_from_system()>stamp[0]+2: videos[video] = [stamp,sum]
	return (FileAccess.get_sha256(folder.path_join(CapturePackageSchema.ROOM_JSON))+sum).sha256_text()

func load_pack(folder):
	var path = folder.path_join("capture.json")
	if FileAccess.file_exists(path):
		var pack = JSON.parse_string(FileAccess.get_file_as_string(path))
		if pack is Dictionary and pack.get("rooms") is Array:
			for room in pack.rooms:
				if not room is Dictionary: continue
				for key in ["unclosed","autoclosed","walls","scanned"]: room.erase(key)
				room.digests = [JSON.stringify(room).sha256_text()]
				room.erase("windows")
		return pack
	if not FileAccess.file_exists(folder.path_join(CapturePackageSchema.ROOM_JSON)) or not FileAccess.file_exists(folder.path_join(CapturePackageSchema.ROOM_VIDEO)): return {}
	var digest = fingerprint(folder)
	if not packs.has(digest):
		packs[digest] = convert_m5(folder)
		for room in packs[digest].get("rooms",[]): room.digests = [digest]
	return packs[digest].duplicate(true)

func same_shape(a,b):
	if a.size()!=b.size(): return false
	for i in a.size():
		if a[i][0]-a[0][0]!=b[i][0]-b[0][0] or a[i][1]-a[0][1]!=b[i][1]-b[0][1]: return false
	return true

func reviewed(existing,room):
	if existing.has("captures"): return room.digests[0] in existing.captures
	if room.get("furniture",[]).any(ScanFurniture.measured): return false
	# Rooms accepted by older versions carry no digest. Their edit history still has the scanned outline.
	var shapes = [existing.polygon_cm]
	for step in ws.stack.past:
		for change in step.get("entity_patches",[]):
			if change.entity_type=="room" and change.entity_id==room.room_id and change.after: shapes.append(change.after.polygon_cm)
	return shapes.any(func(shape): return same_shape(shape,room.get("scanned",room.get("polygon_cm",[]))))

func scan():
	var front = queue[0] if queue else {}
	collect()
	# Keep the page as it was left, unless the scan or the room under it has changed.
	var index = queue.find_custom(func(r): return front and r.digests==front.digests and r.basis==front.basis)
	if index<0: reset()
	else:
		queue.remove_at(index)
		queue.push_front(front)
		# Undo may have taken away the room or the door a new door was connected to.
		var places = door_targets()
		for i in targets.keys():
			var anchor = anchors.get(i,[])
			if not places.any(func(row): return row.id==targets[i] and row.anchor==anchor):
				forget_target(i)
		recompute_snap()

func forget_target(i):
	targets.erase(i)
	anchors.erase(i)

func collect():
	queue.clear()
	accepted_scans.clear()
	var root = ws.directory.path_join("captures")
	if not DirAccess.dir_exists_absolute(root): return
	for id in DirAccess.get_directories_at(root):
		if not LanSyncServer._safe_component(id): continue
		var folder = root.path_join(id)
		var pack = load_pack(folder)
		if not pack is Dictionary or not pack.get("rooms") is Array: continue
		for room in pack.rooms:
			if not (room is Dictionary and room.get("unclosed",false)) and not valid_room(room): continue
			var existing = ws.find("room",room.room_id)
			room.replaces = not existing.is_empty() and not existing.get("placeholder",false)
			if room.replaces and reviewed(existing,room):
				if room.has("walls"):
					var taken := FileAccess.get_modified_time(folder.path_join(CapturePackageSchema.ROOM_JSON))
					var sources: Array = accepted_scans.get(room.room_id,[])
					sources.append({"taken":taken,"scan":room})
					accepted_scans[room.room_id] = sources
				continue
			if existing: room.name = existing.name
			room.basis = existing.duplicate(true)
			room.source = {}
			for key in SHAPE:
				if room.has(key): room.source[key] = room[key].duplicate(true)
			room.fallback = pack.get("fallback",false) or room.replaces
			room.capture = id
			var source = "capture.json" if FileAccess.file_exists(folder.path_join("capture.json")) else CapturePackageSchema.ROOM_JSON
			room.taken = FileAccess.get_modified_time(folder.path_join(source))
			var twin = queue.find_custom(func(other): return other.room_id==room.room_id)
			if twin<0: queue.append(room)
			else:
				# Only the latest scan of a room is offered. Accepting it settles the older ones too.
				var older = queue[twin]
				if room.taken>=older.taken: queue[twin] = room
				else: older = room
				queue[twin].digests += older.digests

func confirm(index,pos):
	confirmed[index] = pos

# Every place a new door can lead to. A room never leads to itself.
func door_targets():
	var rows = []
	for r in ws.rooms():
		if queue.is_empty() or r.room_id==queue[0].room_id: continue
		if r.get("placeholder",false):
			rows.append({"id":r.room_id,"anchor":[],"label":r.name})
			continue
		var doors = own_doors(r.room_id)
		if doors.is_empty(): rows.append({"id":r.room_id,"anchor":r.polygon_cm[1],"label":r.name})
		for i in doors.size():
			rows.append({"id":r.room_id,"anchor":doors[i].position_cm,"label":r.name+(" · 门 %d"%(i+1) if doors.size()>1 else "")})
	return rows

# 2: scanned room with a real door; 1: scanned room without doors; 0: placeholder or invalid.
func snap_priority(index):
	if not targets.has(index) or not anchors.has(index): return 0
	var room = ws.find("room",targets[index])
	if room.is_empty() or room.get("placeholder",false): return 0
	var anchor = anchors[index]
	if own_doors(targets[index]).any(func(d): return d.position_cm==anchor): return 2
	return 1

func best_snap_door():
	var best = -1
	var rank = 0
	for i in anchors.keys():
		var p = snap_priority(i)
		if p>rank:
			rank = p
			best = i
	if snap_index>=0 and snap_priority(snap_index)==rank and rank>0: return snap_index
	return best

func snap_offset(index):
	var p = queue[0].doors[index].position_cm
	var anchor = anchors[index]
	return Vector2i(snappedi(anchor[0]-p[0],5),snappedi(anchor[1]-p[1],5))

func recompute_snap(force=false):
	if queue.is_empty() or not queue[0].fallback or queue[0].replaces: return
	var best = best_snap_door()
	if best==snap_index and not force: return
	snap_index = best
	offset = unsnapped_offset if best<0 else snap_offset(best)

func connect_door(index,id,anchor):
	if queue.is_empty() or id==queue[0].room_id: return
	var room = ws.find("room",id)
	if room.is_empty(): return
	exits.erase(index)
	targets[index] = id
	if room.get("placeholder",false) or not valid_point(anchor): anchors.erase(index)
	else: anchors[index] = anchor
	recompute_snap(index==snap_index)

# Answers other than a room: "outside", "later", "ignore", "reuse" for the matching old door, or "" to ask again.
func leave_door(index,way):
	if way=="ignore" and not queue[0].doors[index].get("passage",false): return
	var held = kept_doors().values()
	forget_target(index)
	if way=="reuse" or (way=="" and door_targets()): exits.erase(index)
	else: exits[index] = way
	# An old door that is or was in use here has no valid keep or delete answer yet.
	for door in held+kept_doors().values(): loose.erase(door.opening_id)
	recompute_snap()

# With no other room in the home a door stays unconnected unless told otherwise.
func door_way(index):
	if targets.has(index): return "" if ws.find("room",targets[index]).is_empty() else "room"
	return exits.get(index,"later" if door_targets().is_empty() else "")

# What still needs an answer, in page order. The page and accept() share this list.
func missing():
	var gaps = []
	if queue.is_empty() or queue[0].get("unclosed",false): return gaps
	if not counted: gaps.append(["count",0])
	var furniture = queue[0].get("furniture",[])
	for i in furniture.size():
		if furniture[i].get("uncertain",false) and not confirmed.has(i): gaps.append(["furniture",i])
	var kept = kept_doors()
	for i in queue[0].get("doors",[]).size():
		if not kept.has(i) and door_way(i)=="": gaps.append(["door",i])
	for door in loose_doors():
		if not loose.has(door.opening_id): gaps.append(["loose",door.opening_id])
	return gaps

func nudge(x,y):
	offset += Vector2i(snappedi(x,5),snappedi(y,5))
	if snap_index<0: unsnapped_offset = offset

func shifted(p):
	return [int(p[0])+offset.x,int(p[1])+offset.y]

func own_doors(id):
	return ws.items("opening").filter(func(d): return d.room_id==id and d.get("kind","door")=="door")

func gap(p,q):
	return Vector2(p[0],p[1]).distance_to(Vector2(q[0],q[1]))

# Doors already in the room keep their identity and connection when a retake finds them again.
# Doors choose first, openings share what is left. Pass an ignored opening to see what it would get back.
func kept_doors(recalled=-1):
	var kept = {}
	if queue.is_empty() or not queue[0].replaces: return kept
	var old = own_doors(queue[0].room_id)
	var doors = queue[0].get("doors",[])
	var pairs = []
	for i in doors.size():
		if exits.get(i)=="ignore" and i!=recalled: continue
		for j in old.size():
			var distance = gap(shifted(doors[i].position_cm),old[j].position_cm)
			if distance<=DOOR_CM: pairs.append([int(doors[i].get("passage",false)),distance,i,j])
	pairs.sort()
	var taken = {}
	for pair in pairs:
		if kept.has(pair[2]) or taken.has(pair[3]): continue
		kept[pair[2]] = old[pair[3]]
		taken[pair[3]] = true
	return kept

func loose_doors():
	if queue.is_empty() or not queue[0].replaces: return []
	var kept = kept_doors().values().map(func(d): return d.opening_id)
	return own_doors(queue[0].room_id).filter(func(d): return not d.opening_id in kept)

# Things the new outline leaves outside, with the wall position they move to.
func strays():
	var rows = []
	if queue.is_empty() or not queue[0].replaces: return rows
	var raw = queue[0]
	var points = raw.polygon_cm.map(func(p): return Vector2(shifted(p)[0],shifted(p)[1]))
	var settled = kept_doors().values().map(func(d): return d.opening_id)+loose.keys().filter(func(id): return not loose[id])
	for kind in ["opening","fixture","device"]:
		for item in ws.items(kind):
			var p = Vector2(item.position_cm[0],item.position_cm[1])
			if item.room_id!=raw.room_id or item.get("pending",false) or item[ws.keys[kind]] in settled or near_polygon(points,p): continue
			var edge = nearest_edge(points,p)
			rows.append({"kind":kind,"item":item,"to":[snappedi(edge.x,5),snappedi(edge.y,5)]})
	return rows

# Older versions could connect a door to its own room. Leave such a door unconnected.
func open_loop(door):
	if door.get("target_room_id","")!=door.room_id: return door
	var copy = door.duplicate(true)
	copy.erase("target_room_id")
	copy.connects_room_ids = []
	return copy

func furniture_patches(raw: Dictionary, room: Dictionary, walls: Array) -> Array:
	var patches := []
	var existing: Array = ws.items("furniture").filter(func(item): return raw.replaces and item.room_id==raw.room_id)
	var names := existing.map(func(item): return item.name)
	var measured := []
	var unmatched: Array = room.get("unmatched_scan_furniture",[]).duplicate(true)
	var used := []
	for i in raw.get("furniture",[]).size():
		var source: Dictionary = raw.furniture[i]
		var center: Array = shifted(confirmed.get(i,source.position_cm))
		if ScanFurniture.measured(source):
			measured.append(source.merged({"center_cm":center}))
			continue
		# Older PC capture.json fixtures supplied a name and position only.
		if source.name in names:
			names.erase(source.name)
			continue
		if not raw.replaces:
			var item: Dictionary = ws.create("furniture",raw.room_id,source.name,center)
			var fitted := Furniture.place(Furniture.typed(item),Geo.position(item),room,walls,false)
			if not fitted.is_empty():
				patches.append(ws.patch("furniture",item.furn_id,fitted))
				continue
		var legacy := {"name":source.name,"center_cm":center,"uncertain":source.get("uncertain",false)}
		ScanFurniture.retain_unmatched(unmatched,legacy,"no_unique_match" if raw.replaces else "no_fit",used)
	var matches := {} if raw.get("unsure",false) else ScanFurniture.matches(measured,existing)
	for i in measured.size():
		var source: Dictionary = measured[i]
		var old: Dictionary = matches.get(i,{})
		var reason := "no_unique_match"
		if not raw.replaces or not old.is_empty():
			var item: Dictionary = old if not old.is_empty() else ws.create("furniture",raw.room_id,source.name,source.center_cm)
			if not old.is_empty() and not old.has("scan_measurement"):
				# An older/manual record owns all displayed fields on its first match.
				item = Furniture.typed(old).duplicate(true)
				item.scan_manual_fields = ScanFurniture.EDITABLE+["size_cm.w","size_cm.d","size_cm.h"]
			var fitted := ScanFurniture.applied(item,source,source.center_cm,room,walls)
			if not fitted.is_empty():
				if fitted!=old: patches.append(ws.patch("furniture",item.furn_id,fitted))
				continue
			reason = "no_fit"
		ScanFurniture.retain_unmatched(unmatched,ScanFurniture.observation(source,source.center_cm),reason,used)
	if not unmatched.is_empty(): room.unmatched_scan_furniture = unmatched
	return patches

func accept():
	if queue.is_empty() or queue[0].get("unclosed",false) or missing(): return false
	if ws.blocked():
		problem = "正在保存或更新地图，请稍等再点一次"
		return false
	var raw = queue[0]
	var patches = []
	var doors = raw.get("doors",[])
	var prior = ws.find("room",raw.room_id)
	var replaces = raw.replaces
	for wall in ws.items("wall"):
		if wall.get("room_id")==raw.room_id and wall.get("role")=="interior":
			patches.append(ws.patch("wall",wall.wall_id,null))
	var partitions := interior_walls(raw,offset)
	for wall in partitions:
		patches.append(ws.patch("wall",wall.wall_id,wall))
	var kept = kept_doors()
	for i in doors.size():
		if kept.has(i):
			var door = open_loop(kept[i]).duplicate(true)
			apply_door_measurement(door,doors[i])
			door.position_cm = shifted(doors[i].position_cm)
			patches.append(ws.patch("opening",door.opening_id,door))
			continue
		var way = door_way(i)
		if way=="ignore": continue
		# "later" keeps the record of a door added by hand: no target and no connections.
		var obj = ws.create("opening",raw.room_id,"门",shifted(doors[i].position_cm))
		apply_door_measurement(obj,doors[i])
		if way=="outside": obj.merge({"target_room_id":"","leads_outside":true})
		if way=="room":
			obj.target_room_id = targets[i]
			obj.connects_room_ids = [raw.room_id,targets[i]]
			# The door over there now meets this room, so it no longer leads outside.
			for other in own_doors(targets[i]):
				if not other.get("leads_outside",false) or other.position_cm!=anchors.get(i,[]): continue
				var inner = other.duplicate(true)
				inner.erase("leads_outside")
				patches.append(ws.patch("opening",inner.opening_id,inner))
		patches.append(ws.patch("opening",obj.opening_id,obj))
	var mask = 1
	var used = ws.rooms().map(func(r): return int(r.room_mask_id))
	while mask in used: mask+=1
	if prior: mask = prior.room_mask_id
	if mask>255:
		problem = "房间已达 255 个上限，无法再纳入"
		return false
	var room = prior.duplicate(true)
	room.erase("placeholder")
	if raw.has("walls"): room.interior_capture = raw.digests[0]
	room.merge({"room_id":raw.room_id,"name":raw.get("name","新房间"),"room_mask_id":mask,
		"polygon_cm":raw.polygon_cm.map(shifted),"captures":prior.get("captures",[])+raw.digests},true)
	for door in loose_doors():
		if not loose[door.opening_id]: patches.append(ws.patch("opening",door.opening_id,null))
	var outside = strays()
	var moving = outside.map(func(row): return row.item)
	for door in loose_doors():
		if loose[door.opening_id] and not door in moving and open_loop(door)!=door: patches.append(ws.patch("opening",door.opening_id,open_loop(door)))
	for row in outside:
		var copy = (open_loop(row.item) if row.kind=="opening" else row.item).duplicate(true)
		copy.position_cm = row.to
		patches.append(ws.patch(row.kind,copy[ws.keys[row.kind]],copy))
	var peers: Array = ws.rooms().filter(func(other): return other.room_id!=raw.room_id)
	peers.append(room)
	var walls := Geo.walls_for({"rooms":peers,"walls":partitions})
	patches.append_array(furniture_patches(raw,room,walls))
	patches.append_array(window_patches(raw,offset,walls,patches,replaces))
	patches.append(ws.patch("room",room.room_id,room))
	if not raw.get("windows",[]).is_empty():
		var checked: Dictionary = ws.home.undo_stack.get(WINDOWS_CHECKED,{}).duplicate()
		checked[room.room_id] = raw.digests[0]
		ws.home.undo_stack[WINDOWS_CHECKED] = checked
	if not ws.commit(patches):
		problem = "没有保存成功，请检查磁盘空间和写入权限，再点「完成编辑」重试"
		# The room may already be in the unsaved home. Offering it again would add its doors twice.
		scan()
		return false
	moved = outside.size()
	ws.busy = true
	var ok = await ws.bake([room.room_id])
	ws.busy = false
	collect()
	reset()
	if not ok: problem = "房间已纳入，但画面没有生成，点「完成编辑」会重试"
	return ok

func window_patches(scan: Dictionary, shift: Vector2, walls: Array, pending := [], retake := false) -> Array:
	var openings := {}
	for opening in ws.items("opening"): openings[opening.opening_id] = opening
	for change in pending:
		if change.entity_type!="opening": continue
		if change.after==null: openings.erase(change.entity_id)
		else: openings[change.entity_id] = change.after
	var changes := []
	var matched := {}
	for window in scan.get("windows",[]):
		var hit := ScanWindows.locate(window,walls,scan.room_id,shift)
		if hit.is_empty(): continue
		var existing := openings.values().filter(func(opening):
			return ScanWindows.overlaps(window,hit,opening,walls))
		var item: Dictionary
		if existing.is_empty():
			item = ws.create("opening",scan.room_id,"窗",Geo.cm(hit.point))
		elif retake and existing.size()==1 and existing[0].room_id==scan.room_id and existing[0].get("scan_window",false) and not matched.has(existing[0].opening_id):
			item = existing[0].duplicate(true)
		else:
			continue
		var center := Geo.cm(hit.point)
		item.merge({"position_cm":center,"origin_cm":center,"width_cm":window.width_cm,
			"height_cm":window.height_cm,"sill_height_cm":window.sill_height_cm,"scan_window":true},true)
		matched[item.opening_id] = true
		openings[item.opening_id] = item
		var patch: Dictionary = ws.patch("opening",item.opening_id,item)
		var index := pending.find_custom(func(change):
			return change.entity_type=="opening" and change.entity_id==item.opening_id)
		if index>=0: pending[index].after = item
		elif patch.before!=item: changes.append(patch)
	return changes

func apply_door_measurement(door: Dictionary, scan_door: Dictionary):
	if scan_door.has("width_cm"):
		door.width_cm = scan_door.width_cm
		door.passage = scan_door.passage

func interior_walls(raw: Dictionary, shift: Vector2i) -> Array:
	var outline := Geo.polygon_edges(raw.polygon_cm,raw.room_id)
	var walls := []
	for line in raw.get("walls",[]):
		var a := Vector2(line[0],line[1])
		var b := Vector2(line[2],line[3])
		if a==b or not Geo.nearest(outline,(a+b)*0.5).is_empty(): continue
		var id := Crypto.new().generate_random_bytes(8).hex_encode()
		var wall := SmartHomeEntities.wall(id,Geo.cm(a+Vector2(shift)),Geo.cm(b+Vector2(shift)),10)
		wall.room_id = raw.room_id
		wall.height_cm = 24
		walls.append(wall)
	return walls

# Acceptances preserve vertex order. If that order changed, require a unique exact match.
func exact_alignment(scan: Dictionary, polygon: Array) -> Dictionary:
	if scan.polygon_cm.size()!=polygon.size(): return {}
	var raw := scan.duplicate(true)
	var matches := []
	for direction in 4:
		for start in polygon.size():
			var shift := Vector2i(Geo.xy(polygon[start])-Geo.xy(raw.polygon_cm[0]))
			for step in [1,-1]:
				var exact := true
				for i in polygon.size():
					if Geo.xy(raw.polygon_cm[i])+Vector2(shift)!=Geo.xy(polygon[posmod(start+i*step,polygon.size())]):
						exact = false
						break
				if not exact: continue
				var fit := {"raw":raw.duplicate(true),"offset":shift}
				if start==0 and step==1: return fit
				matches.append(fit)
		turn(raw,PI/2)
	return matches[0] if matches.size()==1 else {}

func same_wall(a: Dictionary, b: Dictionary) -> bool:
	var a1 := Geo.xy(a.start_cm)
	var a2 := Geo.xy(a.end_cm)
	var b1 := Geo.xy(b.start_cm)
	var b2 := Geo.xy(b.end_cm)
	return (a1==b1 and a2==b2) or (a1==b2 and a2==b1)

func recover_interiors() -> Array:
	var retake := []
	var patches := []
	for id in accepted_scans:
		var room: Dictionary = ws.find("room",id)
		if room.has("interior_capture"): continue
		var sources: Array = accepted_scans[id]
		sources.sort_custom(func(a,b): return a.taken>b.taken)
		var candidate: Dictionary = sources[0].scan
		if interior_walls(candidate,Vector2i.ZERO).is_empty(): continue
		var fit := exact_alignment(candidate,room.polygon_cm)
		if fit.is_empty() or (sources.size()>1 and sources[0].taken==sources[1].taken):
			retake.append(room.name)
			continue
		var existing: Array = ws.items("wall").filter(func(w): return w.get("room_id")==id and w.get("role")=="interior")
		var walls := interior_walls(fit.raw,fit.offset)
		for wall in walls:
			if existing.any(func(w): return same_wall(w,wall)): continue
			existing.append(wall)
			patches.append(ws.patch("wall",wall.wall_id,wall))
		var geometry := Geo.walls_for({"rooms":[],"walls":existing})
		var outline := Geo.polygon_edges(room.polygon_cm,id)
		var doors: Array = own_doors(id)
		for door in fit.raw.doors:
			var center := Geo.xy(door.position_cm)+Vector2(fit.offset)
			var wall := Geo.nearest(geometry,center)
			if wall.is_empty() or not Geo.nearest(outline,center).is_empty(): continue
			if doors.any(func(d): return overlaps_recovered_door(d,door,wall,outline+geometry)): continue
			var obj: Dictionary = ws.create("opening",id,"门",Geo.cm(wall.point))
			apply_door_measurement(obj,door)
			doors.append(obj)
			patches.append(ws.patch("opening",obj.opening_id,obj))
		var updated := room.duplicate(true)
		updated.interior_capture = candidate.digests[0]
		patches.append(ws.patch("room",id,updated))
	if not patches.is_empty() and not ws.blocked() and not ws.failed: ws.commit(patches)
	return retake

func recover_windows() -> Array:
	var retake := []
	var patches := []
	var saved: Dictionary = ws.home.undo_stack.get(WINDOWS_CHECKED,{})
	var checked := saved.duplicate()
	var walls := Geo.walls_for(ws.home.floors[0])
	for id in accepted_scans:
		var sources: Array = accepted_scans[id]
		sources.sort_custom(func(a,b): return a.taken>b.taken)
		var candidate: Dictionary = sources[0].scan
		var digest: String = candidate.digests[0]
		if checked.get(id)==digest or candidate.get("windows",[]).is_empty(): continue
		var room: Dictionary = ws.find("room",id)
		var fit := exact_alignment(candidate,room.polygon_cm)
		if fit.is_empty() or (sources.size()>1 and sources[0].taken==sources[1].taken):
			retake.append(room.name)
			continue
		patches.append_array(window_patches(fit.raw,fit.offset,walls,patches))
		checked[id] = digest
	if checked==saved or ws.blocked() or ws.failed: return retake
	ws.home.undo_stack[WINDOWS_CHECKED] = checked
	var ok: bool = ws.save() if patches.is_empty() else ws.commit(patches)
	if ok: ws.before_edit.undo_stack[WINDOWS_CHECKED] = checked
	elif not ws.failed: ws.home.undo_stack[WINDOWS_CHECKED] = saved
	return retake

func overlaps_recovered_door(existing: Dictionary, scanned: Dictionary, hit: Dictionary, walls: Array) -> bool:
	var previous := Geo.nearest(walls,Geo.position(existing))
	if previous.is_empty() or previous.wall!=hit.wall: return false
	var existing_width: float = existing.get("width_cm",90)
	var scan_width: float = scanned.get("width_cm",90)
	var center_gap := Geo.fit_center(previous,existing_width).distance_to(Geo.fit_center(hit,scan_width))
	return center_gap<(existing_width+scan_width)*0.5

func area(poly):
	var sum = 0.0
	for i in poly.size(): sum += poly[i-1].cross(poly[i])
	return absf(sum)/2

# Lay the scan on the old room from each corner. Overlap and door distance count equally.
func best_fit():
	var raw = queue[0]
	var old = ws.find("room",raw.room_id).polygon_cm
	var target = PackedVector2Array(old.map(func(p): return Vector2(p[0],p[1])))
	var doors = ws.items("opening").filter(func(d): return d.get("kind","door")=="door" and (d.room_id==raw.room_id or raw.room_id in d.get("connects_room_ids",[])))
	# Openings are less certain than doors, so they only decide the direction when there is no door.
	var marks = raw.get("doors",[]).filter(func(d): return not d.get("passage",false))
	if marks.is_empty(): marks = range(raw.get("doors",[]).size()).filter(func(i): return exits.get(i)!="ignore").map(func(i): return raw.doors[i])
	var best = {"score":-1.0}
	for far in [Vector2i.ZERO,Vector2i(1,0),Vector2i(0,1),Vector2i.ONE]:
		var move = corner(old)-corner(raw.polygon_cm)+far*(span(old)-span(raw.polygon_cm))
		var poly = PackedVector2Array(raw.polygon_cm.map(func(p): return Vector2(p[0]+move.x,p[1]+move.y)))
		var common = 0.0
		for part in Geometry2D.intersect_polygons(poly,target): common += area(part)
		var score = common/maxf(area(poly)+area(target)-common,1)
		for d in marks:
			var near = DOOR_CM
			for o in doors: near = minf(near,gap([d.position_cm[0]+move.x,d.position_cm[1]+move.y],o.position_cm))
			score += (1-near/DOOR_CM)/marks.size()
		if score>best.score+0.001: best = {"score":score,"offset":move}
	return best

# Phones start every scan facing a different way. Try the four directions against the old room.
func orient():
	var raw = queue[0]
	var old = heading(edges(ws.find("room",raw.room_id).polygon_cm))
	var lean = wrapf(old-heading(edges(raw.polygon_cm)),-PI/4,PI/4)
	if absf(lean)>deg_to_rad(2):
		if absf(old)<=deg_to_rad(2): straighten(raw,lean-old)
		else: turn(raw,lean)
	var fits = []
	for i in 4:
		fits.append(best_fit())
		turn(raw,PI/2)
	var pick = 0
	for i in 4:
		if fits[i].score>fits[pick].score+0.001: pick = i
	for i in pick: turn(raw,PI/2)
	offset = fits[pick].offset
	raw.unsure = range(4).any(func(i): return i!=pick and fits[i].score>fits[pick].score-0.05)

func rotate():
	var raw = queue[0]
	var held = corner(raw.polygon_cm)+unsnapped_offset
	turn(raw,PI/2)
	for i in confirmed: confirmed[i] = [-confirmed[i][1],confirmed[i][0]]
	raw.unsure = false
	if raw.replaces:
		offset = best_fit().offset
	else:
		unsnapped_offset = held-corner(raw.polygon_cm)
		offset = unsnapped_offset
		recompute_snap(true)

func span(poly):
	return -corner(poly.map(func(p): return [-p[0],-p[1]]))-corner(poly)

func corner(poly):
	return Vector2i(poly.map(func(p): return int(p[0])).min(),poly.map(func(p): return int(p[1])).min())

func reset():
	counted = false
	confirmed.clear()
	targets.clear()
	anchors.clear()
	exits.clear()
	loose.clear()
	snap_index = -1
	unsnapped_offset = Vector2i.ZERO
	offset = unsnapped_offset
	if queue.is_empty() or not queue[0].has("polygon_cm"): return
	queue[0].merge(queue[0].source.duplicate(true),true)
	if queue[0].replaces: orient()
