extends RefCounted
class_name PlacementMemory

const MapPackageSchemaScript = preload("res://core/schema/map_package_schema.gd")
const DeviceIdentityScript = preload("res://core/data/device_identity.gd")

const MAX_ENTRIES := 2000
var entries: Dictionary = {}

func remember(device: Dictionary, fixture_snapshots: Array = [], removed_at_utc: String = "") -> void:
	var identity: Dictionary = DeviceIdentityScript.parse(String(device.get("mijia_did", device.get("device_key", ""))))
	var key := String(identity.device_key)
	if key.is_empty():
		return
	var snapshot := {
		"mijia_did": identity.mijia_did,
		"device_key": identity.device_key,
		"parent_did": identity.parent_did,
		"sub_index": identity.sub_index,
		"model": device.get("model", ""),
		"home_id": device.get("home_id", ""),
		"room_id": device.get("room_id", ""),
		"position_cm": device.get("position_cm", {}),
		"rotation_deg": device.get("rotation_deg", 0),
		"controls_light": device.get("controls_light", false),
		"fixture_id": device.get("fixture_id"),
		"bound_fixture_ids": device.get("bound_fixture_ids", []),
		"fixture_snapshots": fixture_snapshots,
		"show_key_metric": device.get("show_key_metric", false),
		"room_polygon_hash": device.get("room_polygon_hash", ""),
		"removed_at_utc": removed_at_utc,
		"updated_at_utc": Time.get_datetime_string_from_system(true)
	}
	entries[key] = snapshot
	_trim()

func find(mijia_did: String) -> Dictionary:
	var identity: Dictionary = DeviceIdentityScript.parse(mijia_did)
	return entries.get(identity.device_key, {}).duplicate(true)

func remove(mijia_did: String) -> void:
	var identity: Dictionary = DeviceIdentityScript.parse(mijia_did)
	entries.erase(identity.device_key)

func to_dict() -> Dictionary:
	return {"schema_version": MapPackageSchemaScript.VERSION, "max_entries": MAX_ENTRIES, "entries": entries.duplicate(true)}

func from_dict(value: Dictionary) -> void:
	entries.clear()
	var raw_entries: Dictionary = value.get("entries", {})
	for legacy_key in raw_entries:
		var entry: Dictionary = raw_entries[legacy_key].duplicate(true)
		var identity: Dictionary = DeviceIdentityScript.parse(String(entry.get("mijia_did", legacy_key)))
		entry["mijia_did"] = identity.mijia_did
		entry["device_key"] = identity.device_key
		entry["parent_did"] = identity.parent_did
		entry["sub_index"] = identity.sub_index
		entries[identity.device_key] = entry
	_trim()

func _trim() -> void:
	while entries.size() > MAX_ENTRIES:
		var oldest_key := String(entries.keys()[0])
		var oldest_value := String(entries[oldest_key].get("updated_at_utc", ""))
		for key in entries:
			var candidate := String(entries[key].get("updated_at_utc", ""))
			if candidate < oldest_value:
				oldest_key = String(key)
				oldest_value = candidate
		entries.erase(oldest_key)
