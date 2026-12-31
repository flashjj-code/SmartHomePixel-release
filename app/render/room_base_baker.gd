extends RefCounted
class_name RoomBaseBaker

const Iso = preload("res://core/schema/coord_transform.gd")
const MAX_VRAM_BYTES := 180 * 1024 * 1024
var _cache := {}

static func shape(parent: Node, points: PackedVector2Array, tint: Color) -> Polygon2D:
	var face := Polygon2D.new()
	face.polygon = points
	face.color = tint
	parent.add_child(face)
	return face

func bake_room(room: Dictionary, material_tiles: Dictionary = {}, furniture: Array = []) -> Dictionary:
	var floor_poly := Iso.polygon_cm_to_world(room.polygon_cm)
	var bounds := Rect2(floor_poly[0],Vector2.ZERO)
	for p in floor_poly:
		bounds = bounds.expand(p)
	for item in furniture:
		for p in item.polygon:
			bounds = bounds.expand(p)
	var ratio := minf(1.0,minf(1024.0/bounds.size.x,640.0/bounds.size.y))
	var size := Vector2i((bounds.size*ratio).ceil()).max(Vector2i(512,384)).min(Vector2i(1024,640))
	var bytes := size.x*size.y*4
	var peak := bytes*3 + int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
	for entry in _cache.values():
		peak += int(entry.vram_bytes)
	if peak >= MAX_VRAM_BYTES:
		return {"rejected":true,"reason":"vram_budget_exceeded"}
	var vp := SubViewport.new()
	vp.size = size
	vp.transparent_bg = true
	Engine.get_main_loop().root.add_child(vp)
	vp.canvas_transform = Transform2D(0,-bounds.position*ratio).scaled_local(Vector2.ONE*ratio)
	var result := {"room_id":room.room_id,"size_px":size,"origin":bounds.position,"scale":ratio,"vram_bytes":bytes*2}
	for key in ["day_base","night_base"]:
		var surface := Node2D.new()
		vp.add_child(surface)
		var palette: Array = material_tiles.get(key,[base_color(key)])
		var floor_node := shape(surface,floor_poly,palette[0])
		floor_node.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
		if palette.size()>1:
			for row in range(ceili(bounds.size.y/24)):
				var start := bounds.position+Vector2(0,row*24)
				var dx := Vector2(bounds.size.x,0)
				var dy := Vector2(0,12)
				shape(floor_node,[start,start+dx,start+dx+dy,start+dy],palette[1])
		for item in furniture:
			shape(surface,item.polygon,item[key])
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		result[key] = vp.get_texture().get_image()
		surface.free()
	vp.queue_free()
	_cache[room.room_id] = result
	return result

func rebake_dirty(rooms: Array, dirty_room_ids: Array, tiles: Dictionary = {}, furniture: Array = []) -> Array:
	var results := []
	for room in rooms:
		if room.room_id in dirty_room_ids:
			var items := furniture.filter(func(item): return item.room_id == room.room_id)
			results.append(await bake_room(room,tiles,items))
	return results

func resident_vram(ids: Array) -> int:
	var total := 0
	for id in ids:
		total += int(_cache.get(id,{}).get("vram_bytes",0))
	return total

func within_budget(ids: Array) -> bool:
	return resident_vram(ids) < MAX_VRAM_BYTES

func base_color(key: String) -> Color:
	return Color("a68c70") if key == "day_base" else Color("384668")

# Cache the sample's projected static geometry once, independent of live fixtures.
static func living_night(parent: Node, size: Vector2i) -> Texture2D:
	var vp := SubViewport.new()
	vp.size = size
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	parent.add_child(vp)
	vp.add_child(preload("living_room_night.gd").new())
	return vp.get_texture()
