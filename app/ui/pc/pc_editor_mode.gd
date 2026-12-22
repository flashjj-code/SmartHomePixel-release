extends Control

var pc
var origin = Vector2.ZERO
var ratio = 1.0
var drag = {}
var handles = []
var marks = []

func xy(p):
	return Vector2(p[0],p[1])

func project(p):
	var v = xy(p)
	return origin + Vector2(v.x-v.y,(v.x+v.y)*0.5)*ratio

func world(point):
	var d = (point-origin)/ratio
	return [snappedi(roundi(d.y+d.x/2),5),snappedi(roundi(d.y-d.x/2),5)]

func _draw():
	var ws = pc.ws
	var bounds = Rect2()
	origin = Vector2.ZERO
	ratio = 1
	for r in ws.rooms():
		for p in r.polygon_cm: bounds = bounds.expand(project(p))
	ratio = minf((size.x-104)/bounds.size.x,(size.y-140)/bounds.size.y)
	origin = size/2-bounds.get_center()*ratio+Vector2(0,16)
	handles.clear()
	marks.clear()
	var wood = pc.ui.wood
	for r in ws.rooms():
		var poly = PackedVector2Array()
		for p in r.polygon_cm: poly.append(project(p))
		var face = Color("dba36e") if not pc.night else Color("59444b")
		var outline = Color("583723")
		for i in poly.size():
			var a = poly[i-1]
			var b = poly[i]
			var h = Vector2(0,16)
			draw_colored_polygon([a,b,b+h,a+h],Color("805233"))
			draw_line(a+h,b+h,outline,4)
		draw_colored_polygon(poly,face)
		if poly.size()==4:
			for row in 18:
				var near = poly[0].lerp(poly[3],row/18.0)
				var far = poly[1].lerp(poly[2],row/18.0)
				var step = (poly[3]-poly[0])/18
				draw_line(near,far,face.darkened(0.13),2)
				draw_line(near+Vector2(0,2),far+Vector2(0,2),face.lightened(0.10),1)
				for j in 4:
					var seam = near.lerp(far,(j+0.25+0.5*(row%2))/4.0)
					draw_line(seam,seam+step,face.darkened(0.14),1)
					draw_line(seam+step*0.6,seam+step*0.6+(far-near)*0.07,face.lightened(0.06),2)
		var center = Vector2.ZERO
		for i in poly.size():
			var a = poly[i-1]
			var b = poly[i]
			center+=b
			if b.x>a.x:
				var up = Vector2(0,-42)
				draw_colored_polygon([a,b,b+up,a+up],Color("f1cd91") if not pc.night else Color("695162"))
				draw_line(a+up,b+up,outline,6)
				draw_line(a+up+Vector2(0,5),b+up+Vector2(0,5),Color("b77c4c"),3)
				for j in 8:
					var beam = a.lerp(b,j/8.0)
					draw_line(beam,beam+up,Color("996036"),3)
			draw_line(a,b,outline,3)
		center /= poly.size()
		draw_string(wood.default_font,center-Vector2(30,0),r.name,HORIZONTAL_ALIGNMENT_CENTER,60,16,wood.tone("ink"))
		if pc.editing and pc.room_id==r.room_id and ws.pending().is_empty():
			for i in poly.size():
				var mid = (poly[i-1]+poly[i])/2
				var delta = mid-center
				var edge = (0 if delta.x<0 else 1) if delta.x*delta.y>0 else (3 if delta.x>0 else 2)
				handles.append([mid,edge])
				draw_rect(Rect2(mid-Vector2(9,9),Vector2(18,18)),outline)
				draw_rect(Rect2(mid-Vector2(6,6),Vector2(12,12)),Color("fff8ec"))
	for kind in ["opening","furniture","fixture","device"]:
		for item in ws.items(kind):
			if item.get("pending",false): continue
			var id = item[ws.keys[kind]]
			var point = project(item.position_cm)
			if drag.get("id")==id: point = drag.point
			if kind=="furniture":
				draw_table(point,item.get("rotation_deg",0))
			elif kind=="fixture":
				draw_circle(point+Vector2(0,30),12,Color("613c28"))
				draw_circle(point+Vector2(0,30),9,Color("fff1b8"))
			marks.append([point,kind,id])
			var active = id==pc.selected
			var box = Rect2(point-Vector2(41,17),Vector2(82,34))
			draw_style_box(wood.box("step",4,0),Rect2(box.position+Vector2(0,3),box.size))
			draw_style_box(wood.box("accent" if active else "surface",4,2),box)
			var angle = deg_to_rad(item.get("rotation_deg",0))
			draw_line(point,point+Vector2(0,-25).rotated(angle),wood.tone("line"),3)
			draw_rect(box.grow(-4),wood.tone("accent" if active else "surface"))
			draw_string(wood.default_font,point+Vector2(-37,5),item.name,HORIZONTAL_ALIGNMENT_CENTER,74,13,wood.tone("contrast" if active else "ink"))
	for room in ws.rooms():
		var waiting = ws.pending().filter(func(d):return (pc.target if d.device_key==pc.placing else d.room_id)==room.room_id)
		if waiting.is_empty(): continue
		var spot = project(room.polygon_cm[0])+Vector2(0,30)
		draw_style_box(wood.box("sunken"),Rect2(spot-Vector2(72,17),Vector2(144,34+24*mini(waiting.size(),2))))
		draw_string(wood.default_font,spot+Vector2(-60,5),"待确认区 · %d 台"%waiting.size(),0,120,14,wood.tone("ink"))
		for i in mini(waiting.size(),2):
			draw_string(wood.default_font,spot+Vector2(-60,29+24*i),waiting[i].name,0,120,13,wood.tone("ink"))
		if pc.location: draw_circle(project(pc.location),12,wood.tone("accent"))

