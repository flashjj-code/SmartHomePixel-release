extends RefCounted

const Geo = preload("map_geometry.gd")
const Furniture = preload("furniture_geometry.gd")
const LEAF_HEIGHT := 112.0
const FRAME_HEIGHT := 110.0
const PASSAGE_HEIGHT := 45.0
const POST_WIDTH := 6.0
const WINDOW_BOTTOM := 46.0
const WINDOW_TOP := 98.0

static func palette(night: bool) -> Dictionary:
	var top := Color("485a80") if night else Color("f1cd91")
	return {
		"top":top,"side":top.darkened(0.20) if night else Color("b77c4c"),
		"end":top.darkened(0.35) if night else Color("996036"),
		"frame":Color("192340") if night else Color("583723"),
		"leaf":Color("5a4a5c") if night else Color("b77c4c"),
		"panel":Color("5a4a5c").darkened(0.20) if night else Color("996036"),
		"glass":Color("68a8a4"),"shine":Color("fff1d9"),
		"knob":Color("f2b33d").darkened(0.40 if night else 0.0),
		"sill":Color("f2bd75").darkened(0.40 if night else 0.0)
	}

static func opening_layout(floor_plan: Dictionary, selected := "") -> Dictionary:
	var walls := Geo.walls_for(floor_plan)
	var placeholders := {}
	for room in floor_plan.rooms:
		if room.get("placeholder",false): placeholders[room.room_id] = true
	var neighbors := walls.filter(func(w): return not placeholders.has(w.room_id))
	var sections := walls.map(func(w): return Geo.wall_sections(w,neighbors))
	var cuts := {}
	var glass_edges := {}
	var openings := []
	var visible := Geo.visible_openings(floor_plan.get("openings",[]),floor_plan.rooms,selected,walls)
	for opening in visible:
		var hit := Geo.nearest(walls,Geo.position(opening),opening.get("room_id",""))
		if hit.is_empty(): continue
		var wall: Dictionary = hit.wall
		var index := walls.find(wall)
		var width := maxf(1.0,opening.get("width_cm",90))
		var center := Geo.fit_center(hit,width)
		var half: Vector2 = wall.axis*minf(width,wall.a.distance_to(wall.b))*0.5
		var row := {"wall":wall,"opening":opening,"center":center,"a":center-half,"b":center+half}
		openings.append(row)
		var along: float = (center-wall.a).dot(wall.axis)
		if not Geo.is_door(opening):
			var span := Vector2(along-half.length(),along+half.length())
			row.pieces = []
			for section in sections[index]:
				var part := Vector2(maxf(span.x,section.span.x),minf(span.y,section.span.y))
				if part.y-part.x<=0.001: continue
				row.pieces.append(wall_piece(wall,part,section.height))
				if section.height==Geo.BACK_CM: add_cut(cuts,index,part)
				elif section.height==Geo.LOW_CM:
					# Split the painted face at the sash without cutting through the wall.
					add_cut(glass_edges,index,Vector2.ONE*part.x)
					add_cut(glass_edges,index,Vector2.ONE*part.y)
			continue
		for section in sections[index]:
			if along>section.span.y+0.001: continue
			row.pieces = [wall_piece(wall,Vector2(along-half.length(),along+half.length()),section.height)]
			break
		for i in walls.size():
			var other: Dictionary = walls[i]
			if other!=wall:
				if other.room_id==wall.room_id or not Geo.opposite_wall(wall,other,INF): continue
				if absf((center-other.a).dot(other.out))>Geo.PAIR_CM+0.001: continue
			# Project the two jambs onto both faces of a shared boundary.
			var a: float = (center-half-other.a).dot(other.axis)
			var b: float = (center+half-other.a).dot(other.axis)
			var length: float = other.a.distance_to(other.b)
			var cut := Vector2(clampf(minf(a,b),0,length),clampf(maxf(a,b),0,length))
			if cut.x<cut.y: add_cut(cuts,i,cut)
	return {"walls":walls,"sections":sections,"cuts":cuts,"glass_edges":glass_edges,
		"openings":openings,"placeholders":placeholders}

static func add_cut(cuts: Dictionary, index: int, span: Vector2):
	if not cuts.has(index): cuts[index] = []
	cuts[index].append(span)

static func wall_piece(wall: Dictionary, span: Vector2, height: float) -> Dictionary:
	return {"a":wall.a+wall.axis*span.x,"b":wall.a+wall.axis*span.y,"height":height}

