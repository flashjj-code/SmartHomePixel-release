extends RefCounted

const STAGE := Color("#161b27")
const SURFACE := Color("#f7efe0")
const SUNKEN := Color("#d9ccb6")
const INK := Color("#3a281b")
const SECONDARY := Color("#6b5240")
const LINE := Color("#5a3d27")
const ACCENT := Color("#a5621d")
const ON_ACCENT := Color("#fff8ec")
const FOCUS := Color("#4da3ff")
const EDGE := 12

static func skin() -> Theme:
	var result := Theme.new()
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Segoe UI", "PingFang SC", "Microsoft YaHei"])
	result.default_font = font
	result.default_font_size = 14
	result.set_constant("separation", "VBoxContainer", 8)
	result.set_constant("separation", "HBoxContainer", 8)
	result.set_color("font_color", "Label", INK)
	result.set_color("font_color", "Button", INK)
	result.set_color("font_hover_color", "Button", INK)
	result.set_color("font_pressed_color", "Button", INK)
	result.set_color("font_disabled_color", "Button", Color(INK, 0.45))
	result.set_stylebox("panel", "PanelContainer", box(SURFACE, 6, 12, true))
	result.set_stylebox("normal", "Button", box(SURFACE, 4, 8))
	result.set_stylebox("hover", "Button", box(SUNKEN, 4, 8))
	result.set_stylebox("pressed", "Button", box(SUNKEN, 4, 8))
	result.set_stylebox("disabled", "Button", box(SUNKEN, 4, 8))
	var focus := box(Color.TRANSPARENT, 4, 8)
	focus.border_color = FOCUS
	result.set_stylebox("focus", "Button", focus)
	result.set_type_variation("PrimaryButton", "Button")
	result.set_color("font_color", "PrimaryButton", ON_ACCENT)
	result.set_color("font_hover_color", "PrimaryButton", ON_ACCENT)
	result.set_color("font_pressed_color", "PrimaryButton", ON_ACCENT)
	for mode in ["normal", "hover", "pressed"]:
		result.set_stylebox(mode, "PrimaryButton", box(ACCENT, 4, 8))
	return result

static func box(color: Color, radius: int, padding: int, shadow := false) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = LINE
	style.set_border_width_all(2)
	style.set_corner_radius_all(radius)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		style.set_content_margin(side, padding)
	if shadow:
		style.shadow_color = Color(INK, 0.45)
		style.shadow_size = 3
		style.shadow_offset = Vector2(0, 3)
	return style
