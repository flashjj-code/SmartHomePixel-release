extends RefCounted

const Cloud = preload("res://core/gateway/cloud_miot_transport.gd")
const INVALID = [-704002000,-704220008,-704220043]
const RETRY_MS = [60000,120000,300000]
var batch_size = 24
var soft_ms = 3000
var origin_ms = 250
var records = {}
var isolated = {}
var split_id = 0

func register(entry):
	if records.has(entry.slot): return
	var name = entry.prop.did
	var suffix = name.get_extension()
	var child = suffix.begins_with("s") and suffix.substr(1).is_valid_int()
	var appliance = entry.model in Cloud.APPLIANCES
	var mode = "origin" if appliance else ""
	if child and entry.model==Cloud.SWITCH: mode = "timeout"
	records[entry.slot] = {"id":entry.id,"parent":name.get_basename() if child else name,
		"child":child,"mode":mode,"due":0,"cache":appliance,"invalid":0,"slow":0,
		"good":0,"failures":0,"split":0}
	if mode: isolated[entry.id] = true

func batches(entries,now):
	var groups = {}
	var placeholders = []
	var slow = []
	for entry in entries:
		register(entry)
		var r = records[entry.slot]
		if r.invalid>=2 or now<r.due: continue
		if r.mode=="timeout":
			slow.append({"items":[entry],"slow":true,"cache":false})
			continue
		var key = [r.mode,r.cache,r.split]
		if not groups.has(key): groups[key] = []
		groups[key].append(entry)
	var normal = []
	var size = clampi(batch_size,1,30)
	for key in groups:
		var items = groups[key]
		for i in range(0,items.size(),size):
			var job = {"items":items.slice(i,i+size),"slow":key[0]!="","cache":key[1]}
			if job.cache: placeholders.append(job)
			elif job.slow: slow.append(job)
			else: normal.append(job)
	return normal+placeholders+slow

func isolate_timeout(r,now):
	for other in records.values():
		if other.parent!=r.parent or (not is_same(other,r) and not other.child): continue
		if other.mode!="timeout":
			other.mode = "timeout"
			other.good = 0
			other.failures = 0
			other.due = now+RETRY_MS[0]
			other.split = 0
		isolated[other.id] = true

func observe(entry,row,elapsed,now,hard):
	var r = records[entry.slot]
	var code = MiHomeGateway.response_code(row.get("code"))
	var exe = row.get("exe_time")
	var success = code==0 and row.get("value")!=null
	var measured = success and (exe is float or exe is int) and exe>=0
	r.invalid = r.invalid+1 if code in INVALID else 0
	r.slow = r.slow+1 if measured and exe>=origin_ms else 0
	if code==-704083036: isolate_timeout(r,now)
	if r.mode=="timeout":
		r.good = r.good+1 if success and elapsed<1500 else 0
		r.due = now+RETRY_MS[mini(r.failures,2)]
		if code==-704083036 or hard: r.failures += 1
		if r.good>=3: recover(r)
	elif r.mode=="origin" or r.slow>=2:
		r.mode = "origin"
		isolated[r.id] = true
		r.due = now+30000
		r.good = r.good+1 if measured and exe<origin_ms else 0
		if r.good>=5: recover(r)
	return code==-704083036 or r.slow>=2 or r.invalid>=2

func recover(r):
	r.mode = ""
	r.due = 0
	r.good = 0
	r.slow = 0
	isolated.erase(r.id)

func finish(items,rows,elapsed,now,hard=false):
	var explained = false
	for i in items.size():
		var entry = items[i]
		records[entry.slot].split = 0
		if observe(entry,rows[i],elapsed,now,hard): explained = true
	if not hard and (elapsed<=soft_ms or explained): return
	# Independent halves are tried on the next round only.
	var width = 1 if items.size()<=3 else ceili(items.size()/2.0)
	for i in items.size():
		if i%width==0: split_id += 1
		records[items[i].slot].split = split_id