static func draw_structure(canvas: CanvasItem, floor_plan: Dictionary, project: Callable,
		scale_cm: float, night: bool, furniture := [], selected := ""):
	var colors := palette(night)
	var layout := opening_layout(floor_plan,selected)
	var walls := []
	for i in layout.walls.size():
		var wall: Dictionary = layout.walls[i]
		for section in layout.sections[i]:
			walls.append(wall.merged(wall_piece(wall,section.span,section.height),true))
	var high := wall_joins(canvas,walls,project,scale_cm,colors,Geo.BACK_CM)
	var low := furniture.duplicate()
	var front := wall_joins(canvas,walls,project,scale_cm,colors,Geo.EDGE_CM)
	for i in layout.walls.size():
		var wall: Dictionary = layout.walls[i]
		var spans: Array = layout.cuts.get(i,[]).duplicate()
		spans.append_array(layout.glass_edges.get(i,[]))
		if not layout.placeholders.has(wall.room_id):
			for j in i:
				var other: Dictionary = layout.walls[j]
				if layout.placeholders.has(other.room_id): continue
				var shared := Geo.shared_wall_span(wall,other)
				if shared.y-shared.x>0.001: spans.append(shared)
		spans.sort_custom(func(a,b): return a.x<b.x)
		spans.append(Vector2.ONE*wall.a.distance_to(wall.b))
		for section in layout.sections[i]:
			var height: float = section.height
			if height==Geo.EDGE_CM:
				var piece := wall_piece(wall,section.span,height)
				front.append({"draw":band.bind(canvas,project.call(piece.a),project.call(piece.b),-24*scale_cm,0.0,colors.end)})
			var start: float = section.span.x
			for span in spans:
				var end := minf(span.x,section.span.y)
				if end>start+0.001:
					var piece := wall_piece(wall,Vector2(start,end),height)
					var row := {"depth":(piece.a+piece.b).dot(Vector2.ONE)*0.5,"draw":draw_wall.bind(
						canvas,project,scale_cm,piece.a,piece.b,wall.out,height,colors)}
					if height==Geo.BACK_CM: high.append(row)
					elif height==Geo.EDGE_CM: front.append(row)
					else:
						row.partition = {"a":piece.a,"b":piece.b,"out":wall.out,"axis":wall.axis}
						low.append(row)
				start = maxf(start,span.y)
				if end>=section.span.y: break
	var low_glass := []
	for row in layout.openings:
		var door := Geo.is_door(row.opening)
		if door and row.opening.opening_id==selected and not row.opening.get("passage",false):
			draw_swing(canvas,project,scale_cm,row,colors.frame)
		for piece in row.pieces:
			var height: float = piece.height
			var frame := {"depth":(piece.a+piece.b).dot(Vector2.ONE)*0.5,"draw":draw_opening.bind(
				canvas,project,scale_cm,row.merged(piece,true),height,colors)}
			if height==Geo.BACK_CM and not row.opening.get("passage",false): high.append(frame)
			elif not door and height==Geo.EDGE_CM: front.append(frame)
			elif not door:
				frame.partition = {"a":piece.a,"b":piece.b,"out":row.wall.out,"axis":row.wall.axis}
				frame.glass = true
				low_glass.append(frame)
			else: low.append(frame)
	# Keep depth as the default when no overlapping surface constrains the order.
	low.sort_custom(func(a,b): return a.depth<b.depth)
	for frame in low_glass:
		var index := low.find_custom(func(row): return row.depth>frame.depth)
		low.insert(low.size() if index<0 else index,frame)
	high.sort_custom(func(a,b): return a.depth<b.depth)
	for rows in [high,order_low_rows(low)]:
		for row in rows: row.draw.call()
	for row in front: row.draw.call()

static func order_low_rows(rows: Array) -> Array:
	var prerequisites := {}
	var furniture := []
	var glass := []
	for i in rows.size():
		if rows[i].has("footprint"): furniture.append(i)
		if rows[i].get("glass",false): glass.append(i)
	for i in rows.size():
		if not rows[i].has("partition"): continue
		if not rows[i].get("glass",false):
			for sash in glass:
				if not overlaps_low_glass(rows[i].partition,rows[sash].partition): continue
				if not prerequisites.has(sash): prerequisites[sash] = []
				prerequisites[sash].append(i)
		for item in furniture:
			var side := furniture_side(rows[i].partition,rows[item].footprint)
			if side==0: continue
			var before: int = i if side>0 else item
			var after: int = item if side>0 else i
			if not prerequisites.has(after): prerequisites[after] = []
			prerequisites[after].append(before)
	if prerequisites.is_empty(): return rows
	var remaining := range(rows.size())
	var ordered := []
	while not remaining.is_empty():
		var ready := remaining.find_custom(func(i):
			return not prerequisites.get(i,[]).any(func(j): return j in remaining))
		if ready<0: break
		ordered.append(rows[remaining.pop_at(ready)])
	# Intersecting furniture can have no single valid painter order. Keep depth order for that remainder.
	ordered.append_array(remaining.map(func(i): return rows[i]))
	return ordered

