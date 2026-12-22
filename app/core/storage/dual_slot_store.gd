extends RefCounted
class_name DualSlotStore

const MapPackageSchemaScript = preload("res://core/schema/map_package_schema.gd")
const SchemaValidatorScript = preload("res://core/schema/schema_validator.gd")
const SNAPSHOT_FILES = MapPackageSchemaScript.SNAPSHOT_FILES
const HOME_ID_PATTERN := "^[A-Za-z0-9_-]+$"
const VALID_SLOTS := ["slot_A", "slot_B"]

var root_path: String
var native_adapter: Object
var fault_marker_path := ""

func _init(storage_root: String, adapter: Object = null, marker_path: String = "") -> void:
	root_path = storage_root
	native_adapter = adapter
	fault_marker_path = marker_path

func home_workspace(home_id: String) -> String:
	return root_path.path_join("workspace").path_join("homes").path_join(home_id)

func save_snapshot(home: Dictionary) -> Dictionary:
	var home_id := String(home.get("home_id", ""))
	if not _valid_home_id(home_id):
		return {"ok": false, "error": "invalid home_id"}
	if not _native_available():
		return {"ok": false, "error": "native atomic_replace_file is required for production saves", "test_limit": "inject a native-compatible test adapter"}
	var validation: Dictionary = SchemaValidatorScript.validate_home(home)
	if not validation.ok:
		return {"ok": false, "error": "invalid schema", "errors": validation.errors}
	var workspace := home_workspace(home_id)
	DirAccess.make_dir_recursive_absolute(workspace)
	var existing := load_home(home_id)
	if existing.ok and int(home.get("map_version", 0)) < int(existing.home.get("map_version", 0)):
		return {"ok": false, "error": "map_version must be monotonic", "current_map_version": existing.home.get("map_version", 0)}
	var pointer := _read_json(workspace.path_join("active_pointer.json"))
	var base := _select_healthy_slot(workspace, home_id, pointer)
	var active_slot := String(base.get("slot", "slot_B"))
	var target_slot := "slot_B" if active_slot == "slot_A" else "slot_A"
	var tx_id := int(base.get("manifest", {}).get("tx_id", pointer.get("tx_id", 0))) + 1
	var target_path := workspace.path_join(target_slot)
	DirAccess.make_dir_recursive_absolute(target_path)
	_mark_phase("before_slot")
	var snapshot: Dictionary = MapPackageSchemaScript.to_snapshot(home)
	var file_meta := {}
	for filename in SNAPSHOT_FILES:
		var result := _write_json(target_path.path_join(filename), snapshot[filename])
		if not result.ok:
			return {"ok": false, "error": result.error, "active_slot": active_slot}
		file_meta[filename] = {"bytes": result.bytes, "sha256": result.sha256}
	_mark_phase("after_files")
	var manifest := {"schema_version": MapPackageSchemaScript.VERSION, "home_id": home_id, "tx_id": tx_id, "committed_at_utc": Time.get_datetime_string_from_system(true), "total_rooms": _room_count(home), "total_furniture": home.get("furniture", []).size(), "total_light_fixtures": home.get("light_fixtures", []).size(), "total_devices": home.get("devices", []).size(), "files": file_meta}
	var manifest_result := _write_json(target_path.path_join("slot_manifest.json"), manifest)
	if not manifest_result.ok:
		return {"ok": false, "error": manifest_result.error, "active_slot": active_slot}
	_mark_phase("after_manifest")
	var next_pointer := {"active_slot": target_slot, "tx_id": tx_id, "committed_at_utc": manifest.committed_at_utc}
	_mark_phase("before_pointer")
	var pointer_result := _atomic_write_pointer(workspace.path_join("active_pointer.json"), next_pointer)
	if not pointer_result.ok:
		return {"ok": false, "error": pointer_result.error, "active_slot": active_slot}
	_mark_phase("after_pointer")
	return {"ok": true, "active_slot": target_slot, "tx_id": tx_id, "files": file_meta}

func load_home(home_id: String) -> Dictionary:
	if not _valid_home_id(home_id):
		return {"ok": false, "error": "invalid home_id"}
	var workspace := home_workspace(home_id)
	var crashed := FileAccess.file_exists(workspace.path_join(".editor.lock"))
	var pointer := _read_json(workspace.path_join("active_pointer.json"))
	var selected := _select_healthy_slot(workspace, home_id, pointer)
	if not selected.ok:
		return {"ok": false, "error": "no healthy slot", "crashed_last_time": crashed}
	var slot := String(selected.slot)
	var manifest: Dictionary = selected.manifest
	var files: Dictionary = selected.files
	var pointer_valid := bool(selected.pointer_valid)
	var pointer_needs_repair := not pointer_valid or String(pointer.get("active_slot", "")) != slot or int(pointer.get("tx_id", -1)) != int(manifest.get("tx_id", -2))
	var repair_result := {"ok": true}
	if pointer_needs_repair:
		if _native_available():
			repair_result = _atomic_write_pointer(workspace.path_join("active_pointer.json"), {"active_slot": slot, "tx_id": manifest.get("tx_id", 0), "committed_at_utc": manifest.get("committed_at_utc", "")})
		else:
			repair_result = {"ok": false, "error": "native atomic_replace_file is required to repair active_pointer.json", "test_limit": "loaded healthy slot without pointer repair"}
	var home: Dictionary = MapPackageSchemaScript.from_snapshot(files)
	return {"ok": true, "home": home, "active_slot": slot, "pointer_repaired": pointer_needs_repair, "pointer_repair": repair_result, "crashed_last_time": crashed, "recovery": {"recovered_at_utc": manifest.get("committed_at_utc", ""), "room_count": manifest.get("total_rooms", 0), "furniture_count": manifest.get("total_furniture", 0), "device_count": manifest.get("total_devices", 0), "unsaved_edits_lost": crashed}}

