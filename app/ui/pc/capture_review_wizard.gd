extends RefCounted

var ws
var queue = []
var counted = false
var confirmed = {}
var targets = {}
var anchors = {}
var offset = Vector2i.ZERO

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
	var preview = CapturePackageSchema.preview({"room.json":bytes})
	if not preview: return {}
	var raw = JSON.parse_string(bytes.get_string_from_utf8())
	var walls = preview.walls
	var unclosed = {"rooms":[{"room_id":preview.room_id,"name":raw.get("name","采集房间"),"unclosed":true}]}
	if walls.size()<3 or walls.size()>512: return unclosed
	var first = walls.pop_front()
	var points = [[first[0],first[1]]]
	var cursor = [first[2],first[3]]
	while walls:
		if cursor in points: return unclosed
		var best = 15.0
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
		if index<0: return unclosed
		points.append(cursor)
		cursor = next
		walls.remove_at(index)
	if Vector2(cursor[0],cursor[1]).distance_to(Vector2(first[0],first[1]))>15: return unclosed
	if not raw.get("doors",[]) is Array: return {}
	var doors = []
	for door in raw.get("doors",[]):
		if not door is Dictionary or not valid_point(door.get("a")) or not valid_point(door.get("b")): return {}
		doors.append({"position_cm":[roundi((door.a[0]+door.b[0])/2.0),roundi((door.a[1]+door.b[1])/2.0)]})
	return {"fallback":true,"rooms":[{"room_id":preview.room_id,"name":raw.get("name","采集房间"),
		"polygon_cm":points,"doors":doors,"video":folder.path_join("room.mp4")}]}

func scan():
	queue.clear()
	var root = ws.directory.path_join("captures")
	if not DirAccess.dir_exists_absolute(root): return
	for id in DirAccess.get_directories_at(root):
		if not LanSyncServer._safe_component(id): continue
		var path = root.path_join(id).path_join("capture.json")
		var pack = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else convert_m5(root.path_join(id))
		if not pack is Dictionary or not pack.get("rooms") is Array: continue
		for room in pack.rooms:
			if not valid_room(room) and not (not FileAccess.file_exists(path) and room.get("unclosed",false)): continue
			var existing = ws.find("room",room.room_id)
			if existing and not existing.get("placeholder",false): continue
			if existing: room.name = existing.name
			room.fallback = pack.get("fallback",false)
			room.capture = id
			queue.append(room)

func confirm(index,pos):
	confirmed[index] = pos

func connect_door(index,id,anchor):
	if ws.find("room",id).is_empty(): return
	targets[index] = id
	anchors[index] = anchor
	if queue[0].fallback:
		var p = queue[0].doors[index].position_cm
		offset = Vector2i(snappedi(anchor[0]-p[0],5),snappedi(anchor[1]-p[1],5))

func nudge(x,y):
	offset += Vector2i(snappedi(x,5),snappedi(y,5))

func shifted(p):
	return [int(p[0])+offset.x,int(p[1])+offset.y]

func accept():
	if queue.is_empty() or queue[0].get("unclosed",false) or not counted or ws.blocked(): return false
	var raw = queue[0]
	var patches = []
	var furniture = raw.get("furniture",[])
	var doors = raw.get("doors",[])
	for i in furniture.size():
		var f = furniture[i]
		if f.get("uncertain",false) and not confirmed.has(i): return false
		var obj = ws.create("furniture",raw.room_id,f.get("name","家具"),shifted(confirmed.get(i,f.position_cm)))
		patches.append(ws.patch("furniture",obj.furn_id,obj))
	for i in doors.size():
		if not targets.has(i): return false
		var obj = ws.create("opening",raw.room_id,"门",shifted(doors[i].position_cm))
		obj.target_room_id = targets[i]
		obj.connects_room_ids = [raw.room_id,targets[i]]
		patches.append(ws.patch("opening",obj.opening_id,obj))
	var mask = 1
	var used = ws.rooms().map(func(r): return int(r.room_mask_id))
	while mask in used: mask+=1
	var prior = ws.find("room",raw.room_id)
	if prior: mask = prior.room_mask_id
	if mask>255: return false
	var room = {"room_id":raw.room_id,"name":raw.get("name","新房间"),"room_mask_id":mask,
		"polygon_cm":raw.polygon_cm.map(shifted)}
	patches.append(ws.patch("room",room.room_id,room))
	if not ws.commit(patches): return false
	ws.busy = true
	var ok = await ws.bake([room.room_id])
	ws.busy = false
	reset()
	scan()
	return ok

func reset():
	counted = false
	confirmed.clear()
	targets.clear()
	anchors.clear()
	offset = Vector2i.ZERO
