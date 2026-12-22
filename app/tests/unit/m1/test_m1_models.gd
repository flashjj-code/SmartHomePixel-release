extends "res://addons/gut/gut_test.gd"

const CoordTransformScript = preload("res://core/schema/coord_transform.gd")
const HomeModelScript = preload("res://core/data/home_model.gd")
const SchemaValidatorScript = preload("res://core/schema/schema_validator.gd")
const SmartHomeEntitiesScript = preload("res://core/data/entities.gd")
const TestSupportScript = preload("res://tests/support/test_support.gd")

func test_cm_projection_is_deterministic() -> void:
	TestSupportScript.reset_user_path("m1_projection")
	var a = CoordTransformScript.cm_to_world_px(100, 200, 280)
	var b = CoordTransformScript.cm_to_world_px(100, 200, 280)
	assert_eq(a, b)

func test_home_has_fixture_and_binding_layers() -> void:
	TestSupportScript.reset_user_path("m1_model_layers")
	var home: Dictionary = HomeModelScript.create("home_a")
	home.light_fixtures.append({"fixture_id": "fix_1", "room_id": "room_1", "position_cm": {"x": 1, "y": 2, "z": 3}})
	home.devices.append({"device_key": "did:1.s1", "home_id": "home_a", "room_id": "room_1", "fixture_id": "fix_1", "bound_fixture_ids": []})
	var result: Dictionary = SchemaValidatorScript.validate_home(home)
	assert_true(result.ok, str(result.errors))

func test_pixel_coordinates_are_rejected() -> void:
	TestSupportScript.reset_user_path("m1_pixels")
	var home: Dictionary = HomeModelScript.create("home_a")
	home.floors.append({"rooms": [{"room_id": "r", "polygon_cm": [[0, 0], [100, 0]], "clip_polygon_px": []}]})
	assert_false(SchemaValidatorScript.validate_home(home).ok)

func test_home_id_and_active_slot_inputs_are_restricted() -> void:
	TestSupportScript.reset_user_path("m1_id_validation")
	var invalid: Dictionary = HomeModelScript.create("home/evil")
	assert_false(SchemaValidatorScript.validate_home(invalid).ok)
	assert_eq(SmartHomeEntitiesScript.room("r", "房间", [[0, 0]], "floor_1").room_mask_id, -1)
