extends Theme

const Fonts = preload("res://ui/fonts.gd")

const COLORS = {
	"stage":["161b27","0d111c"],"surface":["f7efe0","2b211a"],"sunken":["d9ccb6","4a3b2f"],
	"ink":["3a281b","f3e4cc"],"sub":["6b5240","c2a785"],"line":["5a3d27","120c08"],
	"accent":["a5621d","f2b33d"],"contrast":["fff8ec","2b1d0e"],"knob":["fff8ec","fff8ec"],
	"step":["3a281b73","00000099"],"soft":["140c0447","00000073"],
	"scrim":["080a1073","04050a8c"],"focus":["4da3ff","4da3ff"]
}

func _init(night := false):
	for key in COLORS: set_color(key,"Wood",Color(COLORS[key][int(night)]))
	default_font = Fonts.regular()
	default_font_size = 14
	for i in 9: set_constant("sp%d"%(i+1),"Wood",2*i+2)
	var focus = box("surface",4,2)
	focus.draw_center = false
	focus.border_color = tone("focus")
	set_stylebox("focus","Button",focus)
	set_stylebox("slider","HSlider",box("sunken",2,0))
	set_stylebox("grabber_area","HSlider",box("accent",2,0))
	for key in ["grabber","grabber_highlight","grabber_disabled"]:
		var img := Image.create(12,16,false,Image.FORMAT_RGBA8)
		img.fill(tone("accent"))
		set_icon(key,"HSlider",ImageTexture.create_from_image(img))

func tone(key):
	return get_color(key,"Wood")

func bold_font() -> Font:
	var variation := FontVariation.new()
	variation.base_font = default_font
	variation.variation_embolden = 0.6
	return variation

func box(key, radius := 6, border := 2, shadow := false):
	var b := StyleBoxFlat.new()
	b.bg_color = tone(key)
	b.border_color = tone("line")
	b.set_border_width_all(border)
	b.set_corner_radius_all(radius)
	b.set_content_margin_all(0)
	if shadow:
		b.shadow_color = tone("soft")
		b.shadow_size = 22
		b.shadow_offset = Vector2(0,10)
	return b
