extends RefCounted
class_name MapReceiver
const Manifest = preload("res://core/sync/map_manifest.gd")

static func recover(root: String, home_id: String) -> String:
	var display_root := root
	root = ProjectSettings.globalize_path(root)
	var base := root.path_join("synced_maps")
	var staging := base.path_join("staging")
	var active := base.path_join("active").path_join(home_id)
	var previous := base.path_join("previous_good").path_join(home_id)
	if DirAccess.dir_exists_absolute(staging): _remove(staging)
	if DirAccess.dir_exists_absolute(active) and Manifest.verify(active, _manifest(active)):
		return display_root.path_join("synced_maps/active").path_join(home_id)
	if DirAccess.dir_exists_absolute(previous) and Manifest.verify(previous, _manifest(previous)):
		return display_root.path_join("synced_maps/previous_good").path_join(home_id)
	return ""

static func apply(root: String, home_id: String, source: String, manifest: Dictionary) -> bool:
	root = ProjectSettings.globalize_path(root)
	source = ProjectSettings.globalize_path(source)
	if not DirAccess.dir_exists_absolute(source) or not Manifest.verify(source, manifest): return false
	var manifest_file := FileAccess.open(source.path_join("manifest.json"), FileAccess.WRITE)
	if manifest_file == null: return false
	manifest_file.store_string(JSON.stringify(manifest))
	manifest_file.close()
	var base := root.path_join("synced_maps")
	var active := base.path_join("active").path_join(home_id)
	var previous := base.path_join("previous_good").path_join(home_id)
	var backup := base.path_join(".m25-previous-backup-%s" % home_id)
	_remove(backup)
	DirAccess.make_dir_recursive_absolute(active.get_base_dir())
	DirAccess.make_dir_recursive_absolute(previous.get_base_dir())
	_remove(previous)
	if DirAccess.dir_exists_absolute(active) and DirAccess.rename_absolute(active, previous) != OK: return false
	if DirAccess.rename_absolute(source, active) != OK:
		_remove(active)
		if DirAccess.dir_exists_absolute(previous): DirAccess.rename_absolute(previous, active)
		if DirAccess.dir_exists_absolute(backup): DirAccess.rename_absolute(backup, previous)
		return false
	_remove(backup)
	return true

static func _manifest(root: String) -> Dictionary:
	var path := root.path_join("manifest.json")
	if not FileAccess.file_exists(path): return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}

static func _remove(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null: return
	for f in d.get_files(): DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories(): _remove(path.path_join(sub))
	DirAccess.remove_absolute(path)
