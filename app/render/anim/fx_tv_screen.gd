extends RefCounted

static func paint(f,t):
	for x in range(-21,22):
		for y in range(-16,17):
			var c := Color.BLACK
			if f.rate():
				var u := sin(x*0.11+t)*0.1+0.5+y*0.025
				c = Color("455378").lerp(Color("ffa784"),u) if y<4*sin(x*0.19+t*0.3) else Color("303e54")
			f.dot(Vector2(x,y+round(x*0.48)),c)
	if f.rate(): f.bloom(Vector2(-8,30),Vector2(20,6),Color("bedaff"),0.13)
