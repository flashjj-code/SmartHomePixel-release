extends RefCounted
class_name CapturePackageSchema

const VERSION := 1
const CHUNK_BYTES := 512 * 1024
const MAX_WIRE_BYTES := 64 * 1024 * 1024
const ROOM_JSON := "room.json"
const ROOM_VIDEO := "room.mp4"

static func single_room(room_id: String, cm_json: PackedByteArray, video: PackedByteArray) -> Dictionary:
	var files := {ROOM_JSON: cm_json, ROOM_VIDEO: video}
	var outline := preview(files)
	if outline.is_empty() or outline.room_id != room_id:
		return {}
	if video.size() < 12 or video.slice(4, 8).get_string_from_ascii() != "ftyp":
		return {}
	var manifest := {"version": VERSION, "files": []}
	for name in files:
		var data: PackedByteArray = files[name]
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(data)
		manifest.files.append({"path": name, "bytes": data.size(), "sha256": hash.finish().hex_encode()})
	return {"manifest": manifest, "files": files}

static func preview(files: Dictionary) -> Dictionary:
	if not files.has(ROOM_JSON):
		return {}
	var data: PackedByteArray = files[ROOM_JSON]
	var shape: Variant = JSON.parse_string(data.get_string_from_utf8())
	if not shape is Dictionary or shape.get("unit") != "cm" or not shape.get("room_id") is String:
		return {}
	var walls: Variant = shape.get("walls")
	if not walls is Array or walls.is_empty():
		return {}
	var lines := []
	for wall in walls:
		if not wall is Dictionary or not _point(wall.get("a")) or not _point(wall.get("b")):
			return {}
		lines.append([int(wall.a[0]), int(wall.a[1]), int(wall.b[0]), int(wall.b[1])])
	return {"room_id": shape.room_id, "walls": lines}

static func _point(point: Variant) -> bool:
	if not point is Array or point.size() != 2:
		return false
	for value in point:
		if not (value is int or value is float) or absf(value) > 10000000 or value != floorf(value):
			return false
	return true

static func validate(manifest: Dictionary, files: Dictionary) -> bool:
	if int(manifest.get("version", -1)) != VERSION: return false
	var expected := {}
	for item in manifest.get("files", []):
		if not item is Dictionary: return false
		var name := String(item.get("path", ""))
		if name.is_empty() or name.contains("..") or name.contains("/") or expected.has(name): return false
		if not files.has(name): return false
		var data: PackedByteArray = files[name]
		if data.size() != int(item.get("bytes", -1)): return false
		var h := HashingContext.new(); h.start(HashingContext.HASH_SHA256); h.update(data)
		if h.finish().hex_encode() != String(item.get("sha256", "")): return false
		expected[name] = true
	return expected.size() == files.size()