static func overlaps_low_glass(wall: Dictionary, glass: Dictionary) -> bool:
	if absf(wall.axis.dot(glass.axis))<0.98: return false
	var a: Vector2 = glass.a-wall.a
	var b: Vector2 = glass.b-wall.a
	if maxf(absf(a.dot(wall.out)),absf(b.dot(wall.out)))>Geo.THICKNESS_CM+0.001: return false
	var first := minf(a.dot(wall.axis),b.dot(wall.axis))
	var last := maxf(a.dot(wall.axis),b.dot(wall.axis))
	return minf(last,wall.a.distance_to(wall.b))-maxf(first,0)>0.001

static func furniture_side(partition: Dictionary, footprint: Rect2) -> int:
	var normal: Vector2 = partition.out
	if normal.dot(Vector2.ONE)<0: normal = -normal
	var length: float = partition.a.distance_to(partition.b)
	var first := INF
	var last := -INF
	var near := INF
	var far := -INF
	for corner in Furniture.corners(footprint):
		var offset: Vector2 = corner-partition.a
		var along: float = offset.dot(partition.axis)
		var across := offset.dot(normal)
		first = minf(first,along)
		last = maxf(last,along)
		near = minf(near,across)
		far = maxf(far,across)
	if last<=0 or first>=length or is_zero_approx(normal.dot(Vector2.ONE)): return 0
	if near>=-0.001 and far>0.001: return 1
	if far<=0.001 and near< -0.001: return -1
	return 0

# Neighboring scan outlines may end a couple of centimeters apart. Close the
# exposed wall face between the ends while keeping the stored outlines intact.
static func wall_joins(canvas: CanvasItem, walls: Array,
		project: Callable, s: float, colors: Dictionary, height: float) -> Array:
	var joins := []
	for i in walls.size():
		var a: Dictionary = walls[i]
		if a.height!=height: continue
		for j in i:
			var b: Dictionary = walls[j]
			if a.room_id==b.room_id or b.height!=height: continue
			if a.out.dot(b.out)<0.98: continue
			for ends in [[a.a,b.b],[a.b,b.a]]:
				var gap: Vector2 = (ends[0]-ends[1]).abs()
				var distance := maxf(gap.x,gap.y) if height==Geo.EDGE_CM else gap.length()
				if distance<0.001 or distance>2.01: continue
				var start: Vector2 = ends[0]
				var end: Vector2 = ends[1]
				if height==Geo.EDGE_CM:
					joins.append({"draw":band.bind(canvas,project.call(start),project.call(end),-24*s,0.0,colors.end)})
				joins.append({"depth":(start+end).dot(Vector2.ONE)*0.5,
					"draw":draw_wall.bind(canvas,project,s,start,end,a.out,height,colors)})
	return joins

static func quad(canvas: CanvasItem, a: Vector2, b: Vector2, c: Vector2, d: Vector2, tint: Color):
	if absf((b-a).cross(d-a))>0.0001:
		canvas.draw_colored_polygon(PackedVector2Array([a,b,c,d]),tint)

static func band(canvas: CanvasItem, a: Vector2, b: Vector2, bottom: float, top: float, tint: Color):
	var up := Vector2.UP*top
	var down := Vector2.UP*bottom
	quad(canvas,a+down,b+down,b+up,a+up,tint)

