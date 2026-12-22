extends RefCounted

const Fonts = preload("res://ui/fonts.gd")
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
	result.default_font = Fonts.regular()
	result.default_font_size = 15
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
	var input_focus := box(SURFACE, 4, 10)
	input_focus.border_color = FOCUS
	result.set_stylebox("normal", "LineEdit", box(SURFACE, 4, 10))
	result.set_stylebox("focus", "LineEdit", input_focus)
	result.set_stylebox("read_only", "LineEdit", box(SUNKEN, 4, 10))
	result.set_color("font_color", "LineEdit", INK)
	result.set_color("font_placeholder_color", "LineEdit", SECONDARY)
	result.set_color("font_uneditable_color", "LineEdit", SECONDARY)
	result.set_color("caret_color", "LineEdit", INK)
	result.set_color("selection_color", "LineEdit", ACCENT)
	result.set_color("font_selected_color", "LineEdit", ON_ACCENT)
	var text_focus := box(SURFACE, 4, 10)
	text_focus.border_color = FOCUS
	result.set_stylebox("normal", "TextEdit", box(SURFACE, 4, 10))
	result.set_stylebox("focus", "TextEdit", text_focus)
	result.set_stylebox("read_only", "TextEdit", box(SUNKEN, 4, 10))
	result.set_color("font_color", "TextEdit", INK)
	result.set_color("font_placeholder_color", "TextEdit", SECONDARY)
	result.set_color("font_readonly_color", "TextEdit", SECONDARY)
	result.set_color("caret_color", "TextEdit", INK)
	result.set_color("selection_color", "TextEdit", ACCENT)
	result.set_color("font_selected_color", "TextEdit", ON_ACCENT)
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
