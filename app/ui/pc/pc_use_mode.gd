extends Node

const Workspace = preload("workspace.gd")
const Board = preload("pc_editor_mode.gd")
const Pending = preload("pending_blocker.gd")
const Review = preload("capture_review_wizard.gd")
var data_root = "user://pc"
var ws
var ui
var layer
var review
var editing = false
var room_id = "r1"
var selected = ""
var kind = ""
var placing = ""
var resume_editing = false
var target = ""
var location = []
var reading = false
var destination = ""
var last_pending = 0
var clock_scan = 0.0
var board
var link
var pin_label
var shared = LanSyncServer.new()
var gateway = MiHomeGateway.new()
var preview = preload("preview.gd").new()
var preview_area

var room = Node2D.new()
var states = {}
var reduced = false
var night = false
var use_night = false
var homes = {}
var published
var runtime = {}

func _ready():
	if OS.has_feature("mobile"):
		room.free()
		add_child(load("res://main.tscn").instantiate())
		return
	Engine.max_fps = 30
	get_tree().auto_accept_quit = false
	add_child(room)
	ui = preload("res://ui/controls.gd").new()
	ui.desktop = true
	add_child(ui)
	ui.action_requested.connect(action)
	discover_homes()
	open_home(homes.keys()[0])

func discover_homes():
	var response = gateway.cloud.request("/v2/homeroom/gethome",{})
	var result = response.get("result",{})
	var rows = result.get("homelist",result.get("list",[])) if result is Dictionary else result
	if response.get("code",-1)==0 and rows is Array:
		for entry in rows:
			var id = str(entry.get("id",entry.get("home_id","")))
			if LanSyncServer._safe_component(id): homes[id] = entry.get("name",entry.get("home_name","我的家"))
	var folder = data_root.path_join("workspace/homes")
	if homes.is_empty() and DirAccess.dir_exists_absolute(folder):
		for id in DirAccess.get_directories_at(folder):
			if homes.has(id) or not LanSyncServer._safe_component(id): continue
			var loaded = DualSlotStore.new(data_root).load_home(id)
			homes[id] = loaded.home.home_name if loaded.ok else "本地家庭"
	if homes.is_empty(): homes["local"] = "本地家庭"

func _notification(what):
	if what==NOTIFICATION_WM_CLOSE_REQUEST and ws and can_exit(): get_tree().quit()

func set_night(value):
	if not editing: use_night = value
	night = value if not editing else false

func set_reduced(value):
	reduced = value

func category(id):
	var d = ws.find("device",id)
	var raw = str(d.get("category","")).to_lower()
	if raw=="": raw = str(d.get("model","")).get_slice(".",1)
	return {"light":"lamp","bulb":"lamp","air_conditioner":"ac","aircondition":"ac","airconditioner":"ac",
		"air_purifier":"air","airpurifier":"air","switch_panel":"switch"}.get(raw,raw)

func device_name(id):
	return ws.find("device",id).get("name","设备")

func card_anchor(id):
	if is_instance_valid(published) and published.chips.has(id):
		return published.chips[id].get_global_rect()
	return Rect2(235,160,46,34)

func state_for(d):
	var id = d.device_key
	if not states.has(id): states[id] = {}
	return states[id]

var checks = {}
var waiting_for = {}
var messages = {}
var device_labels = {}

func device_metric(id):
	var state = states.get(id,{})
	if state.get("offline",false): return "离线"
	var kind = category(id)
	if kind=="curtain": return "%d%%"%state.current_position if state.get("current_position")!=null else "未知"
	if state.get("on")==null: return "未知"
	if not state.on: return "关"
	match kind:
		"ac": return "%d°C"%state.temperature if state.get("temperature")!=null else "未知"
		"lamp": return "%d%%"%state.brightness if state.get("brightness")!=null else "未知"
		"air","fan": return "%d 档"%state.speed if state.get("speed")!=null else "开"
	return "开"

