extends RefCounted

class WindowsFiles:
	func atomic_replace_file(target, stage):
		return OS.execute("python",["-S",ProjectSettings.globalize_path("res://tools/atomic_win.py"),
			ProjectSettings.globalize_path(target),ProjectSettings.globalize_path(stage)]) == 0

const keys = {"room":"room_id","device":"device_key","opening":"opening_id","fixture":"fixture_id","furniture":"furn_id"}
var root: String
var directory: String
var home: Dictionary
var store: DualSlotStore
var stack := UndoStack.new()
var server := LanSyncServer.new()
var recovered := false
var recovery := {}
var failed := false
var busy := false
var baker := RoomBaseBaker.new()
var baked := {}
var before_edit := {}

func _init(path,id):
	root = path
	directory = path.path_join("published/homes").path_join(id)
	var adapter = ClassDB.instantiate("WinPlatform") if ClassDB.class_exists("WinPlatform") else WindowsFiles.new()
	store = DualSlotStore.new(path,adapter)
	var loaded = store.load_home(id)
	if loaded.ok:
		home = loaded.home
		convert_positions(home,false)
		recovered = loaded.crashed_last_time
		recovery = loaded.recovery
	else:
		home = MapPackageSchema.empty_home(id)
		home.floors = [{"floor_id":"f1","rooms":[{"room_id":"r1","name":"房间","room_mask_id":1,
			"polygon_cm":[[0,0],[500,0],[500,390],[0,390]]}],"openings":[],"walls":[]}]
	stack.from_dict(home.undo_stack)
	store.acquire_editor_lock(id)
	server.configure_home(id,int(home.map_version)-int(home.undo_stack.get("publishing",false)),directory)
	if home.undo_stack.get("publishing",false):
		complete_stage()
	before_edit = home.duplicate(true)

func rooms():
	return home.floors[0].rooms

func items(kind):
	match kind:
		"room": return rooms()
		"opening": return home.floors[0].openings
		"fixture": return home.light_fixtures
		"device": return home.devices
	return home.furniture

func find(kind,id):
	for obj in items(kind):
		if obj[keys[kind]] == id: return obj
	return {}

func create(kind,room,title,pos):
	var obj = {"room_id":room,"name":title,"position_cm":pos,"rotation_deg":0}
	var uid = Crypto.new().generate_random_bytes(8).hex_encode()
	obj[keys[kind]] = ("did:" if kind=="device" else "")+uid
	if kind=="device":
		obj.merge(SmartHomeEntities.device_binding(obj.device_key,home.home_id,room))
		obj.pending = false
	elif kind=="fixture":
		obj.merge(SmartHomeEntities.light_fixture(uid,room,{}))
		obj.height_cm = 280
	elif kind=="opening":
		obj.merge(SmartHomeEntities.opening(uid,"door" if title=="门" else "window","",pos,90,210))
	return obj

# Keep the editor's two-axis drag coordinates separate from M1's x/y/z records.
func convert_positions(value,exporting):
	if value is Array:
		for item in value: convert_positions(item,exporting)
	elif value is Dictionary:
		var p = value.get("position_cm")
		if exporting and p is Array:
			value.position_cm = {"x":p[0],"y":p[1],"z":value.get("height_cm",0) if not value.has("opening_id") else 0}
			if value.has("opening_id"): value.origin_cm = p
		elif not exporting and p is Dictionary:
			value.height_cm = p.get("z",0) if not value.has("opening_id") else value.get("height_cm",210)
			value.position_cm = [p.x,p.y]
		for item in value.values(): convert_positions(item,exporting)

func snapshot(source):
	var copy = source.duplicate(true)
	convert_positions(copy,true)
	return copy

func pending():
	return home.devices.filter(func(d): return d.get("pending",false))

func fixture_ids(d):
	var ids = d.get("bound_fixture_ids",[]).duplicate()
	if d.get("fixture_id") and not d.fixture_id in ids: ids.append(d.fixture_id)
	return ids

func remember(memory,d,removed=""):
	var ids = fixture_ids(d)
	var lamps = home.light_fixtures.filter(func(f): return f.fixture_id in ids)
	memory.remember(d,lamps.duplicate(true),removed)

