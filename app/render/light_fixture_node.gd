extends Node2D
class_name LightFixtureNode

signal level_changed
signal transition_finished(is_on: bool)
var fixture_id := ""
var room_id := ""
var sprite_off: Node2D
var sprite_on: Node2D
var light_layer: Node2D
var is_on := false
var transition_sec := 0.3
var _target := 0.0
var _level := 0.0

func setup(fixture: Dictionary, off_layer: Node2D = null, on_layer: Node2D = null, lighting_layer: Node2D = null) -> void:
	fixture_id = str(fixture.get("fixture_id", "")); room_id = str(fixture.get("room_id", "")); transition_sec = float(fixture.get("transition_sec", 0.3))
	sprite_off = off_layer; sprite_on = on_layer; light_layer = lighting_layer
	_set_visuals(0.0)

func set_light(enabled: bool, immediate := false) -> void:
	is_on = enabled; _target = 1.0 if enabled else 0.0
	if immediate: _level = _target; _set_visuals(_level); transition_finished.emit(is_on)

func _process(delta: float) -> void:
	if _level == _target: return
	_level = move_toward(_level, _target, delta / max(0.001, transition_sec))
	if is_equal_approx(_level,_target):
		_level = _target
	_set_visuals(_level)
	if is_equal_approx(_level, _target): transition_finished.emit(is_on)

func _set_visuals(level: float) -> void:
	if sprite_off: sprite_off.modulate.a = 1.0 - level
	if sprite_on: sprite_on.modulate.a = level
	if light_layer: light_layer.modulate.a = level
	level_changed.emit()
