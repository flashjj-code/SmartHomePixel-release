extends "res://addons/gut/gut_test.gd"

const PlacementMemoryScript = preload("res://core/storage/placement_memory.gd")
const UndoStackScript = preload("res://core/storage/undo_stack.gd")
const DeviceIdentityScript = preload("res://core/data/device_identity.gd")
const HomeModelScript = preload("res://core/data/home_model.gd")
const SchemaValidatorScript = preload("res://core/schema/schema_validator.gd")
const SmartHomeEntitiesScript = preload("res://core/data/entities.gd")
const TestSupportScript = preload("res://tests/support/test_support.gd")

func test_placement_memory_keeps_subdevice_and_fixtures() -> void:
	TestSupportScript.reset_user_path("m1_memory")
	var memory = PlacementMemoryScript.new()
	memory.remember({"device_key": "did:412890112.s1", "mijia_did": "412890112.s1", "home_id": "home_a", "bound_fixture_ids": ["fix_1"]}, [{"fixture_id": "fix_1"}])
	var found := memory.find("412890112.s1")
	assert_eq(found.get("bound_fixture_ids", [])[0], "fix_1")
	assert_eq(found.get("fixture_snapshots", [])[0].fixture_id, "fix_1")
	assert_eq(found.get("device_key"), "did:412890112.s1")
	assert_eq(found.get("parent_did"), "did:412890112")
	assert_eq(found.get("sub_index"), 1)

func test_undo_merges_drag_and_clears_redo() -> void:
	TestSupportScript.reset_user_path("m1_undo_merge")
	var stack = UndoStackScript.new()
	stack.record({"entity_patches": [{"entity_type": "furniture", "entity_id": "f1", "before": {"furn_id": "f1", "origin_cm": {"x": 0}}, "after": {"furn_id": "f1", "origin_cm": {"x": 1}}}]}, "drag:furniture", "gesture-1", 1)
	stack.record({"entity_patches": [{"entity_type": "furniture", "entity_id": "f1", "before": {"furn_id": "f1", "origin_cm": {"x": 1}}, "after": {"furn_id": "f1", "origin_cm": {"x": 2}}}]}, "drag:furniture", "gesture-1", 2)
	assert_eq(stack.past.size(), 1)
	assert_eq(stack.past[0].entity_patches[0].before.origin_cm.x, 0)
	assert_eq(stack.past[0].entity_patches[0].after.origin_cm.x, 2)
	var current := {"furniture": [{"furn_id": "f1", "origin_cm": {"x": 2}}]}
	var undone := stack.undo(current)
	assert_eq(undone.state.furniture[0].origin_cm.x, 0)
	var redone := stack.redo(undone.state)
	assert_eq(redone.state.furniture[0].origin_cm.x, 2)
	stack.undo(redone.state)
	stack.record({"entity_patches": [{"entity_type": "furniture", "entity_id": "f1", "before": {"furn_id": "f1", "origin_cm": {"x": 0}}, "after": {"furn_id": "f1", "origin_cm": {"x": 3}}}]}, "new-edit")
	assert_eq(stack.future.size(), 0)

func test_placement_confirmation_does_not_enter_undo() -> void:
	TestSupportScript.reset_user_path("m1_placement_confirmation")
	var stack = UndoStackScript.new()
	stack.record({"kind": "placement_confirmation", "after": {}}, "placement")
	assert_eq(stack.past.size(), 0)

func test_barrier_blocks_older_patch() -> void:
	TestSupportScript.reset_user_path("m1_barrier")
	var stack = UndoStackScript.new()
	stack.record({"entity_patches": [{"entity_type": "device", "entity_id": "d", "before": null, "after": {"device_key": "d", "bound_fixture_ids": []}}]}, "device")
	stack.push_barrier("tx-1", "cloud reconciliation")
	var result := stack.undo({"devices": [{"device_key": "d"}]})
	assert_false(result.changed)

func test_invalid_patch_skips_all_ghost_devices_and_fixtures() -> void:
	TestSupportScript.reset_user_path("m1_ghost_skip")
	var stack = UndoStackScript.new()
	stack.record({"entity_patches": [{"entity_type": "device", "entity_id": "did:gone", "before": {"device_key": "did:gone", "bound_fixture_ids": []}, "after": null}, {"entity_type": "fixture", "entity_id": "fix_gone", "before": {"fixture_id": "fix_gone"}, "after": null}]}, "ghost")
	var result: Dictionary = stack.undo({"devices": [], "light_fixtures": []}, {}, {}, true, true)
	assert_true(result.skipped)
	assert_eq(result.state.devices.size(), 0)
	assert_eq(result.state.light_fixtures.size(), 0)

