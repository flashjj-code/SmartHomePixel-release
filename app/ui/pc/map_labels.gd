extends Control

const ICON_SIZE := Vector2(20,20)
const HIT_SIZE := Vector2(28,28)
const GROUP_DISTANCE := 22.0
const GLYPHS := {"lamp":"灯","ac":"调","curtain":"帘","switch":"控","air":"净","fan":"扇"}
var board
var tier := -1
var icons := []
var captions := []
var hits := []
var hovered := {}

func hover_at(at: Vector2):
	var next := hit_at(at)
	if next.get("id")!=hovered.get("id") or next.get("kind")!=hovered.get("kind"):
		hovered = next
		relayout()

func detail_level(s: float) -> int:
	if tier<0: return 0 if s<0.75 else (1 if s<1 else 2)
	var level := tier
	if level==0 and s>=0.75*1.08: level = 1
	if level==1 and s>=1.0*1.08: level = 2
	if level==2 and s<1.0*0.92: level = 1
	if level==1 and s<0.75*0.92: level = 0
	return level

func relayout():
	var pc = board.pc
	tier = detail_level(board.ratio)
	board.camera.tier = tier
	hits.clear()
	icons.clear()
	captions.clear()
	var reserved := []
	for button in board.buttons: reserved.append(button.get_rect().grow(2))
	var names := []
	var devices := []
	var totals := {}
	var open := {}
	var selected: String = pc.selected if pc.editing else pc.ui.selected
	for item in board.label_entities():
		item.priority = 0 if item.id==selected else (1 if item.id==hovered.get("id") else 4)
		if item.kind=="device":
			totals[item.room_id] = totals.get(item.room_id,0)+1
			open[item.room_id] = open.get(item.room_id,0)+int(item.get("on",false))
			if tier>0 or item.priority<2: devices.append(item)
		else:
			var hit_size: Vector2 = item.get("hit_size",HIT_SIZE)
			var rect := Rect2(item.point-hit_size*0.5,hit_size)
			hits.append({"rect":rect,"point":item.point,"kind":item.kind,"id":item.id})
			reserved.append(rect)
			for shape in item.get("regions",[]):
				var box := Rect2(shape[0],Vector2.ZERO)
				for p in shape: box = box.expand(p)
				hits.append({"rect":box,"point":box.get_center(),"kind":item.kind,"id":item.id,"polygon":shape})
			if item.priority<2:
				names.append(item)
	for group in groups_of(devices):
		var entry: Dictionary = group[0]
		var point: Vector2 = entry.point
		var active := false
		for item in group:
			active = active or item.get("on",false) or item.id==selected
		var title: String = "×%d"%group.size() if group.size()>1 else GLYPHS.get(entry.get("category",""),"器")
		var dimensions := ICON_SIZE
		if group.size()>1:
			var font: Font = pc.ui.wood.default_font
			dimensions.x = maxf(dimensions.x,ceilf(font.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x)+4)
		var rect := Rect2(point-dimensions*0.5,dimensions)
		icons.append({"point":point,"rect":rect,"text":title,"active":active})
		reserved.append(rect)
		var hotspot := HIT_SIZE.max(dimensions+Vector2(8,8))
		var hit := {"rect":Rect2(point-hotspot*0.5,hotspot),"point":point,"kind":entry.kind,"id":entry.id}
		if group.size()>1: hit.members = group
		hits.append(hit)
		for item in group:
			if item.priority<2 or (group.size()==1 and tier==2):
				var named: Dictionary = item.duplicate()
				named.point = point
				named.hit_size = dimensions
				names.append(named)
	for room in board.map_rooms():
		if room.polygon_cm.is_empty(): continue
		var point := Vector2.ZERO
		for p in room.polygon_cm: point += board.project_cm(p)
		point /= room.polygon_cm.size()
		var waiting: int = board.pending_count(room.room_id)
		var title: String = room.name
		if waiting: title += " · %d 待放"%waiting
		elif tier==0:
			title += (" · %d 台"%totals.get(room.room_id,0)) if pc.editing else (" · 开 %d"%open.get(room.room_id,0))
		names.append({"kind":"room","id":room.room_id,"point":point,"name":title,"priority":2})
	names.sort_custom(func(a,b): return a.priority<b.priority)
	for item in names: add_caption(item,reserved)
	queue_redraw()

