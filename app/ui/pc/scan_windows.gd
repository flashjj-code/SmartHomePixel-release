extends RefCounted

const Geo = preload("map_geometry.gd")
const DEFAULT_SILL_CM := 107
const DEFAULT_HEIGHT_CM := 121
const FLOOR_TOLERANCE_CM := 5.0

static func floor_level(walls: Array) -> Variant:
	var bases := []
	for wall in walls:
		var height = wall.get("height_cm")
		var center = wall.get("center_height_cm")
		if not number(height) or not number(center) or height<150 or height>500: continue
		if Geo.xy(wall.a).distance_to(Geo.xy(wall.b))<60: continue
		bases.append(center-height*0.5)
	if bases.size()<3: return null
	bases.sort()
	if bases.back()-bases.front()>FLOOR_TOLERANCE_CM: return null
	return (bases[(bases.size()-1)/2]+bases[bases.size()/2])*0.5

static func number(value: Variant) -> bool:
	return (value is float or value is int) and absf(value)<100000

static func measurements(window: Dictionary, floor_y: Variant) -> Dictionary:
	var height = window.get("height_cm")
	var center = window.get("center_height_cm")
	if floor_y!=null and number(height) and number(center) and height>0:
		var sill := roundi(center-floor_y-height*0.5)
		if sill>=0: return {"height_cm":roundi(height),"sill_height_cm":sill}
	return {"height_cm":DEFAULT_HEIGHT_CM,"sill_height_cm":DEFAULT_SILL_CM}

static func locate(window: Dictionary, walls: Array, room_id: String, shift: Vector2) -> Dictionary:
	var a := Geo.xy(window.a)+shift
	var b := Geo.xy(window.b)+shift
	var center := (a+b)*0.5
	var hit := {}
	var best := INF
	for wall in walls:
		if wall.room_id!=room_id: continue
		var direction := (b-a).normalized()
		if absf(direction.dot(wall.axis))<0.95: continue
		var length: float = wall.a.distance_to(wall.b)
		if window.width_cm>length+0.01: continue
		var gap := maxf(absf((a-wall.a).dot(wall.out)),absf((b-wall.a).dot(wall.out)))
		if gap>Geo.SNAP_CM or gap>=best: continue
		var along: float = (center-wall.a).dot(wall.axis)
		var half: float = window.width_cm*0.5
		var clamped := clampf(along,half,length-half)
		if absf(along-clamped)>Geo.SNAP_CM: continue
		best = gap
		hit = {"wall":wall,"point":wall.a+wall.axis*clamped}
	return hit

static func overlaps(window: Dictionary, hit: Dictionary, opening: Dictionary, walls: Array) -> bool:
	var host: Dictionary = hit.wall
	var existing := Geo.nearest(walls,Geo.position(opening),opening.room_id)
	if existing.is_empty(): return false
	if existing.wall!=host and not Geo.opposite_wall(host,existing.wall,Geo.THICKNESS_CM):
		return false
	var center := Geo.fit_center(existing,opening.get("width_cm",90))
	var gap: float = absf((hit.point-center).dot(host.axis))
	return gap<(window.width_cm+opening.get("width_cm",90))*0.5
