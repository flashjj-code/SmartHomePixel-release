extends SceneTree

const DualSlotStoreScript = preload("res://core/storage/dual_slot_store.gd")
const HomeModelScript = preload("res://core/data/home_model.gd")
const TestAtomicAdapterScript = preload("res://tests/support/test_atomic_adapter.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := _arg(args, "--mode", "load")
	var root := _arg(args, "--root", "")
	var home_id := _arg(args, "--home", "home_fault")
	var marker := _arg(args, "--marker", "")
	var outcome_path := _arg(args, "--outcome", "")
	if root.is_empty() or outcome_path.is_empty():
		push_error("fault driver requires --root and --outcome")
		quit(2)
		return
	var result: Dictionary
	if mode == "save":
		var tx := int(_arg(args, "--tx", "0"))
		var home: Dictionary = HomeModelScript.create(home_id)
		home["map_version"] = tx
		home["undo_stack"] = {"past": [{"kind": "edit", "tx": tx}], "future": [], "barriers": []}
		var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new(), marker)
		result = store.save_snapshot(home)
	else:
		var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
		result = store.load_home(home_id)
		if result.ok:
			result["loaded_map_version"] = result.home.get("map_version", -1)
			result["loaded_undo"] = result.home.get("undo_stack", {})
			var workspace := store.home_workspace(home_id)
			var pointer: Dictionary = _read_json(workspace.path_join("active_pointer.json"))
			var manifest: Dictionary = _read_json(workspace.path_join(String(result.active_slot)).path_join("slot_manifest.json"))
			result["pointer_active_slot"] = pointer.get("active_slot", "")
			result["pointer_tx_id"] = pointer.get("tx_id", -1)
			result["loaded_slot_manifest_tx_id"] = manifest.get("tx_id", -1)
	_write(outcome_path, result)
	quit(0 if result.get("ok", false) else 1)

func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	for index in args.size():
		if args[index] == name and index + 1 < args.size():
			return args[index + 1]
	return fallback

func _write(path: String, value: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(value, "\t"))
		file.flush()
		file.close()

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
