extends "res://addons/gut/gut_test.gd"

const Schema = preload("res://core/schema/capture_package_schema.gd")

func test_single_room_package_checks_cm_and_media():
	var schema: Variant = Schema.new()
	assert_true(schema.has_method("single_room"), "the frozen manifest needs a single-room producer")
	if not schema.has_method("single_room"):
		return
	var geometry := {"room_id": "living", "unit": "cm", "walls": [{"a": [0, 0], "b": [350, 0]}]}
	var video := PackedByteArray([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50])
	var package: Dictionary = schema.single_room("living", JSON.stringify(geometry).to_utf8_buffer(), video)
	assert_false(package.is_empty())
	if package.is_empty():
		return
	assert_true(Schema.validate(package.manifest, package.files))
	assert_eq(package.files["room.mp4"], video)
	assert_eq(schema.preview(package.files).walls, [[0, 0, 350, 0]])
	geometry.walls[0].b = [3.5, 0]
	assert_eq(schema.single_room("living", JSON.stringify(geometry).to_utf8_buffer(), video), {})
