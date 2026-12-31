extends RefCounted

static func paint(f,t):
	for x in range(-6,7):
		var rim = round(2*pow(x/6.0,2))
		f.draw_line(Vector2(x,-3+rim),Vector2(x,6-rim),Color("554f4b").lightened(0.2-abs(x)*0.03),1)
		f.dot(Vector2(x,-3+rim),Color("3b3634"))
	f.dot(Vector2(0,2),Color("91e3ff"))
	if not f.rate() or f.reduced: return
	for j in 2:
		var u := fposmod(t*0.5+j*0.5,1.0)
		for v in [Vector2(-1,0),Vector2.ZERO,Vector2.UP,Vector2(0,-2),Vector2(0,-3),Vector2(1,-3)]:
			f.dot(Vector2(4*sin(u*6+j),-6-22*u)+v,Color("fff2a2"),1-u*u)
