extends RefCounted

# Simulator-only keychain substitute used by restore acceptance modes (unsigned
# simulator app cannot access the real Keychain). Persists across launches in user://.

const PATH := "user://smoke_keychain.json"
var data := {}

func _init() -> void:
	if FileAccess.file_exists(PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if parsed is Dictionary:
			data = parsed

func _persist() -> void:
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data))
		file.flush()
		file.close()

func set_secret(_service: String, account: String, value: String) -> int:
	data[account] = value
	_persist()
	return 0

func get_secret(_service: String, account: String) -> Dictionary:
	return {"ok": data.has(account), "value": str(data.get(account, "")), "err_code": 0 if data.has(account) else 2001}

func delete_secret(_service: String, account: String) -> int:
	data.erase(account)
	_persist()
	return 0
