extends RefCounted
class_name DeviceIdentity

static func parse(mijia_did: String) -> Dictionary:
	var value := mijia_did.strip_edges()
	if value.begins_with("did:"):
		value = value.substr(4)
	var parent := value
	var sub_index = null
	var marker := value.rfind(".s")
	if marker >= 0 and marker + 2 < value.length():
		var suffix := value.substr(marker + 2)
		if suffix.is_valid_int():
			sub_index = int(suffix)
			parent = value.substr(0, marker)
	return {"mijia_did": value, "device_key": "did:" + value, "parent_did": "did:" + parent, "sub_index": sub_index}
