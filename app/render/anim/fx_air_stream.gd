extends RefCounted

static func paint(f,t):
	if f.kind=="fan":
		f.draw_line(Vector2.ZERO,Vector2(0,25),Color("e6decf"),3)
		f.draw_line(Vector2(-7,25),Vector2(7,25),Color("b2a494"),3)
		f.draw_circle(Vector2.ZERO,10,Color("ebe6da"))
		for j in 3:
			var d = Vector2.from_angle(j*TAU/3.0)
			f.draw_line(d*2,d*7,Color("aca89e"),4)
		f.draw_circle(Vector2.ZERO,3,Color("746c64"))
	if not f.rate(): return
	var c := Color("bcffe0") if f.kind=="air" else Color("f8ffff")
	f.bloom(Vector2.ZERO,Vector2(7,2),c,0.45)
	f.dot(Vector2(0,6),c)
	if f.reduced: return
	for j in range(-1,2):
		f.stream(Vector2(j*4,0),Vector2.UP.rotated(f.state.get("angle",0.0)+j*0.11),c,t,39)
	if f.kind=="air":
		for sign_x in [-1,1]:
			f.stream(Vector2(sign_x*10,24),Vector2(sign_x,0.25),c,-t,10)