func test_barrier_survives_restart_and_blocks_undo() -> void:
	TestSupportScript.reset_user_path("m1_barrier_restart")
	var stack = UndoStackScript.new()
	stack.record({"entity_patches": [{"entity_type": "device", "entity_id": "did:gone", "before": null, "after": {"device_key": "did:gone", "bound_fixture_ids": []}}]}, "device")
	stack.record_cloud_reconciliation("tx-1")
	var persisted: Dictionary = stack.to_dict()
	var restored = UndoStackScript.new()
	restored.from_dict(persisted)
	assert_false(restored.undo({"devices": [{"device_key": "did:gone"}]}).changed)

func test_entity_undo_redo_round_trip_preserves_device_and_floor() -> void:
	TestSupportScript.reset_user_path("m1_entity_round_trip")
	var stack = UndoStackScript.new()
	var before := {"furniture": [{"furn_id": "f1", "origin_cm": {"x": 0}}], "devices": [{"device_key": "d1", "bound_fixture_ids": []}], "floors": [{"rooms": [{"room_id": "r1", "room_mask_id": 1}]}]}
	var after := {"furniture": [{"furn_id": "f1", "origin_cm": {"x": 50}}], "devices": [{"device_key": "d1", "bound_fixture_ids": []}], "floors": before.floors}
	stack.record({"entity_patches": [{"entity_type": "furniture", "entity_id": "f1", "before": before.furniture[0], "after": after.furniture[0]}]}, "drag:furniture", "round-trip", 10)
	var undone: Dictionary = stack.undo(after)
	assert_eq(undone.state.furniture[0].origin_cm.x, 0)
	assert_eq(undone.state.devices[0].device_key, "d1")
	assert_eq(undone.state.floors[0].rooms[0].room_id, "r1")
	var redone: Dictionary = stack.redo(undone.state)
	assert_eq(redone.state.furniture[0].origin_cm.x, 50)
	assert_eq(redone.state.devices[0].device_key, "d1")

func test_before_null_deletes_on_undo_and_after_restores_on_redo() -> void:
	TestSupportScript.reset_user_path("m1_before_null")
	var stack = UndoStackScript.new()
	var added := {"furn_id": "f1", "origin_cm": {"x": 10}}
	stack.record({"entity_patches": [{"entity_type": "furniture", "entity_id": "f1", "before": null, "after": added}]}, "add:furniture")
	var undone: Dictionary = stack.undo({"furniture": [added]})
	assert_eq(undone.state.furniture.size(), 0)
	var redone: Dictionary = stack.redo(undone.state)
	assert_eq(redone.state.furniture[0].furn_id, "f1")

func test_identity_parser_handles_parent_and_subdevice() -> void:
	TestSupportScript.reset_user_path("m1_identity")
	var parsed: Dictionary = DeviceIdentityScript.parse("did:412890112.s1")
	assert_eq(parsed.device_key, "did:412890112.s1")
	assert_eq(parsed.parent_did, "did:412890112")
	assert_eq(parsed.sub_index, 1)

func test_has_unpublished_user_edits_guards_auto_publish() -> void:
	TestSupportScript.reset_user_path("m1_publish_guard")
	var home: Dictionary = HomeModelScript.create("home_guard")
	home = HomeModelScript.mark_user_edit(home)
	var result: Dictionary = HomeModelScript.publish_if_allowed(home, true)
	assert_false(result.published)
	assert_eq(result.home.map_version, 0)

func test_fixture_refs_and_room_masks_are_unique() -> void:
	TestSupportScript.reset_user_path("m1_fixture_refs")
	var home: Dictionary = HomeModelScript.create("home_refs")
	home["floors"] = [{"rooms": [SmartHomeEntitiesScript.room("r1", "一", [[0, 0], [100, 0]], "floor_1", 7), SmartHomeEntitiesScript.room("r2", "二", [[100, 0], [200, 0]], "floor_1", 8)]}]
	home["light_fixtures"] = [SmartHomeEntitiesScript.light_fixture("fix_1", "r1", {"x": 1, "y": 1, "z": 0})]
	var device: Dictionary = SmartHomeEntitiesScript.device_binding("412890112.s1", "home_refs", "r1")
	device["bound_fixture_ids"] = ["fix_1"]
	home["devices"] = [device]
	assert_true(SchemaValidatorScript.validate_home(home).ok)
	device["bound_fixture_ids"] = ["fix_1", "fix_1"]
	assert_false(SchemaValidatorScript.validate_home(home).ok)
