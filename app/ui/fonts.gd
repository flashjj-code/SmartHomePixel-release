extends RefCounted

const PATH := "res://assets/fonts/NotoSansSC-Regular.otf"

static func regular() -> Font:
	var resource: Variant = load(PATH)
	if resource is Font:
		return resource
	push_error("Bundled font missing or not a Font resource: " + PATH)
	return ThemeDB.fallback_font