func update_metrics(id):
	if is_instance_valid(device_labels.get(id)): device_labels[id].text = device_metric(id)
	if is_instance_valid(published): published.update_devices()

func device_message(id,text="",duration=0):
	if messages.has(id):
		messages[id].label.free()
		messages.erase(id)
	if text!="":
		var label = ui.label_at(self,device_name(id)+" · "+text,0,0,390,36,14)
		label.theme = ui.wood
		label.add_theme_stylebox_override("normal",ui.wood.box("surface",6,2,true))
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.z_index = 6
		messages[id] = {"label":label,"until":Time.get_ticks_msec()+duration if duration else 0}
	var y = 74
	for row in messages.values():
		row.label.position = Vector2(560,y)
		y += 42

func write_property(id,key,value):
	if editing or ws.pending() or ws.busy: return
	var d = ws.find("device",id)
	if d.is_empty() or d.get("pending",false) or state_for(d).get("offline",false): return
	var slot = JSON.stringify([id,key])
	checks.erase(slot)
	if waiting_for.has(id):
		checks.erase(waiting_for[id])
		waiting_for.erase(id)
	device_message(id)
	var spec = d.get("properties",{}).get(key,{})
	if not spec.has_all(["siid","piid"]):
		ui.notice("设备缺少可写属性")
		ui.sync_property(id,key,states[id].get(key))
		return
	var prop = {"did":d.mijia_did,"siid":int(spec.siid),"piid":int(spec.piid),"value":value}
	var device_kind = category(id)
	var reply = gateway.write_once("/miotspec/prop/set",{"params":[prop]},device_kind)
	var now = Time.get_ticks_msec()
	var delays = [800]
	if reply.success:
		states[id][key] = value
		update_metrics(id)
	elif reply.accepted:
		match device_kind:
			"lamp","switch","socket","plug","outlet": delays = [1200]
			"curtain","vacuum","robot_vacuum": delays = [3000,8000]
			_: delays = [2500]
		waiting_for[id] = slot
		device_message(id,"已发送，等待设备响应")
	else:
		ui.notice("设备操作失败")
		ui.sync_property(id,key,states[id].get(key))
		return
	checks[slot] = {"id":id,"key":key,"prop":prop,"silent":reply.success,"start":now,"delays":delays}

func verify_due():
	var now = Time.get_ticks_msec()
	for slot in checks.keys():
		var job = checks[slot]
		if now-job.start<job.delays[0]: continue
		job.delays.pop_front()
		var read = gateway.verify_readback("/miotspec/prop/get",job.prop)
		var confirmed = read.state=="confirmed"
		if not confirmed and job.delays: continue
		checks.erase(slot)
		if job.silent: continue
		if waiting_for.get(job.id)!=slot: continue
		waiting_for.erase(job.id)
		device_message(job.id,"" if confirmed else "设备没确认，请查看实际状态",3500)
		if confirmed: states[job.id][job.key] = job.prop.value
		elif read.get("actual")!=null: states[job.id][job.key] = read.actual
		ui.sync_property(job.id,job.key,states[job.id].get(job.key))
		update_metrics(job.id)

func open_home(id):
	checks.clear()
	waiting_for.clear()
	for device in messages.keys(): device_message(device)
	ws = Workspace.new(data_root,id)
	ws.home.home_name = homes[id]
	if not runtime.has(id): runtime[id] = {}
	states = runtime[id]
	shared.homes.merge(ws.server.homes,true)
	ws.server = shared
	if not link and data_root=="user://pc": start_sync()
	review = Review.new(ws)
	review.scan()
	room_id = ws.rooms()[0].room_id
	refresh()
	if ws.recovered:
		var rec = ws.recovery
		var utc = Time.get_unix_time_from_datetime_string(rec.recovered_at_utc.trim_suffix("Z"))
		ui.recovered(Time.get_time_string_from_unix_time(utc+28800).left(5),rec.room_count,rec.furniture_count,rec.device_count)

