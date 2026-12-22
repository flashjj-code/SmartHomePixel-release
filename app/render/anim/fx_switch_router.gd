extends RefCounted

static func paint(f,_t):
	f.draw_circle(Vector2.ZERO,1.5,Color("82ffbb" if f.state.get("on") else "706761"))

static func targets(data: Dictionary) -> Array:
	return data.get("bound_fixture_ids",[]) if data.get("controls_light",false) else []
