extends Node2D

var bounds := Rect2()
var kind := ""
var state := {}
var frames := 0
var elapsed := 0.0
var phase := 0.0
var active_fx_nodes := 0
var fx_cpu_ms := 0.0
var reduced := false:
	set(value):
		reduced = value
		if value and kind == "curtain": opening = state.current_position
		queue_redraw()

func configure(category: String, data: Dictionary):
	if category == "curtain" and (kind != category or reduced):
		opening = data.current_position
	kind = category
	state = data.duplicate(true)
	queue_redraw()

func rate() -> int:
	if state.get("offline",false): return 0
	var on := bool(state.get("on",false))
	match kind:
		"ac": return 6 if on else 0
		"air","fan": return clampi(int(state.get("speed",2)),1,3)*2+2 if on else 0
		"tv": return 4 if on and not state.get("standby",false) else 0
		"security": return 6 if state.get("alarm",false) or state.get("bell",false) else 0
		"speaker": return 5 if state.get("playing_state","") == "playing" else 0
		"curtain": return 8 if opening != state.current_position else 0
		"vacuum","heater","washer","humidifier": return 6 if state.get("status","") in ["working","cleaning","heating"] else 0
	return 0

func advance(delta: float, view: Rect2):
	active_fx_nodes = 0
	fx_cpu_ms = 0.0
	if reduced or not bounds.intersects(view):
		return
	var fps := rate()
	if not fps:
		return
	active_fx_nodes = 1
	var start := Time.get_ticks_usec()
	elapsed += delta
	if elapsed + 0.000001 >= 1.0/fps:
		elapsed = maxf(0,elapsed - 1.0/fps)
		if kind == "curtain": opening = move_toward(opening,state.current_position,5)
		frames += 1
		phase += 1.0/fps
		queue_redraw()
	fx_cpu_ms = (Time.get_ticks_usec()-start)/1000.0

var opening := 0.0
const DRAW = {
	"ac":preload("fx_ac_airflow.gd"), "air":preload("fx_air_stream.gd"),
	"fan":preload("fx_air_stream.gd"), "curtain":preload("fx_curtain.gd"),
	"tv":preload("fx_tv_screen.gd"), "security":preload("fx_security_pulse.gd"),
	"speaker":preload("fx_speaker_notes.gd"), "switch":preload("fx_switch_router.gd")
}

func _draw():
	DRAW.get(kind,preload("fx_appliance_micro.gd")).paint(self,0.0 if reduced else phase)

func dot(p: Vector2, c: Color, alpha := 1.0):
	draw_rect(Rect2(p.round(),Vector2.ONE),Color(c,c.a*alpha))

func bloom(p: Vector2, r: Vector2, c: Color, strength: float):
	for y in range(-int(r.y*2),int(r.y*2)+1):
		for x in range(-int(r.x*2),int(r.x*2)+1):
			var d := Vector2(x,y)
			dot(p+d,c,strength*exp(-1.8*(d/r).length_squared()))

func stream(origin: Vector2, dir: Vector2, color: Color, t: float, length: int):
	for i in length:
		var u := float(i)/length
		var wave := sin(u*7-t*5+origin.x)
		var p := origin+dir*i+dir.orthogonal()*wave*(0.4+u*2.0)
		var alpha := exp(-4*u*u)*(0.5+0.32*cos(u*10-t*7+origin.x))
		dot(p,color,alpha)
		dot(p+dir.orthogonal(),color,alpha*0.26)