func _process(delta):
	if checks: verify_due()
	for device in messages.keys():
		var expiry = messages[device].until
		if expiry and Time.get_ticks_msec()>=expiry: device_message(device)
	if not ws or ws.busy: return
	if is_instance_valid(preview_area) and not preview.running():
		var image = preview.result()
		if image: preview_area.texture = ImageTexture.create_from_image(image)
		else: ui.notice("暂无参考画面")
		preview_area = null
	if is_instance_valid(pin_label) and ui.modal.visible:
		if link.paired or not link.session or Time.get_unix_time_from_system()>=link.session.expires:
			ui.modal.hide()
			ui.notice("手机已配对" if link.paired else "配对已结束")
			link.cancel()
			pin_label = null
		elif link.pin!="":
			pin_label.text = "核对短码   "+link.pin.left(3)+" "+link.pin.right(3)
	if last_pending!=ws.pending().size():
		refresh()
	clock_scan+=delta
	if clock_scan>2 and not reading and not ui.modal.visible and not placing:
		clock_scan = 0
		var old = review.queue.size()
		review.scan()
		if old!=review.queue.size(): refresh()

func can_exit():
	if not ws: return true
	if ws.busy or ws.pending(): return false
	if ws.failed:
		destination = "close"
		return ui.request_exit(false,true)
	if editing or ws.home.has_unpublished_user_edits:
		ui.dialog("退出应用","保存并发布当前家庭的改动？",["保存并退出","取消"])
		return false
	ws.store.release_editor_lock(ws.home.home_id)
	return true

func action(key):
	match key:
		"取消配对":
			link.cancel()
			pin_label = null
		"同步设备": await sync_devices()
		"放置":
			var d = ws.pending()[0]
			resume_editing = editing
			editing = true
			placing = d.device_key
			target = "" if d.get("unassigned",false) else d.room_id
			refresh()
		"返回重试":
			if not ws.save(): ui.request_exit(false,true)
			else:
				clear_notice()
				if ws.home.undo_stack.get("system_dirty",false) and not ws.home.has_unpublished_user_edits and ws.pending().is_empty():
					if not await ws.publish(): ui.dialog("发布失败","已保留本地改动",["重试发布"])
				refresh()
		"放弃改动并退出":
			ws.store.release_editor_lock(ws.home.home_id)
			open_home(ws.home.home_id)
			await leave(destination)
		"保存并退出": await leave("close")
		"确认切换": await leave(destination)
		"知道了","取消": refresh()
		"重试发布": await leave(destination)

func confirm_position():
	if location.is_empty(): return
	var ok = ws.place(placing,target,location)
	placing = ""
	editing = resume_editing
	location = []
	if not ok:
		ui.request_exit(false,true)
		return
	if ws.pending().is_empty() and not ws.home.has_unpublished_user_edits:
		if await ws.publish(): ui.notice("设备位置已确认，手机打开后更新地图")
		else: ui.dialog("发布失败","已保留本地改动",["重试发布"])
	refresh()

func leave(to=""):
	if ws.busy or ws.pending(): return
	destination = to
	if ws.failed:
		ui.request_exit(false,true)
		return
	if not await ws.publish():
		if ws.failed: ui.request_exit(false,true)
		else: ui.dialog("发布失败","已保留本地改动",["重试发布","取消"])
		return
	editing = false
	selected = ""
	reading = false
	if to!="":
		ws.store.release_editor_lock(ws.home.home_id)
		if to=="close":
			get_tree().quit()
			return
		open_home(to)
	else: refresh()

func enter():
	editing = true
	refresh()

func room_index():
	for i in ws.rooms().size():
		if ws.rooms()[i].room_id==room_id: return i
	return 0

