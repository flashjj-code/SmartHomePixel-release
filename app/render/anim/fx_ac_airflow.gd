extends RefCounted

static func paint(f,t):
	if not f.rate(): return
	var mode = f.state.get("mode","cool")
	var c := Color({"cool":"92e2ff","heat":"ffad66","dry":"ace6eb","fan":"f5fbff"}.get(mode,"f5fbff"))
	var dir := Vector2.from_angle(deg_to_rad(f.state.get("angle",42)))
	for j in range(-2,3):
		var p := Vector2(j*5,-j*2.5)
		f.bloom(p,Vector2(4,2),c,0.28)
		if f.reduced: continue
		if mode == "dry":
			var u := fposmod(t*0.56+j*0.39,1.0)
			var q := p+dir*18*u+Vector2.DOWN*22*u*u
			f.dot(q,c,1-u*u)
			f.dot(q+Vector2.UP,c,0.7*(1-u))
			f.dot(q+Vector2.RIGHT,c,0.5*(1-u))
		else:
			f.stream(p,dir.rotated(j*(0.15 if f.state.get("standing") else 0.035)),c,t,58)