func acquire_editor_lock(home_id: String) -> bool:
	if not _valid_home_id(home_id):
		return false
	var path := home_workspace(home_id).path_join(".editor.lock")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(Time.get_datetime_string_from_system(true))
	file.flush()
	return true

func release_editor_lock(home_id: String) -> void:
	if _valid_home_id(home_id):
		DirAccess.remove_absolute(home_workspace(home_id).path_join(".editor.lock"))

func _select_healthy_slot(workspace: String, home_id: String, pointer: Dictionary) -> Dictionary:
	var healthy: Array[Dictionary] = []
	for slot in VALID_SLOTS:
		var checked := _read_valid_slot(workspace.path_join(slot), home_id)
		if checked.ok:
			checked["slot"] = slot
			healthy.append(checked)
	var pointer_slot := String(pointer.get("active_slot", ""))
	var pointer_tx := int(pointer.get("tx_id", -1))
	for item in healthy:
		if item.slot == pointer_slot and int(item.manifest.get("tx_id", -2)) == pointer_tx:
			item["pointer_valid"] = true
			return item
	if healthy.is_empty():
		return {"ok": false}
	healthy.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.manifest.get("tx_id", -1)) > int(b.manifest.get("tx_id", -1))
	)
	healthy[0]["pointer_valid"] = false
	return healthy[0]

func _read_valid_slot(path: String, home_id: String) -> Dictionary:
	var manifest := _read_json(path.path_join("slot_manifest.json"))
	if manifest.get("home_id", "") != home_id or not _valid_slot_manifest(manifest):
		return {"ok": false}
	var files := {}
	for filename in SNAPSHOT_FILES:
		var file_path := path.path_join(filename)
		if not FileAccess.file_exists(file_path):
			return {"ok": false}
		var expected: Dictionary = manifest.get("files", {}).get(filename, {})
		var actual_bytes := FileAccess.get_file_as_bytes(file_path).size()
		var actual_sha := _sha256(file_path)
		if actual_bytes != int(expected.get("bytes", -1)) or actual_sha != String(expected.get("sha256", "")):
			return {"ok": false}
		files[filename] = _read_json(file_path)
	var valid: Dictionary = SchemaValidatorScript.validate_snapshot(files, home_id)
	return {"ok": valid.ok, "files": files, "manifest": manifest}

func _write_json(path: String, value: Variant) -> Dictionary:
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "cannot open " + temp}
	file.store_string(JSON.stringify(value, "\t"))
	file.flush()
	file.close()
	if not _replace_file(path, temp):
		return {"ok": false, "error": "cannot atomically replace " + path}
	return {"ok": true, "bytes": FileAccess.get_file_as_bytes(path).size(), "sha256": _sha256(path)}

func _atomic_write_pointer(path: String, value: Dictionary) -> Dictionary:
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "cannot open pointer temp"}
	file.store_string(JSON.stringify(value, "\t"))
	file.flush()
	file.close()
	if not _native_available():
		return {"ok": false, "error": "native atomic_replace_file is required for active_pointer.json"}
	if not native_adapter.atomic_replace_file(path, temp):
		return {"ok": false, "error": "native atomic replace failed"}
	return {"ok": true}

func _replace_file(path: String, temp: String) -> bool:
	if not _native_available():
		return false
	return bool(native_adapter.atomic_replace_file(path, temp))

func _native_available() -> bool:
	return native_adapter != null and native_adapter.has_method("atomic_replace_file")

func _valid_home_id(home_id: String) -> bool:
	var regex := RegEx.new()
	regex.compile(HOME_ID_PATTERN)
	return regex.search(home_id) != null

func _valid_slot_manifest(manifest: Dictionary) -> bool:
	return int(manifest.get("tx_id", -1)) >= 0 and manifest.get("files", {}) is Dictionary

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

func _sha256(path: String) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(FileAccess.get_file_as_bytes(path))
	return context.finish().hex_encode()

func _room_count(home: Dictionary) -> int:
	var count := 0
	for floor in home.get("floors", []):
		count += floor.get("rooms", []).size()
	return count

func _mark_phase(phase: String) -> void:
	if fault_marker_path.is_empty():
		return
	var file := FileAccess.open(fault_marker_path, FileAccess.WRITE)
	if file != null:
		file.store_string(phase)
		file.flush()
		file.close()
	OS.delay_msec(30)