static func draw_wall(canvas: CanvasItem, project: Callable, s: float, start: Vector2,
		end: Vector2, outward: Vector2, height: float, colors: Dictionary):
	var a: Vector2 = project.call(start)
	var b: Vector2 = project.call(end)
	var up := Vector2.UP*height*s
	var thick: Vector2 = project.call(start+outward*Geo.THICKNESS_CM)-a
	var trim := maxf(1.0,1.5*s)
	if height==Geo.EDGE_CM:
		band(canvas,a,b,0,up.length(),colors.side)
		canvas.draw_line(a+up,b+up,colors.frame,trim)
	elif height==Geo.BACK_CM:
		band(canvas,a,b,0,up.length(),colors.top)
		canvas.draw_line(a+up,b+up,colors.frame,trim)
		canvas.draw_line(a+Vector2.UP*(height-4)*s,b+Vector2.UP*(height-4)*s,colors.side,2*s)
		canvas.draw_line(a,b,colors.frame,trim)
	else:
		a -= thick*0.5
		b -= thick*0.5
		var near_side := thick.y>=0.0
		var face := thick if near_side else Vector2.ZERO
		band(canvas,a+face,b+face,0,height*s,colors.side)
		var end_point := b if b.y>=a.y else a
		quad(canvas,end_point,end_point+thick,end_point+thick+up,end_point+up,colors.end)
		quad(canvas,a+up,b+up,b+up+thick,a+up+thick,colors.top)
		canvas.draw_polyline([a+up,b+up,b+up+thick,a+up+thick,a+up],colors.frame,trim)

static func draw_opening(canvas: CanvasItem, project: Callable, s: float, row: Dictionary,
		height: float, colors: Dictionary):
	var a: Vector2 = project.call(row.a)
	var b: Vector2 = project.call(row.b)
	var door := Geo.is_door(row.opening)
	var passage: bool = row.opening.get("passage",false)
	if height==Geo.BACK_CM and not passage:
		var span := Vector2(0,LEAF_HEIGHT) if door else window_band(row.opening)
		var bottom := span.x*s
		var top := span.y*s
		if not door:
			band(canvas,a,b,0,bottom,colors.top)
			band(canvas,a,b,top,Geo.BACK_CM*s,colors.top)
		else:
			band(canvas,a,b,top,Geo.BACK_CM*s,colors.top)
		band(canvas,a,b,bottom,top,colors.frame)
		var left := a.lerp(b,0.06)
		var right := a.lerp(b,0.94)
		var inset := minf(4*s,(top-bottom)*0.25)
		band(canvas,left,right,bottom+inset,top-inset,colors.leaf if door else colors.glass)
		if door:
			for y in [13,62]:
				band(canvas,a.lerp(b,0.18),a.lerp(b,0.76),y*s,(y+37)*s,colors.panel)
			var knob: Vector2 = project.call(row.a.lerp(row.b,0.85))
			var step: Vector2 = project.call(row.a+row.wall.axis*4)-a
			band(canvas,knob,knob+step,50*s,54*s,colors.knob)
		else:
			band(canvas,a.lerp(b,0.15),a.lerp(b,0.8),84*s,87*s,colors.shine)
		return
	var thick: Vector2 = project.call(row.a+row.wall.out*Geo.THICKNESS_CM)-a
	a -= thick*0.5
	b -= thick*0.5
	if not door:
		var up := Vector2.UP*height*s
		if height==Geo.EDGE_CM: canvas.draw_line(a+up,b+up,colors.glass,4*s)
		else: quad(canvas,a+up,b+up,b+up+thick,a+up+thick,colors.glass)
		return
	quad(canvas,a,b,b+thick,a+thick,colors.sill)
	var post := (PASSAGE_HEIGHT if passage else FRAME_HEIGHT)*s
	var step: Vector2 = project.call(row.a+row.wall.axis*minf(POST_WIDTH,row.a.distance_to(row.b)*0.5))-project.call(row.a)
	var side := thick*0.6
	for p in [a,b-step]:
		band(canvas,p,p+step,0,post,colors.frame)
		quad(canvas,p+step,p+step+side,p+step+side+Vector2.UP*post,p+step+Vector2.UP*post,colors.end)
	if not passage: band(canvas,a,b,post-POST_WIDTH*s,post,colors.frame)

static func window_band(opening: Dictionary) -> Vector2:
	if not opening.get("scan_window",false): return Vector2(WINDOW_BOTTOM,WINDOW_TOP)
	var bottom := clampf(opening.sill_height_cm/280.0*Geo.BACK_CM,0,Geo.BACK_CM-2)
	var height: float = opening.height_cm/280.0*Geo.BACK_CM
	return Vector2(bottom,clampf(bottom+height,bottom+2,Geo.BACK_CM))

static func opening_hit_regions(row: Dictionary, project: Callable, s: float) -> Array:
	var regions := []
	for piece in row.pieces:
		regions.append_array(opening_piece_hit_regions(row.merged(piece,true),project,s))
	return regions