func save():
	var memory = PlacementMemory.new()
	memory.entries = home.placement_memory.entries.duplicate(true)
	for d in home.devices:
		if not d.get("pending",false): remember(memory,d)
	home.placement_memory = memory.to_dict()
	home.undo_stack.merge(stack.to_dict(),true)
	failed = not store.save_snapshot(snapshot(home)).ok
	return not failed

func patch(kind,id,value):
	var old = find(kind,id)
	return {"entity_type":kind,"entity_id":id,"before":null if old.is_empty() else old.duplicate(true),"after":value}

func edit(kind,id,value):
	var changes = [patch(kind,id,value)]
	if kind=="fixture" and value==null:
		for d in home.devices:
			if id in d.bound_fixture_ids or d.get("fixture_id")==id:
				var copy = d.duplicate(true)
				copy.bound_fixture_ids.erase(id)
				if copy.get("fixture_id")==id: copy.erase("fixture_id")
				changes.append(patch("device",d.device_key,copy))
	return commit(changes)

func commit(changes):
	if blocked(): return false
	var result = stack._apply_entity_patches(home,changes,false,{},{},false,false)
	if result.skipped: return false
	stack.record({"entity_patches":changes.duplicate(true)})
	home = result.state
	return dirty(changes)

func blocked():
	return busy or (not live() and not pending().is_empty()) or home.undo_stack.get("publishing",false)

func dirty(changes):
	home.has_unpublished_user_edits = true
	var ids = home.undo_stack.get("dirty",{})
	for change in changes:
		for obj in [change.before,change.after]:
			if obj:
				ids[obj.room_id] = true
				baked.erase(obj.room_id)
	home.undo_stack.dirty = ids
	return save()

func history(redo):
	if blocked(): return false
	var result = stack.redo(home) if redo else stack.undo(home)
	if not result.changed: return false
	home = result.state
	return dirty((stack.past if redo else stack.future).back().entity_patches)

func move(kind,id,pos):
	var obj = find(kind,id).duplicate(true)
	if obj.is_empty(): return false
	obj.position_cm = [snappedi(pos[0],5),snappedi(pos[1],5)]
	var door = kind=="opening" and obj.get("kind",obj.get("type",""))=="door"
	if inside(obj.room_id,obj.position_cm): return edit(kind,id,obj)
	if door and inside(obj.room_id,obj.position_cm,15): return edit(kind,id,obj)
	for room in rooms():
		if inside(room.room_id,obj.position_cm):
			if door:
				var target = obj.get("target_room_id","")
				for other in obj.get("connects_room_ids",[]):
					if target=="" and other!=obj.room_id: target = other
				if target==room.room_id: target = obj.room_id
				obj.target_room_id = target
				obj.connects_room_ids = [room.room_id,target] if target!="" else [room.room_id]
			obj.room_id = room.room_id
			return edit(kind,id,obj)
	if inside(obj.room_id,obj.position_cm,15): return edit(kind,id,obj)
	return false

func rotate(kind,id):
	var obj = find(kind,id).duplicate(true)
	obj.rotation_deg = (int(obj.get("rotation_deg",0))+90)%360
	return edit(kind,id,obj)

func resize(edge,value,index=0):
	var room = rooms()[index].duplicate(true)
	var axis = 0 if edge in [0,1] else 1
	var coords = room.polygon_cm.map(func(p): return p[axis])
	var high = edge in [1,2]
	var old = coords.max() if high else coords.min()
	var next = snappedi(value,5)
	if (high and next-coords.min()<60) or (not high and coords.max()-next<60): return false
	for p in room.polygon_cm:
		if p[axis]==old: p[axis]=next
	return edit("room",room.room_id,room)

func inside(room,pos,tolerance=0):
	var r = find("room",room)
	if r.is_empty(): return false
	var poly = PackedVector2Array()
	for p in r.polygon_cm: poly.append(Vector2(p[0],p[1]))
	var point = Vector2(pos[0],pos[1])
	if Geometry2D.is_point_in_polygon(point,poly): return true
	for i in poly.size():
		if Geometry2D.get_closest_point_to_segment(point,poly[i-1],poly[i]).distance_to(point)<=tolerance: return true
	return false