func refresh():
	if is_instance_valid(layer):
		remove_child(layer)
		layer.queue_free()
	ui.select("")
	var desired = false if editing else use_night
	if night!=desired:
		night = desired
		ui.build()
	layer = Control.new()
	add_child(layer)
	move_child(layer,ui.get_index())
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.theme = ui.wood
	last_pending = ws.pending().size()
	board = null
	published = null
	if editing:
		board = Board.new()
		board.pc = self
		ui.put(layer,board,226,74,1048,570)
	elif not last_pending:
		published = preload("published_map.gd").new()
		published.name = "PublishedMap"
		ui.put(layer,published,226,74,1048,630)
		published.setup(self)
	if last_pending:
		Pending.show(self)
		return
	var bar = ui.panel(layer,16,14,1248,50)
	var pick = ui.put(bar,OptionButton.new(),10,7,154,36)
	pick.add_theme_stylebox_override("normal",ui.wood.box("sunken",4,0))
	pick.add_theme_color_override("font_color",ui.wood.tone("ink"))
	for title in homes.values(): pick.add_item(title)
	pick.select(homes.keys().find(ws.home.home_id))
	pick.item_selected.connect(func(i):
		destination = homes.keys()[i]
		if editing: ui.dialog("切换家庭","保存并发布当前家庭的改动？",["确认切换","取消"])
		else: leave(destination))
	if not editing: ui.button(bar,"夜晚" if night else "白天",176,7,78,36,func(): ui.flip(); refresh())
	ui.button(bar,"%d 个房间待核对"%review.queue.size(),266,7,164,36,show_review).disabled = review.queue.is_empty()
	if editing:
		ui.label_at(bar,"编辑中  ·  5 厘米",458,7,156,36,15)
		ui.button(bar,"撤销",692,7,92,36,history.bind(false))
		ui.button(bar,"重做",790,7,92,36,history.bind(true))
		ui.button(bar,"返回使用",972,7,118,36,leave)
		ui.button(bar,"完成编辑",1098,7,140,36,leave,"accent")
		tools()
	else:
		ui.button(bar,"米家账号",684,7,118,36,account)
		ui.button(bar,"精简动画" if reduced else "完整动画",816,7,110,36,func(): set_reduced(not reduced); refresh())
		ui.button(bar,"配对手机",937,7,142,36,pair_phone)
		ui.button(bar,"进入编辑",1098,7,140,36,enter,"accent")
	sidebar()
	if ws.failed: ui.notice("自动保存失败")
	if reading: draw_review()

func account():
	ui.dialog("米家账号","已连接" if gateway.credentials else "尚未登录",["同步设备","取消"])

func sync_devices():
	var reply = gateway.list_devices(ws.home.home_id)
	var rows = reply.get("result",[])
	if rows is Dictionary: rows = rows.get("list",null)
	if reply.get("code",-1)!=0 or not rows is Array:
		ui.notice("米家设备清单不可用")
		return
	var inventory = []
	var changed = rows.size()!=ws.home.devices.size()
	for row in gateway.normalize_devices(rows,ws.rooms()):
		if row.mijia_did.is_empty(): return
		var d = SmartHomeEntities.device_binding(row.mijia_did,ws.home.home_id,row.room_id)
		d.name = row.get("name","设备")
		d.model = row.get("model","")
		d.category = row.get("category","")
		d.properties = {}
		var props = row.get("properties",{})
		if props is Dictionary:
			for key in props:
				var spec = props[key]
				if spec is Dictionary and spec.has_all(["siid","piid"]):
					d.properties[key] = {"siid":spec.siid,"piid":spec.piid}
		var state = state_for(d)
		for key in ["on","offline","mode","speed","temperature","brightness","current_position","status","playing_state","alarm","bell"]:
			if row.get(key)!=null: state[key] = row[key]
		d.mijia_room_id = row.room_id
		d.unassigned = row.unassigned
		var old = ws.find("device",d.device_key)
		if not old or old.get("mijia_room_id","")!=row.room_id or old.name!=d.name or old.get("model","")!=d.model or old.get("category","")!=d.category or old.get("properties",{})!=d.properties:
			changed = true
		inventory.append(d)
	if not changed:
		refresh()
		ui.notice("设备清单没有变化")
		return
	if not ws.reconcile(inventory):
		ui.request_exit(false,true)
		return
	if ws.pending().is_empty() and not ws.home.has_unpublished_user_edits:
		if not await ws.publish(): ui.dialog("发布失败","已保留本地改动",["重试发布"])
	refresh()

