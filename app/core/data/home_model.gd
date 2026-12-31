extends RefCounted
class_name HomeModel

const MapPackageSchemaScript = preload("res://core/schema/map_package_schema.gd")
const CoordTransformScript = preload("res://core/schema/coord_transform.gd")

static func create(home_id: String, home_name: String = "我的家") -> Dictionary:
	return MapPackageSchemaScript.empty_home(home_id, home_name)

static func derive_room_clip_polygons(home: Dictionary) -> Dictionary:
	var result := {}
	var walls: Array = []
	for floor in home.get("floors", []):
		walls.append_array(floor.get("walls", []))
		for room in floor.get("rooms", []):
			result[room.get("room_id", "")] = CoordTransformScript.derive_room_clip_polygon(room, walls)
	return result

static func increment_map_version(home: Dictionary) -> Dictionary:
	var copy := home.duplicate(true)
	copy["map_version"] = int(copy.get("map_version", 0)) + 1
	copy["has_unpublished_user_edits"] = false
	return copy

static func mark_user_edit(home: Dictionary) -> Dictionary:
	var copy := home.duplicate(true)
	copy["has_unpublished_user_edits"] = true
	return copy

static func can_auto_publish(home: Dictionary) -> bool:
	return not bool(home.get("has_unpublished_user_edits", false))

static func publish_if_allowed(home: Dictionary, system_change: bool) -> Dictionary:
	if system_change and not can_auto_publish(home):
		return {"published": false, "home": home.duplicate(true), "reason": "has_unpublished_user_edits"}
	return {"published": true, "home": increment_map_version(home)}