func reconcile(inventory):
	if busy: return false
	var memory = PlacementMemory.new()
	memory.entries = home.placement_memory.entries.duplicate(true)
	var incoming = inventory.map(func(d): return d.device_key)
	var removed = {}
	var retained = {}
	for old in home.devices:
		var gone = old.device_key not in incoming
		if not old.get("pending",false):
			remember(memory,old,Time.get_datetime_string_from_system(true)+"Z" if gone else "")
		if gone:
			if old.get("fixture_id"): removed[old.fixture_id] = true
		else:
			for id in fixture_ids(old): retained[id] = true
	for row in inventory:
		for id in fixture_ids(row): retained[id] = true
		var prior = memory.find(row.device_key)
		for f in prior.get("fixture_snapshots",[]):
			retained[f.fixture_id] = true
			if find("fixture",f.fixture_id).is_empty():
				home.light_fixtures.append(f.duplicate(true))
	home.light_fixtures = home.light_fixtures.filter(func(f): return not removed.has(f.fixture_id) or retained.has(f.fixture_id))
	var devices = []
	for raw in inventory:
		var d = raw.duplicate(true)
		var prior = memory.find(d.device_key)
		for field in ["fixture_snapshots","removed_at_utc","updated_at_utc"]: prior.erase(field)
		var room = d.get("mijia_room_id","")
		if room=="": room = d.get("room_id","")
		if not d.has("position_cm"): d.position_cm = [0,0]
		convert_positions(d,false)
		if live(): prior.erase("model")
		d.merge(prior,true)
		if d.get("unassigned",false) and prior and inside(prior.room_id,prior.position_cm,15):
			room = prior.room_id
			d.unassigned = false
		d.room_id = room
		d.bound_fixture_ids = d.get("bound_fixture_ids",[]).filter(func(id): return not find("fixture",id).is_empty())
		if d.get("fixture_id") and find("fixture",d.fixture_id).is_empty(): d.erase("fixture_id")
		d.pending = prior.is_empty() or d.get("unassigned",false) or not inside(room,d.position_cm,15)
		devices.append(d)
	home.devices = devices
	home.placement_memory = memory.to_dict()
	stack.record_cloud_reconciliation(home.home_id)
	home.undo_stack.system_dirty = true
	return save()

func place(id,room,pos):
	var d = find("device",id)
	if busy or not d.get("pending",false) or not inside(room,pos): return false
	if not d.get("unassigned",false) and d.room_id!=room: return false
	d.merge({"room_id":room,"pending":false,"unassigned":false,"position_cm":pos},true)
	home.undo_stack.system_dirty = true
	return save()

func bake(ids):
	var furniture = []
	for f in home.furniture:
		var p = f.position_cm
		var x = p[0]
		var y = p[1]
		var shape = CoordTransform.polygon_cm_to_world([[x-30,y],[x,y-25],[x+30,y],[x,y+25]])
		furniture.append({"room_id":f.room_id,"polygon":shape,"day_base":Color("af7547"),"night_base":Color("372e39")})
	var tiles = {"day_base":[Color("c2976e"),Color("d0a77c")],"night_base":[Color("384668"),Color("3b496b")]}
	for result in await baker.rebake_dirty(rooms(),ids,tiles,furniture):
		if result.get("rejected",false): return false
		baked[result.room_id] = result
	return true

func publish():
	if busy or failed or not pending().is_empty(): return false
	if home.undo_stack.get("publishing",false): return complete_stage()
	if not home.has_unpublished_user_edits and not home.undo_stack.get("system_dirty",false): return true
	busy = true
	var ok = await stage()
	busy = false
	return ok

func write(path,data):
	var f = FileAccess.open(path,FileAccess.WRITE)
	if not f: return false
	f.store_string(JSON.stringify(data))
	f.flush()
	return f.get_error()==OK

