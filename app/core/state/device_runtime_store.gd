extends RefCounted
class_name DeviceRuntimeStore

var _states: Dictionary = {}

func set_state(device_key: String, state: Dictionary) -> void:
	_states[device_key] = state.duplicate(true)

func get_state(device_key: String) -> Dictionary:
	return _states.get(device_key, {}).duplicate(true)

func clear() -> void:
	_states.clear()