static func opening_piece_hit_regions(row: Dictionary, project: Callable, s: float) -> Array:
	var height: float = row.height
	var door := Geo.is_door(row.opening)
	var passage: bool = row.opening.get("passage",false)
	var a: Vector2 = project.call(row.a)
	var b: Vector2 = project.call(row.b)
	if height==Geo.BACK_CM and not passage:
		var span := Vector2(0,LEAF_HEIGHT) if door else window_band(row.opening)
		return [hit_band(a,b,span.x*s,span.y*s)]
	if not door: return [hit_band(a,b,height*s-4,height*s+4)]
	var post := (PASSAGE_HEIGHT if passage else FRAME_HEIGHT)*s
	var step: Vector2 = project.call(row.a+row.wall.axis*minf(POST_WIDTH,row.a.distance_to(row.b)*0.5))-a
	var regions := [hit_band(a-step,a+step*2,0,post),hit_band(b-step*2,b+step,0,post)]
	if not passage: regions.append(hit_band(a,b,post-POST_WIDTH*s-3,post+3))
	return regions

static func hit_band(a: Vector2, b: Vector2, bottom: float, top: float) -> PackedVector2Array:
	return PackedVector2Array([a+Vector2.UP*bottom,b+Vector2.UP*bottom,
		b+Vector2.UP*top,a+Vector2.UP*top])

static func draw_swing(canvas: CanvasItem, project: Callable, s: float, row: Dictionary, tint: Color):
	var direction := posmod(roundi(row.opening.get("rotation_deg",0)/90.0),4)
	var hinge: Vector2 = row.a if direction%2==0 else row.b
	var arm: Vector2 = row.b-row.a if direction%2==0 else row.a-row.b
	var sweep := PI/2.0 if direction in [0,3] else -PI/2.0
	for i in range(0,12,2):
		var a: Vector2 = project.call(hinge+arm.rotated(sweep*i/12.0))
		var b: Vector2 = project.call(hinge+arm.rotated(sweep*(i+1)/12.0))
		canvas.draw_line(a,b,tint,maxf(1.0,1.5*s))

static func furniture_point(x: float, y: float, z: float, size: Vector2, center: Vector2, turn: int, project: Callable, s: float) -> Vector2:
	var offset := Vector2((x-0.5)*size.x,(y-0.5)*size.y)
	match turn:
		1: offset = Vector2(-offset.y,offset.x)
		2: offset = -offset
		3: offset = Vector2(offset.y,-offset.x)
	return project.call(center+offset)+Vector2.UP*z*s

static func furniture_rows(canvas: CanvasItem, items: Array, project: Callable, s: float,
		night: bool, accent: Color) -> Array:
	var rows := []
	for item in items:
		var overlap := false
		for other in items:
			if item.furn_id!=other.furn_id and item.room_id==other.room_id and Furniture.footprint(item).intersects(Furniture.footprint(other)):
				overlap = true
				break
		rows.append({"depth":Geo.position(item).dot(Vector2.ONE),
			"footprint":Furniture.footprint(item),
			"draw":draw_furniture.bind(canvas,Furniture.typed(item),project,s,night,accent if overlap else Color.TRANSPARENT)})
	return rows

static func furniture_hit_regions(item: Dictionary, project: Callable, s: float) -> Array:
	var points := PackedVector2Array()
	var spec := Furniture.typed(item)
	for corner in Furniture.corners(Furniture.footprint(spec)):
		var p: Vector2 = project.call(corner)
		points.append(p)
		points.append(p+Vector2.UP*minf(roundf(spec.size_cm.h),120)*s)
	return [Geometry2D.convex_hull(points)]

