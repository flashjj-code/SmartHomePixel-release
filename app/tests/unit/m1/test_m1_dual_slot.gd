extends "res://addons/gut/gut_test.gd"

const DualSlotStoreScript = preload("res://core/storage/dual_slot_store.gd")
const HomeModelScript = preload("res://core/data/home_model.gd")
const TestAtomicAdapterScript = preload("res://tests/support/test_atomic_adapter.gd")
const TestSupportScript = preload("res://tests/support/test_support.gd")

func _read_json(path: String) -> Dictionary:
	var value = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}

func _write_json(path: String, value: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(value, "\t"))
	file.flush()

func test_dual_slot_isolated_by_home_id() -> void:
	var root := TestSupportScript.reset_user_path("m1_dual_slot_test")
	var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
	var a: Dictionary = HomeModelScript.create("home_a")
	var b: Dictionary = HomeModelScript.create("home_b")
	assert_true(store.save_snapshot(a).ok)
	assert_true(store.save_snapshot(b).ok)
	assert_eq(store.load_home("home_a").home.home_id, "home_a")
	assert_eq(store.load_home("home_b").home.home_id, "home_b")

func test_restart_preserves_undo_and_placement_memory() -> void:
	var root := TestSupportScript.reset_user_path("m1_restart_test")
	var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
	var home: Dictionary = HomeModelScript.create("home_restart")
	home.undo_stack = {"past": [{"kind": "edit"}], "future": [], "barriers": []}
	home["placement_memory"]["entries"] = {"did:1.s1": {"position_cm": {"x": 10, "y": 20, "z": 0}}}
	assert_true(store.save_snapshot(home).ok)
	var loaded := store.load_home("home_restart")
	assert_eq(loaded.home.undo_stack.past.size(), 1)
	assert_true(loaded.home.placement_memory.entries.has("did:1.s1"))

func test_save_without_native_adapter_is_rejected() -> void:
	var root := TestSupportScript.reset_user_path("m1_no_native")
	var store = DualSlotStoreScript.new(root)
	var result: Dictionary = store.save_snapshot(HomeModelScript.create("home_no_native"))
	assert_false(result.ok)
	assert_true(String(result.error).contains("native atomic_replace_file"))

func test_corrupt_active_slot_falls_back_and_repairs_pointer() -> void:
	var root := TestSupportScript.reset_user_path("m1_corrupt_active")
	var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
	var home: Dictionary = HomeModelScript.create("home_corrupt")
	assert_true(store.save_snapshot(home).ok)
	home["map_version"] = 1
	assert_true(store.save_snapshot(home).ok)
	var workspace := root.path_join("workspace").path_join("homes").path_join("home_corrupt")
	var corrupt := FileAccess.open(workspace.path_join("slot_B").path_join("house.json"), FileAccess.WRITE)
	corrupt.store_string("{half")
	corrupt.flush()
	var loaded: Dictionary = store.load_home("home_corrupt")
	assert_true(loaded.ok)
	assert_eq(loaded.active_slot, "slot_A")
	assert_true(loaded.pointer_repaired)
	assert_eq(loaded.home.map_version, 0)
	assert_eq(_read_json(workspace.path_join("active_pointer.json")).active_slot, "slot_A")

func test_missing_pointer_chooses_highest_manifest_tx() -> void:
	var root := TestSupportScript.reset_user_path("m1_missing_pointer")
	var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
	var home: Dictionary = HomeModelScript.create("home_missing_pointer")
	assert_true(store.save_snapshot(home).ok)
	home["map_version"] = 1
	assert_true(store.save_snapshot(home).ok)
	var pointer_path := root.path_join("workspace").path_join("homes").path_join("home_missing_pointer").path_join("active_pointer.json")
	DirAccess.remove_absolute(pointer_path)
	var loaded: Dictionary = store.load_home("home_missing_pointer")
	assert_true(loaded.ok)
	assert_eq(loaded.active_slot, "slot_B")
	assert_eq(loaded.home.map_version, 1)
	assert_true(loaded.pointer_repaired)

func test_pointer_tx_mismatch_and_invalid_slot_choose_healthy_maximum() -> void:
	var root := TestSupportScript.reset_user_path("m1_pointer_tx")
	var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
	var home: Dictionary = HomeModelScript.create("home_pointer_tx")
	assert_true(store.save_snapshot(home).ok)
	home["map_version"] = 1
	assert_true(store.save_snapshot(home).ok)
	var pointer_path := root.path_join("workspace").path_join("homes").path_join("home_pointer_tx").path_join("active_pointer.json")
	_write_json(pointer_path, {"active_slot": "slot_C", "tx_id": 999})
	var loaded: Dictionary = store.load_home("home_pointer_tx")
	assert_true(loaded.ok)
	assert_eq(loaded.active_slot, "slot_B")
	assert_eq(loaded.home.map_version, 1)
	assert_true(loaded.pointer_repaired)

func test_map_version_never_decreases() -> void:
	var root := TestSupportScript.reset_user_path("m1_map_version")
	var store = DualSlotStoreScript.new(root, TestAtomicAdapterScript.new())
	var home: Dictionary = HomeModelScript.create("home_version")
	home["map_version"] = 3
	assert_true(store.save_snapshot(home).ok)
	home["map_version"] = 2
	var result: Dictionary = store.save_snapshot(home)
	assert_false(result.ok)
	assert_true(String(result.error).contains("monotonic"))