func draw_table(point,angle):
	var a = Vector2(58,29)
	var b = Vector2(-36,18)
	if int(angle)%180:
		a *= 0.62
		b *= 1.6
	var top = point+Vector2(0,12)-(a+b)/2
	var corners = PackedVector2Array([top,top+a,top+a+b,top+b])
	for q in corners:
		draw_rect(Rect2(q,Vector2(9,42)),Color("5d3726"))
		draw_rect(Rect2(q+Vector2(2,0),Vector2(4,39)),Color("a16844"))
	var h = Vector2(0,9)
	for i in 4:
		var p = corners[i-1]
		var q = corners[i]
		draw_colored_polygon([p,q,q+h,p+h],Color("864825"))
		draw_line(p+h,q+h,Color("59311b"),3)
	draw_colored_polygon(corners,Color("f2bd75"))
	for i in 5:
		var p = top+b*i/5
		draw_line(p,p+a,Color("c98847"),2)
	draw_polyline([top,top+a,top+a+b,top+b,top],Color("5d3726"),3)

func _gui_input(event):
	if pc.ws.busy: return
	if event is InputEventMouseMotion and drag:
		drag.point = event.position
		queue_redraw()
	if not event is InputEventMouseButton or event.button_index!=MOUSE_BUTTON_LEFT: return
	var at = event.position
	if event.pressed:
		if pc.placing!="":
			drag = {"place":true}
			return
		for h in handles:
			if h[0].distance_to(at)<18:
				drag = {"edge":h[1]}
				return
		for mark in marks:
			if Rect2(mark[0]-Vector2(41,17),Vector2(82,34)).has_point(at):
				if not pc.editing:
					pc.choose(mark[1],mark[2],global_position+mark[0])
					return
				drag = {"kind":mark[1],"id":mark[2],"point":at,"start":at}
				return
		pc.ui.select("")
	elif drag:
		var pos = world(at)
		if drag.has("place"):
			if pc.ws.inside(pc.target,pos): pc.location = pos
		elif drag.has("edge"):
			pc.ws.resize(drag.edge,pos[0 if drag.edge<2 else 1],pc.room_index())
		else:
			pc.kind = drag.kind
			pc.selected = drag.id
			if at.distance_to(drag.start)>2: pc.ws.move(pc.kind,pc.selected,pos)
		drag.clear()
		pc.refresh()
