extends RefCounted
class_name SchemaValidator

const MapPackageSchemaScript = preload("res://core/schema/map_package_schema.gd")

const VERSION := "1.0.0"
const HOME_ID_PATTERN := "^[A-Za-z0-9_-]+$"

static func validate_home(home: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	if home.get("schema_version", "") != VERSION:
		errors.append("schema_version must be 1.0.0")
	var home_id := String(home.get("home_id", ""))
	var home_regex := RegEx.new()
	home_regex.compile(HOME_ID_PATTERN)
	if home_regex.search(home_id) == null:
		errors.append("home_id is required")
	if int(home.get("map_version", -1)) < 0:
		errors.append("map_version must be non-negative")
	if not home.get("floors", []) is Array:
		errors.append("floors must be an array")
	if not home.get("furniture", []) is Array or not home.get("light_fixtures", []) is Array or not home.get("devices", []) is Array:
		errors.append("entity collections must be arrays")
	_collect_forbidden_fields(home, "", errors)
	_validate_entities(home, errors)
	return {"ok": errors.is_empty(), "errors": errors}

static func validate_snapshot(files: Dictionary, home_id: String) -> Dictionary:
	var errors: Array[String] = []
	for filename in MapPackageSchemaScript.SNAPSHOT_FILES:
		if not files.has(filename) or not files[filename] is Dictionary:
			errors.append("missing " + filename)
	_collect_forbidden_fields(files, "", errors)
	var home: Dictionary = MapPackageSchemaScript.from_snapshot(files)
	var result := validate_home(home)
	for error in result.errors:
		errors.append(error)
	if home.get("home_id", "") != home_id:
		errors.append("home_id mismatch")
	return {"ok": errors.is_empty(), "errors": errors}

static func _collect_forbidden_fields(value: Variant, path: String, errors: Array[String]) -> void:
	if value is Dictionary:
		for key in value:
			var field = String(key).to_lower()
			if field in ["token","ssecurity","servicetoken","passtoken","localip"] or (field=="last_localip_readonly" and value[key]!=""):
				errors.append("private device field is forbidden")
				continue
			var child_path := path + "." + String(key)
			if String(key).to_lower().contains("pixel") or String(key).to_lower().ends_with("_px"):
				errors.append("pixel-derived field is forbidden: " + child_path)
			_collect_forbidden_fields(value[key], child_path, errors)
	elif value is Array:
		for index in value.size():
			_collect_forbidden_fields(value[index], path + "[" + str(index) + "]", errors)

static func _validate_entities(home: Dictionary, errors: Array[String]) -> void:
	var fixture_ids := {}
	var room_ids := {}
	var room_masks := {}
	for floor in home.get("floors", []):
		for room in floor.get("rooms", []):
			var room_id := String(room.get("room_id", ""))
			var mask_id := int(room.get("room_mask_id", 0))
			if room_id.is_empty() or room_ids.has(room_id):
				errors.append("room ids must be unique")
			room_ids[room_id] = true
			if mask_id < 1 or mask_id > 255 or room_masks.has(mask_id):
				errors.append("room_mask_id must be unique in 1..255")
			room_masks[mask_id] = true
	for fixture in home.get("light_fixtures", []):
		var fixture_id := String(fixture.get("fixture_id", ""))
		if fixture_id.is_empty() or fixture_ids.has(fixture_id):
			errors.append("light fixture ids must be unique")
		fixture_ids[fixture_id] = true
	for device in home.get("devices", []):
		if String(device.get("device_key", "")).is_empty():
			errors.append("device_key is required")
		if not device.has("bound_fixture_ids"):
			errors.append("bound_fixture_ids is required")
		else:
			var bound_ids = device.get("bound_fixture_ids", [])
			if not bound_ids is Array:
				errors.append("bound_fixture_ids must be an array")
			else:
				var seen := {}
				for bound_id in bound_ids:
					var id := String(bound_id)
					if seen.has(id) or not fixture_ids.has(id):
						errors.append("bound_fixture_ids must reference existing unique fixtures")
					seen[id] = true
		var fixture_id = device.get("fixture_id")
		if fixture_id != null and not String(fixture_id).is_empty() and not fixture_ids.has(String(fixture_id)):
			errors.append("fixture_id must reference an existing fixture")
