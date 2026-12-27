extends RefCounted
class_name LanSyncServer
const Manifest = preload("res://core/sync/map_manifest.gd")

const SERVICE_TYPE := "_smarthome._tcp"
const PROTOCOL := "https-tls"
var homes: Dictionary = {}
var used_tokens: Dictionary = {}

func configure_home(home_id: String, version: int, directory: String) -> void:
	homes[home_id] = {"version": version, "directory": directory}

func bonjour_txt(pc_id: String, cert_fp: String) -> Dictionary:
	var versions := []
	for id in homes: versions.append("%s:%s" % [id, homes[id].version])
	return {"v": "1", "pc_id": pc_id, "cert_fp": cert_fp.substr(0, 32), "proto": PROTOCOL, "homes_ver": ",".join(versions)}

func versions(home_id: String) -> Array:
	var root: String = homes.get(home_id, {}).get("directory", "")
	var out := []
	if root.is_empty(): return out
	var dir := DirAccess.open(root)
	if dir:
		for n in dir.get_directories():
			if n.begins_with("v") and n.substr(1).is_valid_int(): out.append(int(n.substr(1)))
	out.sort()
	return out

func changed_files(home_id: String, version: int, known: Dictionary) -> Array:
	if not homes.has(home_id): return []
	var root: String = homes[home_id].directory.path_join("v%d" % version)
	var manifest := Manifest.create(root, Manifest._files(root))
	var out := []
	for item in manifest.files:
		if known.get(item.path, "") != item.sha256: out.append(item)
	return out

func accept_capture(home_id: String, capture_id: String, files: Dictionary) -> bool:
	if not homes.has(home_id) or not _safe_component(capture_id): return false
	var captures: String = ProjectSettings.globalize_path(String(homes[home_id].directory).path_join("captures").simplify_path())
	var root: String = captures.path_join(capture_id + ".tmp").simplify_path()
	if not root.begins_with(captures + "/"): return false
	_remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root)
	for name in files:
		if not _safe_component(String(name)) and not (String(name).get_extension() in ["json","jpg","png","ply","mp4"] and _safe_component(String(name).get_basename())):
			_remove_tree(root)
			return false
		var f := FileAccess.open(root.path_join(String(name)), FileAccess.WRITE)
		if f == null:
			_remove_tree(root)
			return false
		f.store_buffer(files[name])
		f.flush()
		if f.get_error() != OK:
			f.close()
			_remove_tree(root)
			return false
		f.close()
	var final_path := root.trim_suffix(".tmp")
	var previous := final_path + ".prev"
	if DirAccess.dir_exists_absolute(previous) and not DirAccess.dir_exists_absolute(final_path):
		if DirAccess.rename_absolute(previous, final_path) != OK:
			return false
	_remove_tree(previous)
	if DirAccess.dir_exists_absolute(final_path) and DirAccess.rename_absolute(final_path, previous) != OK:
		return false
	if DirAccess.rename_absolute(root, final_path) != OK:
		if DirAccess.dir_exists_absolute(previous):
			DirAccess.rename_absolute(previous, final_path)
		return false
	_remove_tree(previous)
	return true

static func _safe_component(value: String) -> bool:
	if value.length() < 1 or value.length() > 64:
		return false
	var pattern := RegEx.new()
	pattern.compile("^[A-Za-z0-9_-]+$")
	return pattern.search(value) != null

static func _remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null: return
	for f in d.get_files(): DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories(): _remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)

func accept_token(token: String) -> bool:
	if token.is_empty() or used_tokens.has(token): return false
	used_tokens[token] = true
	return true
