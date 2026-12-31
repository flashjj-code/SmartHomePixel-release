extends RefCounted

# Simulator-only supported RoomPlan bridge for UI tests (no LiDAR on simulator).

signal scan_stage_changed(room, code, walls, openings, closed)
signal scan_interrupted(room, code)
signal room_exported(room, json_path, mp4_path)
signal capability_changed(code)

func check_capability() -> Dictionary:
	return {"supported": true, "code": 0}

func start_room_scan(_home: String, id: String, _share: bool) -> int:
	scan_stage_changed.emit(id, 3, 4, 1, true)
	return 0

func pause_and_abort_room() -> int:
	return 0

func finish_room_scan() -> Dictionary:
	return {"code": 0}

func build_merged_structure(_ids: Array) -> Dictionary:
	return {"code": 1004}