static func draw_furniture(canvas: CanvasItem, item: Dictionary, project: Callable, s: float,
		night: bool, accent: Color):
	var dim := 0.4 if night else 0.0
	var wood := Color("f2bd75").darkened(dim)
	var side := Color("a16844").darkened(dim)
	var end := Color("864825").darkened(dim)
	var line := Color("5d3726").darkened(dim)
	var fabric := Color("68a8a4").darkened(dim)
	var white := Color("fff1d9").darkened(dim)
	var h := minf(roundf(item.size_cm.h),120)
	var turn := posmod(roundi(item.get("rotation_deg",0)/90.0),4)
	var p := furniture_point.bind(Furniture.dimensions(item),Furniture.footprint(item).get_center(),turn,project,s)
	var metal: bool = item.type in ["fridge","washer"]
	match item.type:
		"table":
			for x in [0.0,0.9]:
				for y in [0.0,0.9]:
					furniture_box(canvas,p,Rect2(x,y,0.1,0.1),0,h-9,wood,side,end,line,s)
			furniture_box(canvas,p,Rect2(0,0,1,1),h-9,h,wood,side,end,line,s)
			for i in range(1,5):
				var seam := i/5.0
				canvas.draw_line(p.call(0,seam,h),p.call(1,seam,h),side,maxf(1,s))
		"bed":
			var base := h*0.68
			furniture_box(canvas,p,Rect2(0,0,1,1),0,base,wood,side,end,line,s)
			furniture_box(canvas,p,Rect2(0,0.32,1,0.68),base,h*0.82,fabric,fabric.darkened(0.20),end,line,s)
			var pillows := 1 if item.size_cm.w<120 else 2
			for i in pillows:
				var step := 1.0/pillows
				furniture_box(canvas,p,Rect2(i*step+step*0.09,0.11,step*0.82,0.18),base,h*0.88,white,white.darkened(0.2),end,line,s)
			furniture_box(canvas,p,Rect2(0,0,1,0.07),base,h,wood,side,end,line,s)
		"sofa","chair":
			var seat := h*0.55
			var color := fabric if item.type=="sofa" else wood
			furniture_box(canvas,p,Rect2(0,0,1,1),0,seat,color,side,end,line,s)
			var raised := [{"area":Rect2(0,0,1,0.19),"height":h}]
			if item.type=="sofa":
				for x in [0.38,0.62]:
					canvas.draw_line(p.call(x,0.19,seat),p.call(x,1,seat),line,maxf(1,s))
				for x in [0.0,0.87]:
					raised.append({"area":Rect2(x,0.19,0.13,0.81),"height":h*0.82})
				raised.sort_custom(func(a,b):
					var u: Vector2 = a.area.get_center()
					var v: Vector2 = b.area.get_center()
					return p.call(u.x,u.y,seat).y<p.call(v.x,v.y,seat).y)
			for part in raised:
				furniture_box(canvas,p,part.area,seat,part.height,color,side,end,line,s)
		_:
			furniture_box(canvas,p,Rect2(0,0,1,1),0,h,white if metal else wood,
				white.darkened(0.20) if metal else side,white.darkened(0.35) if metal else end,line,s)
			if p.call(0.5,1,0).y>p.call(0.5,0,0).y:
				draw_furniture_front(canvas,p,item.type,h,s,line,fabric)
	if accent.a>0:
		var outline: PackedVector2Array = furniture_hit_regions(item,project,s)[0]
		canvas.draw_polyline(outline,accent,maxf(1,2*s))

static func draw_furniture_front(canvas: CanvasItem, p: Callable, type: String, h: float,
		s: float, line: Color, fabric: Color):
	match type:
		"wardrobe":
			canvas.draw_line(p.call(0.5,1,h),p.call(0.5,1,0),line,maxf(1,s))
			for x in [0.43,0.57]:
				canvas.draw_line(p.call(x,1,h*0.54),p.call(x,1,h*0.42),line,maxf(1,3*s))
		"cabinet","fridge":
			var levels := [0.34,0.67] if type=="cabinet" else [0.66]
			for z in levels:
				canvas.draw_line(p.call(0,1,h*z),p.call(1,1,h*z),line,maxf(1,s))
		"washer":
			var hatch := PackedVector2Array()
			for i in 24:
				var angle := TAU*i/24.0
				hatch.append(p.call(0.5+0.29*cos(angle),1,h*(0.47+0.24*sin(angle))))
			canvas.draw_colored_polygon(hatch,fabric)
			hatch.append(hatch[0])
			canvas.draw_polyline(hatch,line,maxf(1,2*s))

static func furniture_box(canvas: CanvasItem, p: Callable, area: Rect2, base: float, h: float,
		top: Color, side: Color, end: Color, line: Color, s: float):
	var upper := PackedVector2Array()
	var lower := PackedVector2Array()
	for v in Furniture.corners(area):
		upper.append(p.call(v.x,v.y,h))
		lower.append(p.call(v.x,v.y,base))
	var center := Vector2.ZERO
	for a in upper: center += a*0.25
	for i in 4:
		var j := (i+1)%4
		if (upper[i].y+upper[j].y)*0.5<=center.y: continue
		quad(canvas,lower[i],lower[j],upper[j],upper[i],side if i%2==0 else end)
		canvas.draw_line(lower[i],lower[j],line,maxf(1,s))
	canvas.draw_colored_polygon(upper,top)
	upper.append(upper[0])
	canvas.draw_polyline(upper,line,maxf(1,s))
