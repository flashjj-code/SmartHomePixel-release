extends Node
class_name RoomIdBufferPass

const CoordTransform = preload("res://core/schema/coord_transform.gd")
var room_id_subviewport: SubViewport
var layer: Node2D
var mirrors := {}
var last_signature := ""
var dirty := true

func configure(size: Vector2i, camera: Transform2D, _stretch: int) -> void:
	if not room_id_subviewport:
		room_id_subviewport = SubViewport.new()
		layer = Node2D.new()
	var view := room_id_subviewport
	if not view.get_parent():
		view.name = "RoomIDSubViewport"
		add_child(view)
		layer.y_sort_enabled = true
		view.add_child(layer)
	view.size = size
	view.size_2d_override = size
	view.transparent_bg = true
	view.msaa_2d = Viewport.MSAA_DISABLED
	view.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	dirty = true
	update_if_needed(camera,"")

func update_if_needed(camera: Transform2D, signature: String) -> bool:
	for source in mirrors.keys():
		var copy: Polygon2D = mirrors[source]
		if not is_instance_valid(source):
			copy.free()
			mirrors.erase(source)
			dirty = true
			continue
		if copy.transform != source.transform or copy.visible != source.visible or copy.polygon != source.polygon or copy.z_index != source.z_index:
			copy.transform = source.transform
			copy.visible = source.visible
			copy.polygon = source.polygon
			copy.z_index = source.z_index
			dirty = true
	if not dirty and last_signature == signature and room_id_subviewport.canvas_transform == camera:
		return false
	last_signature = signature
	room_id_subviewport.canvas_transform = camera
	room_id_subviewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	dirty = false
	return true

func add_occluder(node: Polygon2D, room_mask_id: int) -> Polygon2D:
	var copy := Polygon2D.new()
	copy.color = Color8(room_mask_id,0,0)
	node.set_meta("room_mask_id",room_mask_id)
	layer.add_child(copy)
	mirrors[node] = copy
	dirty = true
	update_if_needed(room_id_subviewport.canvas_transform,last_signature)
	return copy

func draw_room(room: Dictionary) -> Polygon2D:
	var floor_node := Polygon2D.new()
	floor_node.polygon = derive_room_geometry(room).polygon
	floor_node.color = Color8(room.room_mask_id,0,0)
	floor_node.z_index = -1
	room_id_subviewport.add_child(floor_node)
	dirty = true
	update_if_needed(room_id_subviewport.canvas_transform,last_signature)
	return floor_node

func derive_room_geometry(room: Dictionary) -> Dictionary:
	return {"polygon":CoordTransform.polygon_cm_to_world(room.polygon_cm),"room_mask_id":room.room_mask_id}
