extends "res://addons/gut/gut_test.gd"

const State = preload("res://core/state/capture_session_state.gd")
const ROOT = "user://m5-state-test"

func test_room_progress_survives_restart_and_retake():
	var home := "home-" + Crypto.new().generate_random_bytes(8).hex_encode()
	var rooms := {"living": "客厅", "bed": "卧室"}
	var state: Variant = State.new()
	assert_true(state.has_method("open"), "capture progress must support opening a persisted queue")
	if not state.has_method("open"):
		return
	assert_true(state.open(ROOT, home, rooms))
	assert_true(state.start_room("living"))
	assert_false(state.start_export())
	state.update_scan(4, 1, true)
	assert_true(state.start_export())
	assert_true(state.begin_upload("capture-1", {"walls": []}))
	assert_true(state.upload_succeeded())
	assert_true(state.confirm_room())
	assert_true(state.start_room("bed"))

	var reopened: Variant = State.new()
	assert_true(reopened.open(ROOT, home, rooms))
	assert_eq(reopened.completed_count(), 1)
	assert_eq(reopened.room_status("bed"), "中断续拍")
	assert_true(reopened.start_room("living"), "a finished room can be retaken")
	assert_eq(reopened.room_status("living"), "已拍好", "retake keeps the old result")
	reopened.interrupt()
	assert_true(reopened.start_room("bed"))
	reopened.update_scan(4, 1, true)
	assert_true(reopened.start_export())
	assert_true(reopened.begin_upload("capture-2", {"walls": []}))
	assert_true(reopened.upload_succeeded())
	assert_true(reopened.start_room("bed"))
	assert_false(reopened.start_export())
	reopened.update_scan(4, 1, true)
	assert_true(reopened.start_export())
	assert_true(reopened.begin_upload("capture-3", {"walls": []}))
	assert_true(reopened.upload_succeeded())
	assert_true(reopened.confirm_room())
	assert_true(reopened.all_done())