func sidebar():
	device_labels.clear()
	var panel = ui.panel(layer,16,80,202,624)
	ui.label_at(panel,"房屋结构" if editing else "全屋设备",16,10,166,36,16)
	var scroll = ui.put(panel,ScrollContainer.new(),8,52,186,560)
	var list = VBoxContainer.new()
	scroll.add_child(list)
	for r in ws.rooms()+[{"room_id":"","name":"未分配设备"}]:
		var b = ui.button(list,r.name,0,0,166,36,focus_room.bind(r.room_id),"sunken",15,0)
		b.custom_minimum_size = Vector2(166,36)
		b.disabled = r.room_id==""
		for t in (["opening","furniture","fixture","device"] if editing else ["device"]):
			for item in ws.items(t):
				if item.room_id!=r.room_id: continue
				var id = item[ws.keys[t]]
				var btn = ui.button(list,item.name,0,0,166,38,choose.bind(t,id),"accent" if id==selected else "surface",14,0)
				btn.custom_minimum_size = Vector2(166,38)
				if not editing:
					btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
					var label = ui.label_at(btn,device_metric(id),98,0,64,38,13,"sub")
					label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
					label.mouse_filter = Control.MOUSE_FILTER_IGNORE
					device_labels[id] = label

func focus_room(id):
	room_id = id
	selected = ""
	refresh()

func clear_notice():
	ui.timer.stop()
	if ui.fade: ui.fade.kill()
	ui.toast.hide()

func choose(t,id,_point=Vector2.ZERO):
	var item = ws.find(t,id)
	if editing:
		selected = id
		kind = t
		room_id = item.room_id
		refresh()
	elif t=="device" and not item.is_empty() and not ws.pending():
		clear_notice()
		state_for(item)
		ui.select(id)

func tools():
	var dock = ui.panel(layer,238,650,1026,54)
	var labels = ["门","窗","家具","灯具","设备"]
	for i in labels.size():
		ui.button(dock,"＋ "+labels[i],8+i*110,9,102,36,add_item.bind(["opening","opening","furniture","fixture","device"][i],labels[i]))
	ui.button(dock,"旋转",604,9,92,36,rotate_item).disabled = selected==""
	ui.button(dock,"删除",704,9,92,36,remove_item).disabled = selected==""
	if selected!="" and kind=="device":
		ui.button(dock,"控制灯具开关",814,9,200,36,bind_menu,"accent")

func bind_menu():
	var d = ws.find("device",selected)
	var p = ui.panel(layer,920,112,320,106+44*ws.home.light_fixtures.size())
	ui.label_at(p,"控制灯具开关",14,10,200,32,15)
	for i in ws.home.light_fixtures.size():
		var f = ws.home.light_fixtures[i]
		var id = f.fixture_id
		ui.button(p,("✓ " if id in d.bound_fixture_ids else "")+f.name,14,50+i*44,290,36,bind_light.bind(id))
	ui.button(p,"完成",14,p.size.y-48,290,36,refresh)

func bind_light(id):
	var d = ws.find("device",selected).duplicate(true)
	if id in d.bound_fixture_ids: d.bound_fixture_ids.erase(id)
	else: d.bound_fixture_ids.append(id)
	d.controls_light = not d.bound_fixture_ids.is_empty()
	ws.edit(kind,selected,d)
	refresh()
	bind_menu()

func add_item(t,title):
	var r = ws.find("room",room_id)
	var center = Vector2.ZERO
	for p in r.polygon_cm: center+=Vector2(p[0],p[1])
	center/=r.polygon_cm.size()
	var obj = ws.create(t,room_id,title,[snappedi(center.x,5),snappedi(center.y,5)])
	if t=="opening": obj.type = "door" if title=="门" else "window"
	kind = t
	selected = obj[ws.keys[t]]
	ws.edit(t,selected,obj)
	refresh()

