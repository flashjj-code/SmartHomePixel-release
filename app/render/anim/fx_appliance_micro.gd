extends RefCounted

static func paint(f,t):
	var active = f.rate()>0
	var moving = active and not f.reduced
	var p := Vector2.ZERO
	match f.kind:
		"vacuum":
			if moving: p = Vector2(sin(t)*7,cos(t*2)*3).round()
			f.bloom(p+Vector2.DOWN*4,Vector2(14,9),Color("25190d"),0.52)
			f.draw_circle(p,10,Color("514340"))
			f.draw_circle(p+Vector2.UP*2,9,Color("e7ded4"))
			f.draw_arc(p+Vector2.UP*2,5,t*3,t*3+4,12,Color("908277"),1)
		"heater","washer","humidifier":
			if moving and f.kind=="washer": p.x = round(sin(t*14))
			body(f,p)
			if f.kind=="washer":
				var hub = p+Vector2.DOWN*11
				f.draw_circle(hub,7,Color("807669"))
				f.draw_circle(hub,6,Color("d2c6ae"))
				f.draw_circle(hub,5,Color("364557"))
				f.draw_arc(hub,4,3.5,5.4,6,Color("93a6b5"),1)
				f.draw_line(p+Vector2(-7,2),p+Vector2(7,2),Color("968779"),1)
				f.draw_circle(p+Vector2(5,0),1.5,Color("736b5c"))
			elif active:
				var c := Color("ffac68" if f.kind=="heater" else "deefff")
				f.bloom(p,Vector2(8,6),c,0.4+0.2*cos(TAU*t/1.5))
				if moving:
					for x in [-4,0,4]: f.stream(Vector2(x,0),Vector2.UP,c,t,24)
	f.dot(p,Color("86ffb5" if active else "d79346"))

static func body(f,p):
	var wide = f.kind=="heater"
	var w = 16 if wide else 9
	var h = 10 if wide else 20
	f.bloom(p+Vector2(2,h),Vector2(w+4,6),Color("312013"),0.52)
	for x in range(-w,w+1):
		var k: float = float(x)/w
		var bevel := roundf(3*pow(absf(k),6))
		var a = p+Vector2(x,-3+bevel)
		var b = p+Vector2(x,h-bevel)
		f.draw_line(a,b,Color("f5eddf").darkened(0.05+0.24*pow(absf(k),3)+0.08*k),1)
		f.dot(a,Color("fff9eb"))
		f.dot(b,Color("74695b"))
	if wide:
		f.draw_line(p+Vector2(-12,6),p+Vector2(11,6),Color("918675"),1)
		f.draw_circle(p+Vector2(9,2),3,Color("57493f"))
		f.dot(p+Vector2(9,1),Color("ffbe7a"))
		for x in [-8,-4]: f.draw_line(p+Vector2(x,10),p+Vector2(x,15),Color("87735c"),2)
	elif f.kind=="humidifier":
		f.draw_line(p+Vector2(-6,0),p+Vector2(6,0),Color("6d777e"),2)
		f.draw_line(p+Vector2(3,6),p+Vector2(3,15),Color("a2cbd1"),2)
