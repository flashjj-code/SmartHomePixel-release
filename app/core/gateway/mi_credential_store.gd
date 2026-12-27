extends RefCounted
class_name MiCredentialStore
var values: Dictionary = {}
func save(fields: Dictionary) -> void: values = fields.duplicate(true)
func load() -> Dictionary: return values.duplicate(true)
func clear() -> void: values.clear()