func rotate_item():
	if selected!="": ws.rotate(kind,selected)
	refresh()

func remove_item():
	if selected!="": ws.edit(kind,selected,null)
	selected = ""
	refresh()

func history(redo):
	ws.history(redo)
	selected = ""
	if ws.find("room",room_id).is_empty(): room_id = ws.rooms()[0].room_id
	refresh()

func _input(event):
	if not ws or not event is InputEventKey or not event.pressed or event.echo: return
	if ws.pending() or ui.modal.visible or ws.busy:
		get_viewport().set_input_as_handled()
		return
	if event.keycode==KEY_ESCAPE:
		if reading:
			reading = false
			refresh()
		elif editing: leave()
	elif editing:
		if event.ctrl_pressed and event.keycode in [KEY_Z,KEY_Y]: history(event.shift_pressed or event.keycode==KEY_Y)
		elif event.keycode==KEY_DELETE: remove_item()
		elif event.keycode==KEY_R: rotate_item()

func show_review():
	reading = true
	editing = true
	refresh()

func select_scan(index):
	var chosen = review.queue.pop_at(index)
	review.queue.push_front(chosen)
	review.reset()
	refresh()

func draw_review():
	var raw = review.queue[0]
	var p = ui.panel(layer,284,90,824,536)
	ui.label_at(p,"轮廓未闭合，请补拍" if raw.get("unclosed",false) else raw.name+"  ·  拍好待核对",22,14,500,36,16)
	ui.button(p,"关闭",690,14,110,36,func(): reading=false; refresh())
	ui.button(p,"参考预览",536,14,138,36,show_preview.bind(p,raw.capture))
	var furniture = raw.get("furniture",[])
	var doors = raw.get("doors",[])
	if not raw.get("unclosed",false): ui.button(p,"确认数量  ·  家具 %d 件   门 %d 扇"%[furniture.size(),doors.size()],22,66,400,36,func(): review.counted=true; refresh(),"accent" if review.counted else "surface")
	var sc = ui.put(p,ScrollContainer.new(),22,116,780,292)
	var list = VBoxContainer.new()
	sc.add_child(list)
	for index in review.queue.size():
		var row = review.queue[index]
		var choice = ui.button(list,row.name+(" · 轮廓未闭合，请补拍" if row.get("unclosed",false) else " · 拍好待核对"),0,0,460,36,select_scan.bind(index),"sunken" if index==0 else "surface")
		choice.custom_minimum_size = Vector2(460,36)
	if raw.get("unclosed",false): return
	for i in furniture.size():
		var f = furniture[i]
		if not f.get("uncertain",false): continue
		var btn = ui.button(list,f.name+"  ·  确认位置 "+str(f.position_cm),0,0,460,36,confirm_object.bind(i,f.position_cm),"accent" if review.confirmed.has(i) else "surface")
		btn.custom_minimum_size = Vector2(460,36)
	for i in doors.size():
		var picker = OptionButton.new()
		list.add_child(picker)
		picker.add_theme_stylebox_override("normal",ui.wood.box("sunken",4,2))
		picker.add_theme_color_override("font_color",ui.wood.tone("ink"))
		picker.custom_minimum_size = Vector2(460,36)
		picker.add_item("门 %d · 选择目标房间"%(i+1))
		var choices = []
		for r in ws.rooms():
			var openings = ws.items("opening").filter(func(d): return d.room_id==r.room_id and d.get("kind","door")=="door")
			if openings.is_empty(): openings.append({"position_cm":r.polygon_cm[1]})
			for j in openings.size():
				var anchor = openings[j].position_cm
				choices.append([r.room_id,anchor])
				picker.add_item(r.name+(" · 门 %d"%(j+1) if openings.size()>1 else ""))
				if review.targets.get(i)==r.room_id and review.anchors.get(i)==anchor: picker.select(choices.size())
		picker.item_selected.connect(door_choice.bind(i,choices))
	if raw.fallback:
		var sketch = ui.put(p,Control.new(),504,120,292,260)
		sketch.draw.connect(draw_alignment.bind(sketch,raw))
		ui.label_at(p,"门洞吸附  ·  微调 5 厘米",22,420,220,36)
		for i in 4: ui.button(p,["←","→","↑","↓"][i],254+48*i,420,44,36,nudge.bind(i))
		ui.label_at(p,str(review.offset),470,420,160,36)
	ui.button(p,"确认纳入房屋",600,480,200,36,accept_review,"accent")

