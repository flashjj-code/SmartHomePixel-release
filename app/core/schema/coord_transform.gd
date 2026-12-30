extends RefCounted
class_name CoordTransform

const ISO_X_PER_CM := 0.50
const ISO_Y_PER_CM := 0.25
const ISO_Z_PER_CM := 0.50

static func cm_to_world_px(x_cm: int, y_cm: int, z_cm: int) -> Vector2:
	return Vector2(
		round((x_cm - y_cm) * ISO_X_PER_CM),
		round((x_cm + y_cm) * ISO_Y_PER_CM - z_cm * ISO_Z_PER_CM)
	)

static func polygon_cm_to_world(polygon_cm: Array) -> PackedVector2Array:
	var result := PackedVector2Array()
	for point in polygon_cm:
		result.append(cm_to_world_px(int(point[0]), int(point[1]), 0))
	return result

static func derive_room_clip_polygon(room: Dictionary, walls: Array) -> PackedVector2Array:
	# Clip geometry is a runtime projection. It deliberately never becomes part of the JSON model.
	var polygon: Array = room.get("polygon_cm", [])
	return polygon_cm_to_world(polygon)
