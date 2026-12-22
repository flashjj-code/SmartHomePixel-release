extends Control

const Style = preload("res://ui/capture/capture_style.gd")
var walls: Array = []

func _draw() -> void:
	draw_style_box(Style.box(Style.SUNKEN, 4, 8), Rect2(Vector2.ZERO, size))
	if walls.is_empty():
		return
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for wall in walls:
		var a := Vector2(wall[0], wall[1])
		var b := Vector2(wall[2], wall[3])
		low = low.min(a).min(b)
		high = high.max(a).max(b)
	var span := (high - low).max(Vector2.ONE)
	var scale_factor := minf((size.x - 24) / span.x, (size.y - 24) / span.y)
	var origin := (size - span * scale_factor) / 2.0 - low * scale_factor
	for wall in walls:
		var a := (origin + Vector2(wall[0], wall[1]) * scale_factor).round()
		var b := (origin + Vector2(wall[2], wall[3]) * scale_factor).round()
		draw_line(a, b, Style.LINE, 4)