func show_preview(panel,capture):
	if preview.running(): return
	var model = RenderingServer.get_video_adapter_name()
	var helper = preload("pc_sync.gd").new()
	var gpu = helper.platform({"cmd":"gpu","model":model})
	helper.free()
	var integrated = RenderingServer.get_video_adapter_type()!=RenderingDevice.DEVICE_TYPE_DISCRETE_GPU
	preview.start(ws.directory.path_join("captures").path_join(capture),gpu.get("mb",0),integrated)
	preview_area = ui.put(panel,TextureRect.new(),504,118,300,258)
	preview_area.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview_area.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED

func confirm_object(i,pos):
	review.confirm(i,pos)
	refresh()

func door_choice(index,i,choices):
	if not index: return
	var choice = choices[index-1]
	review.connect_door(i,choice[0],choice[1])
	refresh()

func draw_alignment(canvas,raw):
	var shapes = [raw.polygon_cm.map(review.shifted)]
	for id in review.targets.values(): shapes.append(ws.find("room",id).polygon_cm)
	var rect = Rect2(Vector2.ZERO,Vector2.ZERO)
	for shape in shapes:
		for p in shape: rect = rect.expand(Vector2(p[0],p[1]))
	var scale_factor = minf(260/rect.size.x,220/rect.size.y)
	var point = func(p): return canvas.size/2+(Vector2(p[0],p[1])-rect.get_center())*scale_factor
	for shape in shapes:
		var points = PackedVector2Array(shape.map(point))
		points.append(points[0])
		canvas.draw_polyline(points,ui.wood.tone("line"),2)
	for i in raw.get("doors",[]).size():
		var position = point.call(review.shifted(raw.doors[i].position_cm))
		if review.anchors.has(i):
			var goal = point.call(review.anchors[i])
			canvas.draw_rect(Rect2(goal-Vector2(9,9),Vector2(18,18)),ui.wood.tone("focus"))
			canvas.draw_line(goal,position,ui.wood.tone("accent"),2)
		canvas.draw_circle(position,6,ui.wood.tone("accent"))

func nudge(i):
	review.nudge([-5,5,0,0][i],[0,0,-5,5][i])
	refresh()

func accept_review():
	if await review.accept(): reading = not review.queue.is_empty()
	else: ui.notice("请核对数量、家具和门的目标房间")
	refresh()

func start_sync():
	link = preload("pc_sync.gd").new()
	add_child(link)
	if not link.start(ws,data_root!="user://pc"):
		link.queue_free()
		link = null

func pair_phone():
	if not link: start_sync()
	if not link:
		ui.notice("配对服务启动失败")
		return
	var qr = link.begin()
	if not qr:
		ui.notice("二维码生成失败")
		return
	for child in ui.modal.get_children(): child.queue_free()
	ui.modal.show()
	var p = ui.panel(ui.modal,365,32,550,656)
	ui.label_at(p,"配对手机",22,12,504,32,16)
	var side = qr.get_width()
	var image = ui.put(p,TextureRect.new(),(550-side)/2,52,side,side)
	image.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	image.texture = ImageTexture.create_from_image(qr)
	pin_label = ui.label_at(p,"等待手机扫码",20,548,510,44,24)
	pin_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.button(p,"取消配对",174,604,202,36,ui.finish.bind("取消配对"))
