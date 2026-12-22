extends RefCounted

static func paint(f,t):
	f.draw_circle(Vector2.ZERO,4,Color("928576"))
	f.draw_circle(Vector2.UP,3.5,Color("e2d9c6"))
	f.dot(Vector2.ZERO,Color("724e36"))
	if not f.rate(): return
	var c := Color("ffb535" if f.state.get("bell") else "ff4930")
	f.bloom(Vector2.ZERO,Vector2(13,13),c,0.3+0.15*cos(TAU*t/1.4))
	for y in [-13,-12,-11,-10,-8]:
		f.dot(Vector2(0,y),c)
		f.dot(Vector2(1,y),Color("ffeb91"))
