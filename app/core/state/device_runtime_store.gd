extends RefCounted
class_name DeviceRuntimeStore

var _states: Dictionary = {}

func set_state(device_key: String, state: Dictionary) -> void:
	_states[device_key] = state.duplicate(true)

func get_state(device_key: String) -> Dictionary:
	return _states.get(device_key, {}).duplicate(true)

func clear() -> void:
	_states.clear()
	revisions.clear()

# Request versions are scoped to one home and never serialized.
var revisions = {}
var sequence = 0

func next_revision(slot):
	sequence += 1
	revisions[slot] = sequence
	return sequence

func revision(slot):
	return revisions.get(slot,0)
