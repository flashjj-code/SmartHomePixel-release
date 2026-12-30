extends RefCounted
class_name CaptureSessionState

const Server = preload("res://core/sync/lan_sync_server.gd")

enum Stage { ROOM_LIST, SCANNING, EXPORTING, UPLOADING, PREVIEW_CONFIRM, ALL_DONE }
var stage := Stage.ROOM_LIST
var home_id := ""
var room_id := ""
var capture_id := ""
var geometry := {}
var walls := 0
var openings := 0
var closed := false
var rooms := {}
var _checkpoint := ""
var _progress := {}

func open(root: String, home: String, roster: Dictionary) -> bool:
	if not Server._safe_component(home) or roster.is_empty():
		return false
	for id in roster:
		if not Server._safe_component(id) or not roster[id] is String or roster[id].strip_edges().is_empty():
			return false
	var directory := ProjectSettings.globalize_path(root.path_join(home))
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	var path := directory.path_join("progress.json")
	var progress := {}
	if FileAccess.file_exists(path):
		var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not saved is Dictionary:
			return false
		progress = saved
	_checkpoint = path
	_progress = progress
	home_id = home
	rooms = roster.duplicate()
	room_id = ""
	stage = Stage.ALL_DONE if all_done() else Stage.ROOM_LIST
	return true

func room_status(id: String) -> String:
	var record: Dictionary = _progress.get(id, {})
	if record.get("confirmed", false):
		return "已拍好"
	return "未拍" if record.is_empty() else "中断续拍"

# 成品轮廓没闭合就确认的房间仍算拍好，清单上单独标出。
func is_open(id: String) -> bool:
	return _progress.get(id, {}).get("open", false)

func completed_count() -> int:
	var count := 0
	for id in rooms:
		if room_status(id) == "已拍好":
			count += 1
	return count

func all_done() -> bool:
	return not rooms.is_empty() and completed_count() == rooms.size()

func completed_ids() -> Array:
	return rooms.keys().filter(func(id: String) -> bool: return room_status(id) == "已拍好")

func start_room(id: String) -> bool:
	if stage not in [Stage.ROOM_LIST, Stage.PREVIEW_CONFIRM] or not rooms.has(id):
		return false
	# 补拍时不动旧记录：新结果确认或上传成功前，上一次的结果一直有效。
	if room_status(id) != "已拍好" and not _save(id, {"confirmed": false}):
		return false
	room_id = id
	capture_id = ""
	geometry = {}
	update_scan(0, 0, false)
	stage = Stage.SCANNING
	return true

func interrupt() -> void:
	if stage in [Stage.SCANNING, Stage.EXPORTING, Stage.UPLOADING]:
		stage = Stage.ROOM_LIST

func update_scan(wall_count: int, opening_count: int, is_closed: bool) -> void:
	walls = wall_count
	openings = opening_count
	closed = is_closed

# 轮廓没闭合时，只有用户确认过且至少认出 2 面墙才能结束。
func start_export(confirmed_open := false) -> bool:
	if stage != Stage.SCANNING or not (closed or (confirmed_open and walls >= 2)):
		return false
	stage = Stage.EXPORTING
	return true

func begin_upload(id: String, preview: Dictionary) -> bool:
	if stage != Stage.EXPORTING or not Server._safe_component(id):
		return false
	capture_id = id
	geometry = preview
	stage = Stage.UPLOADING
	return true

func upload_succeeded(open_outline := false) -> bool:
	if stage != Stage.UPLOADING:
		return false
	# 补拍的结果一上传，电脑上就已经换掉了，手机记录要马上跟上。
	if room_status(room_id) == "已拍好" and not _save(room_id, {"confirmed": true, "capture_id": capture_id, "open": open_outline}):
		return false
	stage = Stage.PREVIEW_CONFIRM
	return true

func confirm_room(open_outline := false) -> bool:
	if stage != Stage.PREVIEW_CONFIRM or not _save(room_id, {"confirmed": true, "capture_id": capture_id, "open": open_outline}):
		return false
	stage = Stage.ALL_DONE if all_done() else Stage.ROOM_LIST
	return true

func _save(id: String, record: Dictionary) -> bool:
	var next := _progress.duplicate()
	next[id] = record
	var temporary := _checkpoint + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(next))
	file.flush()
	var result := file.get_error()
	file.close()
	if result != OK or DirAccess.rename_absolute(temporary, _checkpoint) != OK:
		return false
	_progress = next
	return true
