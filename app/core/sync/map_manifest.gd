extends RefCounted
class_name MapManifest

static func create(root: String, files: Array[String]) -> Dictionary:
	var entries: Array[Dictionary] = []
	for rel in files:
		var path := root.path_join(rel)
		var data: PackedByteArray = FileAccess.get_file_as_bytes(path)
		entries.append({"path": rel, "bytes": data.size(), "sha256": _sha(data).hex_encode()})
	return {"version": 1, "files": entries}

static func verify(root: String, manifest: Dictionary) -> bool:
	var expected := {}
	for item in manifest.get("files", []):
		var rel := String(item.get("path", ""))
		if rel.is_empty() or rel.begins_with("/") or rel.contains("..") or expected.has(rel): return false
		expected[rel] = true
		var path := root.path_join(rel)
		if not FileAccess.file_exists(path): return false
		var data := FileAccess.get_file_as_bytes(path)
		if data.size() != int(item.get("bytes", -1)) or _sha(data).hex_encode() != String(item.get("sha256", "")): return false
	var found := _files(root)
	return found.size() == expected.size() and found.all(func(p): return expected.has(p))

static func _sha(data: PackedByteArray) -> PackedByteArray:
	if data.is_empty():
		return PackedByteArray([227,176,196,66,152,252,28,20,154,251,244,200,153,111,185,36,39,174,65,228,100,155,147,76,164,149,153,27,120,82,184,85])
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	return h.finish()

static func _files(root: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(root)
	if dir == null: return out
	for name in dir.get_files():
		if name != "manifest.json": out.append(name)
	for name in dir.get_directories():
		for child in _files(root.path_join(name)): out.append(name.path_join(child))
	return out