func stage():
	var version = int(home.map_version)+1
	var path = directory.path_join("v%d.tmp"%version)
	if DirAccess.dir_exists_absolute(path.trim_suffix(".tmp")): return false
	if DirAccess.dir_exists_absolute(path): LanSyncServer._remove_tree(path)
	if DirAccess.make_dir_recursive_absolute(path)!=OK: return false
	var dirty_ids = home.undo_stack.get("dirty",{}).keys()
	for room in rooms():
		if not room.room_id.is_valid_filename(): return false
		if not baked.has(room.room_id) and not room.room_id in dirty_ids:
			var prior = directory.path_join("v%d"%home.map_version)
			for key in ["day_base","night_base"]:
				var file = room.room_id+"-"+key+".png"
				if not FileAccess.file_exists(prior.path_join(file)) or DirAccess.copy_absolute(prior.path_join(file),path.path_join(file))!=OK:
					dirty_ids.append(room.room_id)
					break
	if not await bake(dirty_ids): return false
	for id in baked:
		for key in ["day_base","night_base"]:
			if baked[id][key].save_png(path.path_join(id+"-"+key+".png"))!=OK: return false
	var draft = home.duplicate(true)
	draft.map_version = version
	draft.has_unpublished_user_edits = false
	var files = MapPackageSchema.to_snapshot(snapshot(draft))
	for file in ["house.json","devices.json","furniture.json","light_fixtures.json"]:
		if not write(path.path_join(file),files[file]): return false
	var manifest = MapManifest.create(path,MapManifest._files(path))
	if not write(path.path_join("manifest.json"),manifest) or not MapManifest.verify(path,manifest): return false
	var original = home
	home = draft
	home.undo_stack.publishing = true
	if not save():
		home = original
		return false
	return complete_stage()

func complete_stage():
	var final = directory.path_join("v%d"%home.map_version)
	var source = final if DirAccess.dir_exists_absolute(final) else final+".tmp"
	if not FileAccess.file_exists(source+"/manifest.json"): return false
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(source+"/manifest.json"))
	if not manifest is Dictionary or not MapManifest.verify(source,manifest): return false
	if not DirAccess.dir_exists_absolute(final) and DirAccess.rename_absolute(final+".tmp",final)!=OK: return false
	server.configure_home(home.home_id,home.map_version,directory)
	home.undo_stack.merge({"publishing":false,"dirty":{},"system_dirty":false},true)
	baked.clear()
	if not save(): return false
	before_edit = home.duplicate(true)
	return true

func discard_edits():
	if busy or home.undo_stack.get("publishing",false) or before_edit.is_empty(): return false
	if int(before_edit.map_version)!=int(home.map_version): return false
	# Edits have already been autosaved. Commit only the previous state to the inactive slot.
	if not store.save_snapshot(snapshot(before_edit)).ok: return false
	home = before_edit.duplicate(true)
	stack.from_dict(home.undo_stack)
	return true

func live():
	return home.undo_stack.get("mijia",false)

func import_catalog(entry):
	if busy or failed: return false
	var changed = not live() or home.home_name!=entry.name or home.devices.size()!=entry.devices.size()
	if not live() and rooms().size()==1 and rooms()[0].room_id=="r1" and home.map_version==0 and not home.has_unpublished_user_edits and not home.devices and not home.furniture and entry.rooms:
		rooms().clear()
	home.undo_stack.mijia = true
	home.home_name = entry.name
	var used = rooms().map(func(r): return int(r.room_mask_id))
	for rid in entry.rooms:
		var current = find("room",rid)
		if current:
			if current.name!=entry.rooms[rid]: changed = true
			current.name = entry.rooms[rid]
			continue
		changed = true
		var mask = 1
		while mask in used: mask+=1
		if mask>255: return false
		used.append(mask)
		var x = (rooms().size()%4)*560
		var y = floori(rooms().size()/4.0)*450
		rooms().append({"room_id":rid,"name":entry.rooms[rid],"room_mask_id":mask,"placeholder":true,
			"polygon_cm":[[x,y],[x+500,y],[x+500,y+390],[x,y+390]]})
	var inventory = []
	for row in entry.devices:
		var device = SmartHomeEntities.device_binding(row.did,home.home_id,row.room_id)
		device.name = row.name
		device.model = row.model
		device.mijia_room_id = row.room_id
		var old = find("device",device.device_key)
		if not old or old.name!=device.name or old.model!=device.model or old.mijia_room_id!=row.room_id:
			changed = true
		inventory.append(device)
	if not changed: return true
	if not reconcile(inventory): return false
	before_edit = home.duplicate(true)
	return true
