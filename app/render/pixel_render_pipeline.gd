extends Node2D
class_name PixelRenderPipeline

var nearest_neighbor := true
var integer_scale := 1
var camera_mode := "whole_home"
var camera_target := Vector2.ZERO
var camera_position := Vector2.ZERO
var camera_zoom := 1.0
var room_id_pass := RoomIdBufferPass.new()

func configure_viewport(size: Vector2i, stretch := 0) -> void:
	room_id_pass.configure(size, Transform2D.IDENTITY, stretch)

func pan_drag(delta: Vector2) -> void:
	camera_position += delta

func focus_room(room: Dictionary, duration := 0.3) -> void:
	var polygon := CoordTransform.polygon_cm_to_world(room.get("polygon_cm", []))
	camera_mode = "room"
	camera_target = _polygon_center(polygon)
	camera_zoom = 2.0

static func _polygon_center(polygon: PackedVector2Array) -> Vector2:
	if polygon.is_empty():
		return Vector2.ZERO
	var total := Vector2.ZERO
	for point in polygon:
		total += point
	return total / polygon.size()

func return_to_whole_home() -> void:
	camera_mode = "whole_home"; camera_target = Vector2.ZERO; camera_zoom = 1.0

func update_room_id(camera: Transform2D, dynamic_signature := "") -> bool:
	return room_id_pass.update_if_needed(camera, dynamic_signature)
