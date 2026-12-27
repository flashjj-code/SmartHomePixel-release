extends RefCounted
class_name SmartHomeEntities

const HomeModelScript = preload("res://core/data/home_model.gd")
const DeviceIdentityScript = preload("res://core/data/device_identity.gd")

static func home(home_id: String, name: String = "我的家") -> Dictionary:
	return HomeModelScript.create(home_id, name)

static func room(room_id: String, name: String, polygon_cm: Array, floor_id: String = "floor_1", room_mask_id: int = -1) -> Dictionary:
	return {"room_id": room_id, "floor_id": floor_id, "name": name, "polygon_cm": polygon_cm, "walls": [], "openings": [], "ceiling_height_cm": 280, "room_mask_id": room_mask_id}

static func wall(wall_id: String, start_cm: Array, end_cm: Array, thickness_cm: int = 22) -> Dictionary:
	return {"wall_id": wall_id, "start_cm": start_cm, "end_cm": end_cm, "thickness_cm": thickness_cm, "height_cm": 280, "role": "interior", "adjacent_room_ids": []}

static func opening(opening_id: String, kind: String, wall_id: String, origin_cm: Array, width_cm: int, height_cm: int) -> Dictionary:
	return {"opening_id": opening_id, "kind": kind, "wall_id": wall_id, "origin_cm": origin_cm, "axis": "x", "width_cm": width_cm, "height_cm": height_cm, "sill_height_cm": 0, "connects_room_ids": []}

static func connection(connection_id: String, from_room_id: String, to_room_id: String, opening_id: String = "") -> Dictionary:
	return {"connection_id": connection_id, "from_room_id": from_room_id, "to_room_id": to_room_id, "opening_id": opening_id}

static func furniture_instance(furn_id: String, room_id: String, origin_cm: Dictionary, size_cm: Dictionary, asset_id: String = "") -> Dictionary:
	return {"furn_id": furn_id, "type": "unknown", "name": "", "asset_id": asset_id, "room_id": room_id, "origin_cm": origin_cm, "size_cm": size_cm, "rotation_deg": 0, "is_floor_decal": false, "confidence": 1.0, "needs_position_review": false}

static func light_fixture(fixture_id: String, room_id: String, position_cm: Dictionary, asset_id: String = "") -> Dictionary:
	return {"fixture_id": fixture_id, "asset_id": asset_id, "room_id": room_id, "name": "", "position_cm": position_cm, "rotation_deg": 0, "transition_sec": 0.3, "light_profile": {"emitter_type": "point_dual", "color_rgb": [1.0, 0.48, 0.16], "wall_offset_cm": [0, 0, 0], "wall_sigma_cm": 200, "wall_falloff_k": 1.65, "wall_weight": 0.54, "floor_offset_cm": [0, 0, 0], "floor_sigma_cm": 340, "floor_falloff_k": 1.75, "floor_weight": 0.22}}

static func device_binding(device_key: String, home_id: String, room_id: String = "") -> Dictionary:
	var identity: Dictionary = DeviceIdentityScript.parse(device_key)
	return {"device_key": identity.device_key, "mijia_did": identity.mijia_did, "parent_did": identity.parent_did, "sub_index": identity.sub_index, "model": "", "name": "", "home_id": home_id, "room_id": room_id, "mijia_room_id": "", "unassigned": room_id.is_empty(), "pending": true, "category": "", "controls_light": false, "fixture_id": null, "bound_fixture_ids": [], "position_cm": {"x": 0, "y": 0, "z": 0}, "hotspot_radius_cm": 45, "rotation_deg": 0, "asset_id": "", "bound_opening_id": null, "miot_spec_ref": "", "show_key_metric": false, "last_localip_readonly": ""}
