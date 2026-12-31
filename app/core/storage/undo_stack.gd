extends RefCounted
class_name UndoStack

const MAX_DEPTH := 100
const UNDO_BARRIER := "UNDO_BARRIER"
const MERGE_WINDOW_MS := 500
const ENTITY_TYPES := ["furniture", "wall", "room", "opening", "fixture", "device"]
var past: Array = []
var future: Array = []
var barriers: Array = []
var _last_merge_session := ""
var _last_merge_timestamp := -1
var _last_was_undo := false

func record(patch: Dictionary, merge_key: String = "", gesture_session_id: String = "", timestamp: int = -1) -> void:
	if patch.get("kind", "") == "placement_confirmation":
		return
	var item := patch.duplicate(true)
	var now := Time.get_ticks_msec() if timestamp < 0 else timestamp
	var can_merge := not merge_key.is_empty() and not past.is_empty() and future.is_empty() and not _last_was_undo and String(past.back().get("kind", "")) != UNDO_BARRIER and String(past.back().get("merge_key", "")) == merge_key and _last_merge_session == gesture_session_id and now - _last_merge_timestamp <= MERGE_WINDOW_MS
	if can_merge:
		_merge_entity_patches(past[past.size() - 1], item.get("entity_patches", []))
		past[past.size() - 1]["timestamp"] = now
	else:
		item["merge_key"] = merge_key
		item["gesture_session_id"] = gesture_session_id
		item["timestamp"] = now
		past.append(item)
	if past.size() > MAX_DEPTH:
		past.pop_front()
	future.clear()
	_last_merge_session = gesture_session_id
	_last_merge_timestamp = now
	_last_was_undo = false

func _merge_entity_patches(existing: Dictionary, incoming: Array) -> void:
	var merged: Array = existing.get("entity_patches", []).duplicate(true)
	for change in incoming:
		var found := false
		for previous in merged:
			if String(previous.get("entity_type", "")) == String(change.get("entity_type", "")) and String(previous.get("entity_id", "")) == String(change.get("entity_id", "")):
				previous["after"] = change.get("after")
				found = true
				break
		if not found:
			merged.append(change.duplicate(true))
	existing["entity_patches"] = merged

func undo(current: Dictionary, valid_device_keys: Dictionary = {}, valid_fixture_ids: Dictionary = {}, validate_device_refs: bool = false, validate_fixture_refs: bool = false) -> Dictionary:
	if past.is_empty():
		return {"state": current, "changed": false, "skipped": false}
	var item: Dictionary = past.back()
	if not _is_above_latest_barrier(item):
		return {"state": current, "changed": false, "blocked": true, "skipped": false}
	if not item.has("entity_patches"):
		return {"state": current, "changed": false, "skipped": true, "error": "entity_patches_required"}
	past.pop_back()
	var result := _apply_entity_patches(current, item.entity_patches, true, valid_device_keys, valid_fixture_ids, validate_device_refs, validate_fixture_refs)
	item["skipped"] = result.skipped
	future.push_back(item)
	_last_was_undo = true
	return {"state": result.state, "changed": true, "skipped": result.skipped}

func redo(current: Dictionary, valid_device_keys: Dictionary = {}, valid_fixture_ids: Dictionary = {}, validate_device_refs: bool = false, validate_fixture_refs: bool = false) -> Dictionary:
	if future.is_empty():
		return {"state": current, "changed": false, "skipped": false}
	var item: Dictionary = future.back()
	if not item.has("entity_patches"):
		return {"state": current, "changed": false, "skipped": true, "error": "entity_patches_required"}
	future.pop_back()
	var result := _apply_entity_patches(current, item.entity_patches, false, valid_device_keys, valid_fixture_ids, validate_device_refs, validate_fixture_refs)
	past.push_back(item)
	_last_was_undo = false
	return {"state": result.state, "changed": true, "skipped": result.skipped}

func push_barrier(transaction_id: String, reason: String, timestamp: String = "") -> void:
	var barrier := {"kind": UNDO_BARRIER, "transaction_id": transaction_id, "reason": reason, "timestamp": timestamp if not timestamp.is_empty() else Time.get_datetime_string_from_system(true)}
	barriers.append(barrier)
	past.append(barrier)
	future.clear()
	_last_was_undo = false

func record_cloud_reconciliation(transaction_id: String, reason: String = "cloud reconciliation") -> void:
	push_barrier(transaction_id, reason)

func to_dict() -> Dictionary:
	return {"past": past.duplicate(true), "future": future.duplicate(true), "barriers": barriers.duplicate(true)}

func from_dict(value: Dictionary) -> void:
	past = value.get("past", []).duplicate(true)
	future = value.get("future", []).duplicate(true)
	barriers = value.get("barriers", []).duplicate(true)
	_last_was_undo = false

func _is_above_latest_barrier(item: Dictionary) -> bool:
	if item.get("kind", "") == UNDO_BARRIER:
		return false
	if barriers.is_empty():
		return true
	var barrier: Dictionary = barriers.back()
	var barrier_index := past.find(barrier)
	return past.find(item) > barrier_index