func groups_of(devices: Array) -> Array:
	var groups := []
	for item in devices:
		var connected := []
		for group in groups:
			if group.any(func(other): return item.point.distance_squared_to(other.point)<GROUP_DISTANCE*GROUP_DISTANCE):
				connected.append(group)
		if connected.is_empty():
			groups.append([item])
		else:
			for i in range(1,connected.size()):
				connected[0].append_array(connected[i])
				groups.erase(connected[i])
			connected[0].append(item)
	return groups

func add_caption(item: Dictionary, reserved: Array):
	var area := Rect2(Vector2.ZERO,size).grow(-2)
	var room: bool = item.kind=="room"
	var font_size := 15 if room else 13
	var font: Font = board.pc.ui.wood.default_font
	var title: String = item.name
	var metric: String = item.get("metric","") if tier==2 else ""
	if not metric.is_empty(): title += " · "+metric
	var dimensions := Vector2(minf(area.size.x,font.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x+12),24 if room else 20)
	if dimensions.x<=0: return
	var p: Vector2 = item.point
	var middle := dimensions*0.5
	var gap: Vector2 = item.get("hit_size",ICON_SIZE)*0.5+Vector2(3,3)
	var candidates := []
	if room: candidates.append(p-middle)
	candidates.append_array([p+Vector2(-middle.x,gap.y),p-Vector2(middle.x,dimensions.y+gap.y),
		p+Vector2(gap.x,-middle.y),p-Vector2(dimensions.x+gap.x,middle.y)])
	var required: bool = item.priority<2 or (room and (tier==0 or board.pending_count(item.id)>0))
	if required and area.has_point(p):
		for step in [24,48,72]:
			for offset in [Vector2.DOWN,Vector2.UP,Vector2.RIGHT,Vector2.LEFT]:
				candidates.append((p-middle+offset*step).clamp(area.position,area.end-dimensions))
	for pos in candidates:
		var rect := Rect2(pos,dimensions)
		if not area.encloses(rect): continue
		if reserved.any(func(other): return rect.grow(1).intersects(other)): continue
		record_caption(item,rect,title,font_size,reserved)
		return
	if required and area.has_point(p):
		var pos: Vector2 = candidates[0].clamp(area.position,area.end-dimensions)
		record_caption(item,Rect2(pos,dimensions),title,font_size,reserved)

func record_caption(item: Dictionary, rect: Rect2, title: String, font_size: int, reserved: Array):
	reserved.append(rect)
	captions.append({"rect":rect,"text":title,"size":font_size,"active":item.priority==0})
	hits.append({"rect":rect,"point":rect.get_center(),"kind":item.kind,"id":item.id,"caption":true})

func hit_at(at: Vector2) -> Dictionary:
	var hit := {}
	var distance := INF
	for entry in hits:
		if not entry.rect.has_point(at): continue
		if entry.has("polygon") and not Geometry2D.is_point_in_polygon(at,entry.polygon): continue
		var next: float = entry.point.distance_squared_to(at)
		if next>=distance: continue
		hit = entry
		distance = next
	return hit

func device_anchor(id: String) -> Rect2:
	for hit in hits:
		if (hit.id==id and not hit.get("caption",false)) or hit.get("members",[]).any(func(item): return item.id==id):
			return Rect2(global_position+hit.rect.position,hit.rect.size)
	return Rect2()

func _draw():
	if not board: return
	var wood = board.pc.ui.wood
	var font: Font = wood.default_font
	var ordered := captions.duplicate()
	ordered.reverse()
	for item in icons+ordered:
		var rect: Rect2 = item.rect
		var font_size: int = item.get("size",13)
		draw_style_box(wood.box("accent" if item.active else "surface",4,1),rect)
		var baseline := rect.get_center().y+(font.get_ascent(font_size)-font.get_descent(font_size))*0.5
		draw_string(font,Vector2(rect.position.x+2,baseline),item.text,HORIZONTAL_ALIGNMENT_CENTER,rect.size.x-4,font_size,
			wood.tone("contrast" if item.active else "ink"))
