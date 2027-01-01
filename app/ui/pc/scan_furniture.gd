extends RefCounted

const Geo = preload("map_geometry.gd")
const Furniture = preload("furniture_geometry.gd")
const STORAGE_TALL_CM := 140
const MATCH_CM := 45.0
const REPEAT_CM := 10.0
const CATEGORIES := {
	"bathtub":["other","浴缸"], "bed":["bed","床"], "chair":["chair","椅子"],
	"dishwasher":["other","洗碗机"], "fireplace":["other","壁炉"], "oven":["other","烤箱"],
	"refrigerator":["fridge","冰箱"], "sink":["other","水槽"], "sofa":["sofa","沙发"],
	"stairs":["other","楼梯"], "stove":["other","炉灶"], "table":["table","桌子"],
	"television":["other","电视"], "toilet":["other","马桶"], "washerDryer":["washer","洗衣机或烘干机"]
}
const EDITABLE := ["name","type","position_cm","room_id","rotation_deg"]

static func number(value: Variant) -> bool:
	return (value is int or value is float) and absf(value)<100000

static func measured(item: Dictionary) -> bool:
	var size = item.get("size_cm")
	return item.get("raw_category") is String and not item.raw_category.is_empty() and size is Dictionary \
		and ["w","d","h"].all(func(axis): return number(size.get(axis)) and size[axis]>0)

static func mapped(item: Dictionary) -> Dictionary:
	var category: String = item.get("raw_category","")
	if category.is_empty(): return item
	var height = item.get("scan_measurement",{}).get("size_cm",item.get("size_cm",{})).get("h",0)
	var row: Array = CATEGORIES.get(category,["other","未知家具"])
	if category=="storage":
		row = ["wardrobe","衣柜"] if height>=STORAGE_TALL_CM else ["cabinet","矮柜"]
	var locks: Array = item.get("scan_manual_fields",[])
	var result := item.duplicate(true)
	if "type" not in locks: result.type = row[0]
	if "name" not in locks: result.name = row[1]
	return result

static func manual_edit(before: Dictionary, after: Dictionary) -> Dictionary:
	if not before.has("scan_measurement") or before==after: return after
	var result := after.duplicate(true)
	var locks: Array = result.get("scan_manual_fields",[])
	for field in EDITABLE:
		if before.get(field)!=after.get(field) and field not in locks: locks.append(field)
	for axis in ["w","d","h"]:
		var field: String = "size_cm."+axis
		if before.size_cm.get(axis)!=after.size_cm.get(axis) and field not in locks: locks.append(field)
	result.scan_manual_fields = locks
	return result

static func observation(source: Dictionary, center: Array) -> Dictionary:
	var row := {"raw_category":source.raw_category,"size_cm":source.size_cm.duplicate(),
		"center_cm":center,"rotation_deg":source.rotation_deg,"confidence":source.confidence}
	if source.has("center_height_cm"): row.center_height_cm = source.center_height_cm
	return row

static func applied(existing: Dictionary, source: Dictionary, center: Array,
		room: Dictionary, walls: Array) -> Dictionary:
	var scan := observation(source,center)
	var result := existing.duplicate(true)
	var locks: Array = result.get("scan_manual_fields",[])
	result.merge({"raw_category":scan.raw_category,"scan_measurement":scan,"confidence":scan.confidence},true)
	if scan.has("center_height_cm"):
		result.center_height_cm = scan.center_height_cm
	else:
		result.erase("center_height_cm")
	if "rotation_deg" not in locks: result.rotation_deg = posmod(roundi(scan.rotation_deg/90.0)*90,360)
	var size := {"w":clampi(roundi(scan.size_cm.w),Furniture.MIN_CM,Furniture.MAX_CM),
		"d":clampi(roundi(scan.size_cm.d),Furniture.MIN_CM,Furniture.MAX_CM),"h":scan.size_cm.h}
	for axis in ["w","d","h"]:
		if "size_cm."+axis in locks: size[axis] = existing.size_cm[axis]
	result.size_cm = size
	result = mapped(result)
	var requested := Geo.position(existing) if "position_cm" in locks else Geo.xy(center)
	var fitted := Furniture.place(result,requested,room,walls,"position_cm" not in locks)
	if "position_cm" in locks and not fitted.is_empty() and Geo.position(fitted)!=Geo.position(existing): return {}
	return fitted

static func same_kind(source: Dictionary, existing: Dictionary) -> bool:
	if existing.has("raw_category"): return source.raw_category==existing.raw_category
	var target := mapped(source)
	return target.name==existing.name or (target.type!="other" and Furniture.typed(existing).type==target.type)

# Require a single candidate on both sides before updating an existing record.
static func matches(scans: Array, existing: Array) -> Dictionary:
	var candidates := {}
	var claims := {}
	for i in scans.size():
		var row: Dictionary = scans[i]
		for j in existing.size():
			var item: Dictionary = existing[j]
			var center: Array = item.get("scan_measurement",{}).get("center_cm",item.position_cm)
			if not same_kind(row,item) or Geo.xy(row.center_cm).distance_to(Geo.xy(center))>MATCH_CM: continue
			if not candidates.has(i): candidates[i] = []
			candidates[i].append(j)
			claims[j] = claims.get(j,0)+1
	var result := {}
	for i in candidates:
		var options: Array = candidates[i]
		if options.size()==1 and claims[options[0]]==1: result[i] = existing[options[0]]
	return result

static func retain_unmatched(rows: Array, scan: Dictionary, reason: String, used: Array) -> void:
	for i in rows.size():
		var old: Dictionary = rows[i]
		if i in used or old.get("raw_category")!=scan.get("raw_category"): continue
		if Geo.xy(old.center_cm).distance_to(Geo.xy(scan.center_cm))>REPEAT_CM: continue
		if old.get("name")!=scan.get("name"): continue
		if scan.has("size_cm") and ["w","d","h"].any(func(axis): return absf(old.size_cm[axis]-scan.size_cm[axis])>REPEAT_CM): continue
		if absf(wrapf(old.get("rotation_deg",0)-scan.get("rotation_deg",0),-180,180))>10: continue
		if old.get("confidence")!=scan.get("confidence") or old.has("center_height_cm")!=scan.has("center_height_cm"): continue
		if absf(old.get("center_height_cm",0)-scan.get("center_height_cm",0))>REPEAT_CM: continue
		used.append(i)
		return
	used.append(rows.size())
	rows.append(scan.merged({"match_status":"unmatched","reason":reason}))
