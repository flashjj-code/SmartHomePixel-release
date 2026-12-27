extends RefCounted
class_name MapPackageSchema

const VERSION := "1.0.0"
const SNAPSHOT_FILES := ["house.json", "furniture.json", "light_fixtures.json", "devices.json", "undo_stack.json", "placement_memory.json"]

static func empty_home(home_id: String, home_name: String = "我的家") -> Dictionary:
	return {
		"schema_version": VERSION,
		"home_id": home_id,
		"home_name": home_name,
		"map_version": 0,
		"has_unpublished_user_edits": false,
		"floors": [],
		"connections": [],
		"furniture": [],
		"light_fixtures": [],
		"devices": [],
		"undo_stack": {"past": [], "future": [], "barriers": []},
		"placement_memory": {"schema_version": VERSION, "max_entries": 2000, "entries": {}}
	}

static func to_snapshot(home: Dictionary) -> Dictionary:
	return {
		"house.json": {
			"schema_version": VERSION,
			"home_id": home.get("home_id", ""),
			"home_name": home.get("home_name", ""),
			"map_version": int(home.get("map_version", 0)),
			"has_unpublished_user_edits": bool(home.get("has_unpublished_user_edits", false)),
			"floors": home.get("floors", []),
			"connections": home.get("connections", [])
		},
		"furniture.json": {"schema_version": VERSION, "furniture": home.get("furniture", [])},
		"light_fixtures.json": {"schema_version": VERSION, "light_fixtures": home.get("light_fixtures", [])},
		"devices.json": {"schema_version": VERSION, "devices": home.get("devices", [])},
		"undo_stack.json": home.get("undo_stack", {"past": [], "future": [], "barriers": []}),
		"placement_memory.json": home.get("placement_memory", {"schema_version": VERSION, "max_entries": 2000, "entries": {}})
	}

static func from_snapshot(files: Dictionary) -> Dictionary:
	var house: Dictionary = files.get("house.json", {})
	return {
		"schema_version": house.get("schema_version", VERSION),
		"home_id": house.get("home_id", ""),
		"home_name": house.get("home_name", ""),
		"map_version": int(house.get("map_version", 0)),
		"has_unpublished_user_edits": bool(house.get("has_unpublished_user_edits", false)),
		"floors": house.get("floors", []),
		"connections": house.get("connections", []),
		"furniture": files.get("furniture.json", {}).get("furniture", []),
		"light_fixtures": files.get("light_fixtures.json", {}).get("light_fixtures", []),
		"devices": files.get("devices.json", {}).get("devices", []),
		"undo_stack": files.get("undo_stack.json", {}),
		"placement_memory": files.get("placement_memory.json", {})
	}