func _apply_entity_patches(current: Dictionary, changes: Array, use_before: bool, valid_device_keys: Dictionary, valid_fixture_ids: Dictionary, validate_device_refs: bool, validate_fixture_refs: bool) -> Dictionary:
	var result := current.duplicate(true)
	var skipped := false
	var ghost_device_ids: Array[String] = []
	var ghost_fixture_ids: Array[String] = []
	for change in changes:
		var entity_type := String(change.get("entity_type", ""))
		var entity_id := String(change.get("entity_id", ""))
		if not ENTITY_TYPES.has(entity_type) or entity_id.is_empty():
			skipped = true
			continue
		if entity_type == "device" and validate_device_refs and (valid_device_keys.is_empty() or not valid_device_keys.has(entity_id)):
			ghost_device_ids.append(entity_id)
			skipped = true
			continue
		if entity_type == "fixture" and validate_fixture_refs and (valid_fixture_ids.is_empty() or not valid_fixture_ids.has(entity_id)):
			ghost_fixture_ids.append(entity_id)
			skipped = true
			continue
		var desired = change.get("before" if use_before else "after", null)
		if not _apply_entity(result, entity_type, entity_id, desired):
			skipped = true
	# Collect all invalid entities before deleting so iteration cannot skip adjacent ghosts.
	if validate_device_refs:
		for device in result.get("devices", []):
			var device_key := String(device.get("device_key", ""))
			if valid_device_keys.is_empty() or not valid_device_keys.has(device_key):
				ghost_device_ids.append(device_key)
				skipped = true
		for device_key in ghost_device_ids:
			_remove_entity(result, "device", device_key)
		_filter_bound_fixture_ids(result, valid_fixture_ids, validate_fixture_refs)
	if validate_fixture_refs:
		for fixture in result.get("light_fixtures", []):
			var fixture_id := String(fixture.get("fixture_id", ""))
			if valid_fixture_ids.is_empty() or not valid_fixture_ids.has(fixture_id):
				ghost_fixture_ids.append(fixture_id)
				skipped = true
		for fixture_id in ghost_fixture_ids:
			_remove_entity(result, "fixture", fixture_id)
	return {"state": result, "skipped": skipped or not ghost_device_ids.is_empty() or not ghost_fixture_ids.is_empty()}

func _apply_entity(result: Dictionary, entity_type: String, entity_id: String, desired: Variant) -> bool:
	var collection_name := _collection_name(entity_type)
	if collection_name.is_empty():
		return false
	if entity_type in ["furniture", "fixture", "device"]:
		return _set_in_array(result, collection_name, _entity_key(entity_type), entity_id, desired)
	for floor in result.get("floors", []):
		if _set_in_array(floor, collection_name, _entity_key(entity_type), entity_id, desired):
			return true
	return false

func _remove_entity(result: Dictionary, entity_type: String, entity_id: String) -> void:
	var collection_name := _collection_name(entity_type)
	if collection_name.is_empty():
		return
	if entity_type in ["furniture", "fixture", "device"]:
		_set_in_array(result, collection_name, _entity_key(entity_type), entity_id, null)
		return
	for floor in result.get("floors", []):
		_set_in_array(floor, collection_name, _entity_key(entity_type), entity_id, null)

func _set_in_array(owner: Dictionary, collection_name: String, id_key: String, entity_id: String, desired: Variant) -> bool:
	var collection: Array = owner.get(collection_name, []).duplicate(true)
	var found_index := -1
	for index in collection.size():
		if String(collection[index].get(id_key, "")) == entity_id:
			found_index = index
			break
	if desired == null:
		if found_index >= 0:
			collection.remove_at(found_index)
			owner[collection_name] = collection
		return found_index >= 0
	if found_index >= 0:
		collection[found_index] = desired.duplicate(true)
	else:
		collection.append(desired.duplicate(true))
	owner[collection_name] = collection
	return true

func _filter_bound_fixture_ids(result: Dictionary, valid_fixture_ids: Dictionary, enabled: bool) -> void:
	if not enabled:
		return
	for device in result.get("devices", []):
		var filtered: Array = []
		var seen := {}
		for value in device.get("bound_fixture_ids", []):
			var fixture_id := String(value)
			if seen.has(fixture_id) or valid_fixture_ids.is_empty() or not valid_fixture_ids.has(fixture_id):
				continue
			seen[fixture_id] = true
			filtered.append(fixture_id)
		device["bound_fixture_ids"] = filtered

func _collection_name(entity_type: String) -> String:
	return {"furniture": "furniture", "wall": "walls", "room": "rooms", "opening": "openings", "fixture": "light_fixtures", "device": "devices"}.get(entity_type, "")

func _entity_key(entity_type: String) -> String:
	return {"furniture": "furn_id", "wall": "wall_id", "room": "room_id", "opening": "opening_id", "fixture": "fixture_id", "device": "device_key"}.get(entity_type, "")
