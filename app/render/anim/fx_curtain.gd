extends RefCounted

static func paint(f,_t):
	var width = f.state.get("width",80)
	var height = f.state.get("height",66)
	var gap := roundi(width*f.opening/200.0)
	for x in range(-width/2,width/2):
		var p := Vector2(x,-0.48*x)
		if absi(x)<gap:
			if not f.state.get("night",false):
				for i in 36:
					f.dot(p+Vector2(0,height)+Vector2(1,0.45)*i,Color("fff0ad"),0.18*exp(-0.003*i*i))
			continue
		var fold := cos((absi(x)-gap)*1.1)
		f.draw_line(p,p+Vector2(0,height+fold),Color("ead2b2").darkened(0.15+0.11*fold),1)
