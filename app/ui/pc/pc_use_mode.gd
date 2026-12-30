extends Node

const Workspace = preload("workspace.gd")
const Board = preload("pc_editor_mode.gd")
const Pending = preload("pending_blocker.gd")
const Review = preload("capture_review_wizard.gd")
var connection
var quit_action: Callable
var closing = false
var data_root = "user://pc"
var fixture_atomic_adapter: Object = null
var ws
var ui
var layer
var review
var review_list
var review_rows = {}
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
var sync_error = ""
var components_ready = true
var preparing = false
var pending_action = ""
var prepare_status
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
var edit_night = false
var homes = {}
var published
var runtime = {}
var map_cameras = {}
var camera_home := ""
var interior_retakes := []
var window_retakes := []
const MapGeo = preload("map_geometry.gd")
const Furniture = preload("furniture_geometry.gd")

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
	components_ready = data_root!="user://pc" or OS.get_name()!="Windows"
	discover_homes()
	if data_root=="user://pc": connection = preload("mijia_connection.gd").new(self)
	open_home(homes.keys()[0])
	if not components_ready: prepare_components(true)

func request_components(operation):
	if components_ready: return true
	pending_action = operation
	if not is_instance_valid(prepare_status):
		prepare_status = ui.label_at(ui,"正在准备连接组件，可能需要几分钟，网络慢时更久。可继续使用其他功能",0,0,640,36,16)
		prepare_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP,Control.PRESET_MODE_KEEP_SIZE)
		prepare_status.position.y = 74
		prepare_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		prepare_status.z_index = 7
		prepare_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		prepare_status.add_theme_color_override("font_color",Color.WHITE)
		var background = StyleBoxFlat.new()
		background.bg_color = Color("#30251f")
		prepare_status.add_theme_stylebox_override("normal",background)
	if not preparing: prepare_components(false)
	return false

func prepare_components(check_only):
	preparing = true
	var args = ["-S",ProjectSettings.globalize_path("res://tools/pc_prepare.py")]
	if check_only: args.append("--check")
	var helper = OS.execute_with_pipe("python",args)
	var result = "python"
	if not helper.is_empty():
		while OS.is_process_running(helper.pid):
			await get_tree().create_timer(0.2).timeout
		result = helper.stdio.get_line().strip_edges()
	preparing = false
	if check_only and result=="missing" and pending_action:
		prepare_components(false)
		return
	if is_instance_valid(prepare_status):
		prepare_status.queue_free()
		prepare_status = null
	var operation = pending_action
	pending_action = ""
	if result!="ok":
		if not operation: return
		match result:
			"python","unsupported","": ui.notice("请检查 Python 3.12–3.14（64 位）及 PATH 后重试")
			"download": ui.notice("组件下载或校验失败，请检查网络和 pip 后再点一次")
			"storage": ui.notice("无法保存组件，请检查项目目录的写入权限和剩余空间后重试")
			_: ui.notice("组件安装失败，请检查 pip 和磁盘空间后再点一次")
		return
	components_ready = true
	connection.restore()
	if not link: start_sync()
	if not operation: return
	if editing or ui.modal.visible:
		ui.notice("组件已就绪，请返回后再点一次")
		return
	match operation:
		"pair": pair_phone()
		"account": account()
		"sync": sync_live()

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
			if loaded.ok:
				homes[id] = loaded.home.home_name
				shared.configure_home(id,int(loaded.home.map_version),data_root.path_join("published/homes").path_join(id))
			elif not connection and data_root!="user://pc": homes[id] = "本地家庭"
	if homes.is_empty(): homes["local"] = "本地家庭"

func _notification(what):
	if what==NOTIFICATION_APPLICATION_PAUSED: suspended = true
	if what==NOTIFICATION_APPLICATION_RESUMED: suspended = false
	if what==NOTIFICATION_WM_CLOSE_REQUEST and (not ws or can_exit()): get_tree().quit()

func set_night(value):
	if editing: edit_night = value
	else: use_night = value
	night = value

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
	if is_instance_valid(published) and is_instance_valid(published.labels):
		var anchor: Rect2 = published.labels.device_anchor(id)
		if anchor.has_area(): return anchor
	return Rect2(235,160,46,34)

func state_for(d):
	var id = d.device_key
	if not states.has(id): states[id] = {}
	return states[id]

var checks = {}
var waiting_for = {}
var messages = {}
var device_labels = {}

func device_metric(id,detail=false):
	var state = states.get(id,{})
	if state.get("offline",false): return "离线"
	var model = ws.find("device",id).get("model","")
	if model in CloudMiotTransport.APPLIANCES or model==CloudMiotTransport.SWITCH:
		var key = "temperature" if model in CloudMiotTransport.APPLIANCES else "on"
		if state.get(key)==null: return "状态未知"
		var sample = values.get_state(JSON.stringify([id,key]))
		var label = ("开" if state[key] else "关") if key=="on" else str(state[key]).trim_suffix(".0")+"°C"
		if model==CloudMiotTransport.HEATER: label = ("设定" if detail else "设")+label
		if sample.get("stale",true): label = "旧值 "+label
		if detail: return label+" "+sample.get("time","")
		return label.replace("旧值 ","旧 ")
	var slot = JSON.stringify([id,"on"])
	if pending_review.has(slot): return "待核对"
	var previous = values.get_state(slot)
	if previous.get("stale",false): return "陈旧 "+previous.time
	var kind = category(id)
	if kind=="curtain": return "%d%%"%state.current_position if state.get("current_position")!=null else "未知"
	if state.get("on")==null: return "未知"
	if not state.on: return "关"
	match kind:
		"ac": return "%d°C"%state.temperature if state.get("temperature")!=null else "未知"
		"lamp": return "%d%%"%state.brightness if state.get("brightness")!=null else "开"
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

var generation = 0
var locks = {}
var values = DeviceRuntimeStore.new()
var pending_review = {}
var polling = {}
var poll_queue = []
var next_poll = 0
const SlowPoll = preload("res://core/gateway/slow_poll.gd")
var home_schedulers = {}
var scheduler = SlowPoll.new()
var isolated = scheduler.isolated
var slow_busy = false
var next_round = 0
var next_slow = 9223372036854775807
var urgent = ""
# No model is trusted until the on-site datasource=2 comparison passes.
var verified_models = []
var suspended = false

func reset_requests(home_id=""):
	generation += 1
	checks.clear()
	waiting_for.clear()
	locks.clear()
	pending_review.clear()
	polling.clear()
	poll_queue.clear()
	if home_id=="":
		home_schedulers.clear()
		scheduler = SlowPoll.new()
	else:
		if not home_schedulers.has(home_id): home_schedulers[home_id] = SlowPoll.new()
		scheduler = home_schedulers[home_id]
	isolated = scheduler.isolated
	slow_busy = false
	next_round = 0
	next_slow = 9223372036854775807
	urgent = ""
	values.clear()
	next_poll = 0
	for device in messages.keys(): device_message(device)

func write_property(id,key,value):
	if editing or suspended or ws.pending() or ws.busy or locks.has(id): return
	var d = ws.find("device",id)
	if d.is_empty() or d.get("pending",false) or state_for(d).get("offline",false): return
	if connection and (connection.running or gateway.cloud.needs_login or not connection.writes_enabled or states[id].get("disconnected",true)): return
	var spec = d.get("properties",{}).get(key,{})
	if not spec.has_all(["siid","piid"]):
		ui.notice("设备缺少可写属性")
		ui.sync_property(id,key,states[id].get(key))
		return
	var prop = {"did":d.mijia_did,"siid":int(spec.siid),"piid":int(spec.piid),"value":value}
	if connection and not gateway.cloud.permits(CloudMiotTransport.SET,{"params":[prop]}): return
	var slot = JSON.stringify([id,key])
	var epoch = generation
	values.next_revision(slot)
	checks.erase(slot)
	pending_review.erase(slot)
	if waiting_for.has(id):
		checks.erase(waiting_for[id])
		waiting_for.erase(id)
	device_message(id)
	locks[id] = true
	var reply = await gateway.write_once(CloudMiotTransport.SET,{"params":[prop]},category(id))
	if epoch!=generation: return
	if connection and gateway.cloud.needs_login: next_poll = 0
	if reply.state!="unknown": locks.erase(id)
	var delays = [800,2500]
	if reply.success:
		display_value(id,key,value,"write")
	elif reply.accepted or reply.state=="unknown":
		delays = [3000,8000] if reply.verify_window_sec==8.0 else [roundi(reply.verify_window_sec*1000)]
		waiting_for[id] = slot
		device_message(id,"已发送，等待设备响应" if reply.accepted else "结果未知，正在核对")
	else:
		ui.notice("设备操作失败")
		ui.sync_property(id,key,states[id].get(key))
		return
	checks[slot] = {"id":id,"key":key,"prop":prop,"silent":reply.success,"start":Time.get_ticks_msec(),"delays":delays,"model":d.get("model","")}

func display_value(id,key,value,source):
	states[id][key] = value
	values.set_state(JSON.stringify([id,key]),{"value":value,"source":source,"time":Time.get_time_string_from_system(),"stale":source=="cache"})
	ui.sync_property(id,key,value)
	update_metrics(id)

func verify_due():
	var now = Time.get_ticks_msec()
	for slot in checks.keys():
		var job = checks[slot]
		var elapsed = now-job.start
		if elapsed>=10000:
			finish_check(slot,job,{},false)
		elif job.delays and elapsed>=job.delays[0]:
			job.delays.pop_front()
			read_check(slot,job,job.delays.is_empty())

func read_check(slot,job,last):
	var direct = not isolated.has(job.id)
	var read = await gateway.verify_readback(CloudMiotTransport.GET,job.prop,direct)
	if not is_same(checks.get(slot),job): return
	if Time.get_ticks_msec()-job.start>=10000:
		finish_check(slot,job,{},false)
	elif last or read.state=="confirmed":
		finish_check(slot,job,read,direct and job.model in verified_models)

func finish_check(slot,job,read,trusted):
	checks.erase(slot)
	var confirmed = read.get("state")=="confirmed"
	var actual = read.get("actual")
	if job.silent:
		poll_queue.clear()
		next_poll = 0
		if confirmed: return
		if not trusted or actual==null:
			pending_review[slot] = 0
			device_message(job.id,"待核对")
			update_metrics(job.id)
			return
	else:
		waiting_for.erase(job.id)
		locks.erase(job.id)
	if actual!=null: display_value(job.id,job.key,actual,"readback")
	device_message(job.id,"" if confirmed else "设备没确认，请查看实际状态",3500)

# Leave the fourth transport slot for a write or its verification.
const POLL_LIMIT = 3

func poll_due(card_only=false):
	var now = Time.get_ticks_msec()
	var regular = not card_only and now>=next_poll
	if not regular and not urgent: return
	if not connection or suspended or editing or not ws.live(): return
	var cloud = gateway.cloud
	if not cloud.allowed or cloud.cancelled or Time.get_ticks_msec()<cloud.retry_at: return
	if cloud.needs_login:
		urgent = ""
		for id in states:
			states[id].disconnected = true
			ui.sync_property(id,"on",states[id].get("on"))
		ui.notice("米家登录已过期，请重新同步")
		next_poll = 9223372036854775807
		return
	var slow_only = now>=next_slow and now<next_round
	if regular and (poll_queue.is_empty() or now>=next_round or slow_only):
		if not slow_only: next_round = now+5000
		next_slow = 9223372036854775807
		var queued = {}
		for job in poll_queue:
			for entry in job.items: queued[entry.slot] = true
		var entries = []
		for d in ws.home.devices:
			if d.pending or not cloud.allowed.has(d.mijia_did): continue
			var entry = poll_entry(d)
			if polling.has(entry.slot) or queued.has(entry.slot): continue
			var record = scheduler.records.get(entry.slot,{})
			if record.get("due",0)>now:
				next_slow = mini(next_slow,record.due)
				continue
			if slow_only and not record.get("mode",""): continue
			if pending_review.has(entry.slot) or d.room_id==room_id: entries.push_front(entry)
			else: entries.append(entry)
		poll_queue.append_array(scheduler.batches(entries,now))
	if urgent and not slow_busy and cloud.active.size()<POLL_LIMIT:
		var d = ws.find("device",urgent)
		urgent = ""
		if d and cloud.allowed.has(d.mijia_did):
			var entry = poll_entry(d)
			scheduler.register(entry)
			if not polling.has(entry.slot) and scheduler.records[entry.slot].invalid<2:
				for job in poll_queue:
					job.items = job.items.filter(func(e): return e.slot!=entry.slot)
				poll_batch({"items":[entry],"slow":true,"cache":false})
	if not regular: return
	for job in poll_queue.duplicate():
		if cloud.active.size()>=POLL_LIMIT or cloud.needs_login or now<cloud.retry_at: break
		if job.slow and slow_busy: continue
		poll_queue.erase(job)
		job.items = job.items.filter(func(e): return not polling.has(e.slot) and scheduler.records[e.slot].due<=now)
		if job.items: poll_batch(job)
	next_poll = mini(next_round,next_slow)
	if poll_queue: next_poll = mini(next_poll,now+250)

func poll_entry(d):
	var key = "temperature" if d.model in CloudMiotTransport.APPLIANCES else "on"
	return {"slot":JSON.stringify([d.device_key,key]),"id":d.device_key,"key":key,"model":d.model,
		"prop":CloudMiotTransport.read_property(d.model).merged({"did":d.mijia_did})}

func poll_batch(job):
	var epoch = generation
	var params = []
	if job.slow: slow_busy = true
	for entry in job.items:
		var slot = entry.slot
		polling[slot] = job
		entry.revision = values.revision(slot)
		entry.protected_write = checks.has(slot) or locks.has(entry.id)
		scheduler.records[slot].cache = false
		params.append(entry.prop)
	job.started = Time.get_ticks_msec()
	var response = await gateway.read_batch(params,false,job.cache)
	if generation!=epoch: return
	var now = Time.get_ticks_msec()
	if job.slow: slow_busy = false
	var hard = now-job.started>=CloudMiotTransport.HARD_TIMEOUT*1000 or response.get("timeout",false)
	var top = MiHomeGateway.response_code(response.get("code"))
	var rows = []
	for entry in job.items:
		polling.erase(entry.slot)
		var row = MiHomeGateway.matching(response,entry.prop) if top==0 and not hard else {}
		if job.cache:
			if valid_sample(entry,row) and not values.get_state(entry.slot) and states.get(entry.id,{}).get(entry.key)==null:
				state_for(ws.find("device",entry.id))
				display_value(entry.id,entry.key,row.value,"cache")
			continue
		if not MiHomeGateway.usable_source(response) or not MiHomeGateway.usable_source(row): row = {}
		if MiHomeGateway.response_code(row.get("code"))==0 and not valid_sample(entry,row): row = {}
		rows.append(row)
		if not response.get("blocked",false): merge_poll(entry,row,top!=0 or hard)
	if job.cache:
		poll_queue.push_front({"items":job.items,"slow":true,"cache":false})
		next_poll = 0
	elif not response.get("blocked",false) and top!=429:
		scheduler.finish(job.items,rows,now-job.started,now,hard)
		for entry in job.items:
			var due = scheduler.records[entry.slot].due
			if due>now: next_slow = mini(next_slow,due)
		next_poll = mini(next_poll,next_slow)

func valid_sample(entry,row):
	if MiHomeGateway.response_code(row.get("code"))!=0: return false
	var value = row.get("value")
	if entry.get("key")=="temperature": return (value is float or value is int) and is_finite(value)
	return value is bool

func merge_poll(entry,row,disconnected=false):
	var slot = entry.slot
	var id = entry.id
	if entry.revision!=values.revision(slot) or entry.protected_write or checks.has(slot) or locks.has(id): return
	var state = state_for(ws.find("device",id))
	var code = MiHomeGateway.response_code(row.get("code"))
	var valid = valid_sample(entry,row) and MiHomeGateway.usable_source(row)
	var offline = MiHomeGateway.ERROR_POLICIES.get(code)=="offline"
	state.disconnected = disconnected or gateway.cloud.needs_login or code==-704010000
	if valid or offline:
		state.offline = offline
		if pending_review.has(slot): device_message(id)
		pending_review.erase(slot)
		if valid:
			display_value(id,entry.get("key","on"),row.value,"poll")
			return
	elif pending_review.has(slot):
		pending_review[slot] += 1
		if pending_review[slot]<3:
			ui.sync_property(id,"on",state.get("on"))
			return
		pending_review.erase(slot)
		device_message(id)
	var previous = values.get_state(slot)
	if previous:
		previous.stale = true
		values.set_state(slot,previous)
	ui.sync_property(id,"on",state.get("on"))
	update_metrics(id)

func open_home(id):
	if ws and ws.home.home_id!=id: camera_home = ""
	selected = ""
	placing = ""
	location = []
	target = ""
	reading = false
	editing = false
	reset_requests(id)
	if connection: connection.select_home(id)
	ws = Workspace.new(data_root,id,fixture_atomic_adapter)
	ws.home.home_name = homes[id]
	if not runtime.has(id): runtime[id] = {}
	states = runtime[id]
	if connection:
		for state in states.values(): state.disconnected = true
	shared.homes.merge(ws.server.homes,true)
	ws.server = shared
	if components_ready and not link and data_root=="user://pc": start_sync()
	review = Review.new(ws)
	review.scan()
	interior_retakes = review.recover_interiors()
	window_retakes = []
	room_id = ws.rooms()[0].room_id
	refresh()
	if ws.recovered:
		var rec = ws.recovery
		var utc = Time.get_unix_time_from_datetime_string(rec.recovered_at_utc.trim_suffix("Z"))
		ui.recovered(Time.get_time_string_from_unix_time(utc+28800).left(5),rec.room_count,rec.furniture_count,rec.device_count)

func _process(delta):
	if closing: return
	if polling:
		var now = Time.get_ticks_msec()
		for job in polling.values():
			if not job.get("suspect",false) and now-job.started>scheduler.soft_ms: job.suspect = true
	if checks and not suspended: verify_due()
	for device in messages.keys():
		var expiry = messages[device].until
		if expiry and Time.get_ticks_msec()>=expiry: device_message(device)
	if not ws or ws.busy or (connection and connection.running): return
	poll_due()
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
		var old = review.queue.map(func(r): return r.digests)
		review.scan()
		if old!=review.queue.map(func(r): return r.digests): refresh()

func can_exit():
	if closing: return false
	if not ws: return true
	if connection and connection.running: connection.cancel()
	if ws.busy or (ws.pending() and not ws.live()): return false
	if ws.failed:
		destination = "close"
		return ui.request_exit(false,true)
	if editing or (ws.home.has_unpublished_user_edits and not ws.live()):
		ui.dialog("退出应用","保存当前家庭的改动？" if ws.pending() else "保存并发布当前家庭的改动？",["保存并退出","取消","不保存退出"])
		return false
	ws.store.release_editor_lock(ws.home.home_id)
	return true

func action(key):
	match key:
		"取消配对":
			link.cancel()
			pin_label = null
		"同步设备","扫码登录","导入本机会话":
			if connection: await connection.connect_account(key)
			else: await sync_devices()
		"取消连接": connection.cancel()
		"退出米家": ui.dialog("退出米家","删除本机保存的米家登录会话？",["确认退出米家","取消"])
		"确认退出米家": connection.logout()
		"切为只读","允许控制":
			connection.writes_enabled = key=="允许控制"
			gateway.cloud.writes_enabled = connection.writes_enabled
			if ui.selected: ui.show_card()
			ui.notice("已允许控制" if connection.writes_enabled else "已切为只读")
		"重试连接": await connection.connect_account(connection.last_mode)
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
				if not editing:
					ws.before_edit = ws.home.duplicate(true)
				if not editing and ws.home.undo_stack.get("system_dirty",false) and not ws.home.has_unpublished_user_edits and ws.pending().is_empty():
					if not await ws.publish(): ui.dialog("发布失败","已保留本地改动",["重试发布"])
				refresh()
		"放弃改动并退出":
			ws.store.release_editor_lock(ws.home.home_id)
			open_home(ws.home.home_id)
			await leave(destination)
		"不保存退出":
			if closing: return
			if not ws.discard_edits():
				ui.dialog("无法放弃改动","已保留当前草稿",["取消"])
				return
			closing = true
			ws.store.release_editor_lock(ws.home.home_id)
			if quit_action.is_valid(): quit_action.call()
			else: get_tree().quit()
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
	if not editing:
		ws.before_edit = ws.home.duplicate(true)
	if not editing and ws.pending().is_empty() and not ws.home.has_unpublished_user_edits:
		if await ws.publish(): ui.notice("设备位置已确认，手机打开后更新地图")
		else: ui.dialog("发布失败","已保留本地改动",["重试发布"])
	refresh()

func leave(to=""):
	if ws.busy or (ws.pending() and not ws.live()): return
	destination = to
	if ws.failed:
		ui.request_exit(false,true)
		return
	if not (ws.save() if ws.pending() else await ws.publish()):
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
	else:
		ws.before_edit = ws.home.duplicate(true)
		refresh()

func enter():
	var notice := ""
	if not editing and not ws.failed:
		ws.before_edit = ws.home.duplicate(true)
		ws.migrate_furniture()
		if not ws.failed: notice = ws.repair_room_joins()
		if not ws.failed: window_retakes = review.recover_windows()
	editing = true
	refresh()
	if ws.failed: ui.notice("自动保存失败")
	elif notice!="": ui.notice(notice)

func room_index():
	for i in ws.rooms().size():
		if ws.rooms()[i].room_id==room_id: return i
	return 0

func refresh():
	if is_instance_valid(layer):
		remove_child(layer)
		layer.queue_free()
	ui.select("")
	var desired = edit_night if editing else use_night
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
	if editing or (last_pending and ws.live()):
		board = Board.new()
		board.pc = self
		ui.put(layer,board,226,74,1048,570)
		board.configure_camera()
	elif not last_pending:
		published = preload("published_map.gd").new()
		published.name = "PublishedMap"
		ui.put(layer,published,226,74,1048,570)
		published.setup(self)
	if last_pending and (not ws.live() or placing):
		Pending.show(self)
		if ws.live(): ui.button(layer,"取消放置",40,20,130,36,cancel_placement)
		return
	var bar = ui.panel(layer,16,14,1248,50)
	var pick = ui.put(bar,OptionButton.new(),10,7,154,36)
	pick.add_theme_stylebox_override("normal",ui.wood.box("sunken",4,0))
	pick.add_theme_color_override("font_color",ui.wood.tone("ink"))
	for title in homes.values(): pick.add_item(title)
	pick.select(homes.keys().find(ws.home.home_id))
	pick.item_selected.connect(func(i):
		destination = homes.keys()[i]
		if editing: ui.dialog("切换家庭","保存当前家庭的改动？" if ws.pending() else "保存并发布当前家庭的改动？",["确认切换","取消"])
		else: leave(destination))
	ui.button(bar,"夜晚" if night else "白天",176,7,78,36,func(): ui.flip(); refresh())
	ui.button(bar,"%d 个房间待核对"%review.queue.size(),266,7,164,36,show_review).disabled = review.queue.is_empty()
	if editing:
		if interior_retakes.is_empty() and window_retakes.is_empty(): ui.label_at(bar,"编辑中  ·  5 厘米",458,7,156,36,15)
		ui.button(bar,"撤销",692,7,92,36,history.bind(false))
		ui.button(bar,"重做",790,7,92,36,history.bind(true))
		ui.button(bar,"返回使用",972,7,118,36,leave)
		ui.button(bar,"完成编辑",1098,7,140,36,leave,"accent")
		tools()
	else:
		if connection: ui.button(bar,"同步设备",554,7,118,36,sync_live)
		ui.button(bar,"连接米家" if connection else "米家账号",684,7,118,36,account)
		ui.button(bar,"精简动画" if reduced else "完整动画",816,7,110,36,func(): set_reduced(not reduced); refresh())
		ui.button(bar,"配对手机",937,7,142,36,pair_phone)
		ui.button(bar,"进入编辑",1098,7,140,36,enter,"accent")
	sidebar()
	if ws.failed: ui.notice("自动保存失败")
	if reading: draw_review()
	elif not interior_retakes.is_empty() or not window_retakes.is_empty():
		var retakes := interior_retakes.duplicate()
		for name in window_retakes:
			if not name in retakes: retakes.append(name)
		var message := "请重拍 "+"、".join(retakes)
		var width := 250 if editing else 112
		var prompt: Label = ui.label_at(bar,message,434,7,width,36,13)
		prompt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		prompt.size.x = width
		prompt.mouse_filter = Control.MOUSE_FILTER_PASS
		prompt.tooltip_text = message

func sync_live():
	if not request_components("sync"): return
	if gateway.credentials: await connection.connect_account("同步设备")
	else: account()

func account():
	if not request_components("account"): return
	if connection:
		var options = ["扫码登录","导入本机会话","同步设备"]
		if gateway.credentials:
			options.append("切为只读" if connection.writes_enabled else "允许控制")
			options.append("退出米家")
		ui.dialog("连接米家","已连接" if gateway.credentials else "尚未登录",options+["取消"])
		return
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
	var kinds := ["device","opening","furniture","fixture"] if editing else ["device"]
	var by_room := {}
	for t in kinds:
		for item in ws.items(t):
			if not by_room.has(item.room_id): by_room[item.room_id] = []
			by_room[item.room_id].append({"kind":t,"item":item})
	var rooms: Array = ws.rooms().duplicate()
	if by_room.has(""): rooms.append({"room_id":"","name":"未分配设备"})
	for r in rooms:
		var rows: Array = by_room.get(r.room_id,[])
		var title: String = r.name if r.room_id==room_id else "%s · %d"%[r.name,rows.size()]
		var b = ui.button(list,title,0,0,166,36,focus_room.bind(r.room_id),"sunken",15,0)
		b.custom_minimum_size = Vector2(166,36)
		b.clip_text = true
		if r.room_id!=room_id: continue
		var ordered := rows.filter(func(row): return row.item.get("pending",false))
		ordered.append_array(rows.filter(func(row): return not row.item.get("pending",false)))
		for row in ordered:
			var item: Dictionary = row.item
			var t: String = row.kind
			var id: String = item[ws.keys[t]]
			var btn = ui.button(list,("待放置 · " if item.get("pending",false) else "")+item.name,0,0,166,38,choose.bind(t,id),"accent" if id==selected else "surface",14,0)
			btn.custom_minimum_size = Vector2(166,38)
			btn.clip_text = true
			if not editing and not item.get("pending",false):
				btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
				var label = ui.label_at(btn,device_metric(id),98,0,64,38,13,"sub")
				label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
				label.mouse_filter = Control.MOUSE_FILTER_IGNORE
				device_labels[id] = label

func active_map():
	return board if is_instance_valid(board) else published

func focus_room(id):
	var map = active_map()
	if is_instance_valid(map) and is_instance_valid(map.labels): map.focus_map_room(id)
	if placing: return
	room_id = id
	selected = ""
	refresh()

func clear_notice():
	ui.timer.stop()
	if ui.fade: ui.fade.kill()
	ui.toast.hide()

func cancel_placement():
	placing = ""
	location = []
	editing = resume_editing
	refresh()

func choose(t,id,_point=Vector2.ZERO):
	var item = ws.find(t,id)
	if t=="device" and item.get("pending",false):
		resume_editing = editing
		editing = true
		placing = id
		target = "" if item.get("unassigned",false) else item.room_id
		refresh()
		return
	if editing:
		selected = id
		kind = t
		room_id = item.room_id
		refresh()
	elif t=="device" and not item.is_empty() and not ws.pending():
		clear_notice()
		state_for(item)
		ui.select(id)
		if is_instance_valid(published) and is_instance_valid(published.labels): published.labels.relayout()
		if connection and (item.model in CloudMiotTransport.APPLIANCES or scheduler.records.get(JSON.stringify([id,"on"]),{}).get("mode")=="origin"):
			urgent = id
			poll_due(true)

func tools():
	var dock = ui.panel(layer,238,650,1026,54)
	var labels = ["门","窗","家具","灯具","设备"]
	var has_room: bool = not ws.find("room",room_id).is_empty()
	for i in labels.size():
		if ws.live() and i==4: continue
		var add = add_item.bind(["opening","opening","furniture","fixture","device"][i],labels[i])
		ui.button(dock,"＋ "+labels[i],8+i*110,9,102,36,choose_furniture if i==2 else add).disabled = not has_room
	ui.button(dock,"旋转",604,9,92,36,rotate_item).disabled = selected==""
	ui.button(dock,"删除",704,9,92,36,remove_item).disabled = selected==""
	if selected!="" and kind=="device":
		ui.button(dock,"控制灯具开关",814,9,200,36,bind_menu,"accent")
	elif selected!="" and kind=="opening":
		var id: String = selected
		var opening: Dictionary = ws.find("opening",id)
		ui.label_at(dock,"宽",814,9,24,36,15)
		var width = ui.put(dock,LineEdit.new(),840,9,70,36)
		width.text = str(int(opening.get("width_cm",90)))
		width.focus_mode = Control.FOCUS_ALL
		width.add_theme_stylebox_override("normal",ui.wood.box("sunken",4,1))
		width.add_theme_color_override("font_color",ui.wood.tone("ink"))
		ui.label_at(dock,"厘米",918,9,44,36,15)
		var save_width = func():
			var value: String = width.text.strip_edges()
			var current := int(ws.find("opening",id).get("width_cm",90))
			if value.is_valid_int() and int(value)==current:
				width.text = str(current)
				return
			var minimum: int = ws.MIN_OPENING_WIDTH_CM
			var maximum: int = ws.opening_width_limit(id)
			if not value.is_valid_int():
				ui.notice("请输入整数厘米")
			elif int(value)<minimum or int(value)>maximum:
				ui.notice("宽度需为 %d–%d 厘米"%[minimum,maximum] if maximum>=minimum else "墙段太短")
			else:
				ws.resize_opening(id,int(value))
			width.text = str(int(ws.find("opening",id).get("width_cm",90)))
			if is_instance_valid(board):
				board.labels.relayout()
				board.queue_redraw()
		width.text_submitted.connect(func(_text): width.release_focus())
		width.focus_exited.connect(save_width)

	elif selected!="" and kind=="furniture":
		var item: Dictionary = ws.find("furniture",selected)
		if not item.is_empty():
			dimension_field(dock,selected,"w","宽",814)
			dimension_field(dock,selected,"d","深",900)
			ui.label_at(dock,"厘米",986,9,40,36,15)

func dimension_field(dock: Control,id: String,axis: String,title: String,x: float):
	ui.label_at(dock,title,x,9,24,36,15)
	var field: LineEdit = ui.put(dock,LineEdit.new(),x+24,9,56,36)
	field.name = "FurnitureWidth" if axis=="w" else "FurnitureDepth"
	field.add_theme_stylebox_override("normal",ui.wood.box("sunken",4,1))
	field.add_theme_color_override("font_color",ui.wood.tone("ink"))
	field.text = str(int(Furniture.typed(ws.find("furniture",id)).size_cm[axis]))
	field.text_submitted.connect(func(_text): field.release_focus())
	field.focus_exited.connect(func():
		var item: Dictionary = ws.find("furniture",id)
		if item.is_empty(): return
		var value := field.text.strip_edges()
		if value.is_valid_int() and int(value)!=int(Furniture.typed(item).size_cm[axis]):
			if not ws.resize_furniture(id,axis,int(value)): ui.notice("房间放不下")
		var current: Dictionary = Furniture.typed(ws.find("furniture",id))
		field.text = str(int(current.size_cm[axis]))
		if is_instance_valid(board):
			board.labels.relayout()
			board.queue_redraw())
	field.gui_input.connect(func(event):
		if event is InputEventKey and event.pressed and event.keycode in [KEY_UP,KEY_DOWN]:
			var value := int(field.text) if field.text.is_valid_int() else int(Furniture.typed(ws.find("furniture",id)).size_cm[axis])
			field.text = str(Furniture.size_axis(value+(Furniture.STEP_CM if event.keycode==KEY_UP else -Furniture.STEP_CM)))
			field.accept_event())

func choose_furniture():
	for child in ui.modal.get_children(): child.queue_free()
	ui.modal.show()
	var size := Vector2(300,244)
	var pos: Vector2 = (ui.size-size)*0.5
	var panel = ui.panel(ui.modal,pos.x,pos.y,size.x,size.y)
	ui.label_at(panel,"添加家具",18,18,264,24,16)
	var i := 0
	for type in Furniture.TYPES:
		var title: String = Furniture.TYPES[type][0]
		var choose = func():
			if type=="other":
				name_furniture()
			else:
				ui.modal.hide()
				add_item("furniture",title,type)
		ui.button(panel,title,18+(i%3)*90,52+floori(i/3.0)*44,84,36,choose)
		i += 1
	ui.button(panel,"取消",18,186,264,36,ui.modal.hide)

func name_furniture():
	ui.dialog("添加家具","",["取消"])
	var panel = ui.modal.get_children().back()
	var field = ui.put(panel,LineEdit.new(),18,50,264,38)
	field.placeholder_text = "家具名称"
	field.max_length = 32
	field.grab_focus()
	var save = func():
		var title = field.text.strip_edges()
		if title:
			ui.modal.hide()
			add_item("furniture",title,"other")
	ui.button(panel,"添加",176,10,104,32,save,"accent")
	field.text_submitted.connect(func(_text): save.call())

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

func add_item(t,title,furniture_type := ""):
	var r = ws.find("room",room_id)
	if r.is_empty(): return
	var center = Vector2.ZERO
	for p in r.polygon_cm: center+=Vector2(p[0],p[1])
	center/=r.polygon_cm.size()
	var obj = ws.create(t,room_id,title,[snappedi(center.x,5),snappedi(center.y,5)])
	if t=="furniture":
		obj = Furniture.place(Furniture.typed(obj,furniture_type),center,r,MapGeo.walls_for(ws.home.floors[0]))
		if obj.is_empty():
			ui.notice("房间放不下")
			return
	if t=="opening":
		var hit := MapGeo.nearest(MapGeo.walls_for(ws.home.floors[0]),center,room_id,INF)
		if hit.is_empty(): return
		obj.position_cm = MapGeo.cm(MapGeo.fit_center(hit,obj.width_cm))
		obj.type = "door" if title=="门" else "window"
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
	if reading:
		review.scan()
		reading = not review.queue.is_empty()
	refresh()

func _input(event):
	if closing or not ws or not event is InputEventKey or not event.pressed or event.echo: return
	if ui.modal.visible:
		if event.keycode==KEY_ESCAPE:
			if connection and connection.running: ui.finish("取消连接")
			elif is_instance_valid(pin_label): ui.finish("取消配对")
			else: ui.modal.hide()
			get_viewport().set_input_as_handled()
		return
	var key: int = event.keycode
	if not reading and not event.ctrl_pressed and not event.alt_pressed and key in [KEY_MINUS,KEY_KP_SUBTRACT,KEY_0,KEY_KP_0,KEY_PLUS,KEY_KP_ADD,KEY_EQUAL]:
		var focus := get_viewport().gui_get_focus_owner()
		var map = active_map()
		if not focus is LineEdit and not focus is TextEdit and is_instance_valid(map) and is_instance_valid(map.labels) and not ws.busy:
			if key in [KEY_0,KEY_KP_0]: map.fit_house()
			else: map.zoom_steps(-1 if key in [KEY_MINUS,KEY_KP_SUBTRACT] else 1)
			get_viewport().set_input_as_handled()
		return
	if placing or (ws.pending() and not ws.live()) or ws.busy:
		get_viewport().set_input_as_handled()
		return
	if event.keycode==KEY_ESCAPE:
		if reading:
			reading = false
			refresh()
		elif editing: leave()
	elif editing:
		var focus := get_viewport().gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit: return
		if event.ctrl_pressed and event.keycode in [KEY_Z,KEY_Y]: history(event.shift_pressed or event.keycode==KEY_Y)
		elif event.keycode==KEY_DELETE: remove_item()
		elif event.keycode==KEY_R: rotate_item()

func show_review():
	reading = true
	enter()

func select_scan(index):
	var chosen = review.queue.pop_at(index)
	review.queue.push_front(chosen)
	review.reset()
	refresh()

func review_status(raw):
	if raw.get("unclosed",false): return "墙太少，无法生成房间，请重新拍摄"
	if raw.replaces: return "重拍待确认"+("，已自动补全轮廓" if raw.get("autoclosed",false) else "")
	return "已自动补全轮廓，待核对" if raw.get("autoclosed",false) else "拍好待核对"

func draw_review():
	var raw = review.queue[0]
	var p = ui.panel(layer,284,90,824,536)
	ui.label_at(p,raw.name+"  ·  "+review_status(raw),22,14,500,36,16)
	ui.button(p,"关闭",690,14,110,36,func(): reading=false; refresh())
	ui.button(p,"参考预览",536,14,138,36,show_preview.bind(p,raw.capture))
	var furniture = raw.get("furniture",[])
	var doors = raw.get("doors",[])
	var passages = doors.filter(func(d): return d.get("passage",false)).size()
	var gaps = review.missing()
	review_rows.clear()
	if not raw.get("unclosed",false):
		var title = ("数量已确认" if review.counted else "数量对吗？点一下确认")+" · 家具 %d 件 · 门 %d 扇"%[furniture.size(),doors.size()-passages]
		if passages: title += " · 门洞 %d 处"%passages
		if not raw.get("windows",[]).is_empty(): title += " · 窗 %d 扇"%raw.windows.size()
		review_rows[["count",0]] = check(p,title,22,66,review.counted,func(): review.counted = not review.counted; refresh())
	var top = review_list.scroll_vertical if is_instance_valid(review_list) and review_list.get_meta("scan")==raw.digests else 0
	var sc = ui.put(p,ScrollContainer.new(),22,116,474,292)
	sc.set_meta("scan",raw.digests)
	review_list = sc
	var list = VBoxContainer.new()
	sc.add_child(list)
	for index in review.queue.size():
		var row = review.queue[index]
		var choice = ui.button(list,row.name+" · "+review_status(row),0,0,460,36,select_scan.bind(index),"sunken" if index==0 else "surface")
		choice.custom_minimum_size = Vector2(460,36)
	if raw.get("unclosed",false): return
	for i in furniture.size():
		var f = furniture[i]
		if not f.get("uncertain",false): continue
		review_rows[["furniture",i]] = check(list,f.name+"  ·  确认位置 "+str(f.position_cm),0,0,review.confirmed.has(i),confirm_object.bind(i,f.position_cm))
	var kept = review.kept_doors()
	var choices = review.door_targets()
	for i in doors.size():
		var passage = doors[i].get("passage",false)
		var line = door_row(list,("门洞 %d（可能是门）" if passage else "门 %d")%(i+1))
		if kept.has(i) and not passage:
			ui.label_at(line,"沿用原有的门",0,0,320,36).custom_minimum_size = Vector2(320,36)
			continue
		var options = [["请选择通向哪里",null]]
		for choice in choices: options.append([choice.label,choice])
		options += [["通向室外（入户门、阳台门）","outside"],["先不连接（屋内小门，或隔壁房间还没添加）","later"]]
		if passage:
			if review.kept_doors(i).has(i): options = [["沿用原有的门","reuse"]]
			options.append(["这不是门，忽略","ignore"])
		var way = "reuse" if kept.has(i) else review.door_way(i)
		var current = func(value): return review.targets.get(i)==value.id and review.anchors.get(i,[])==value.anchor if value is Dictionary else value==way
		review_rows[["door",i]] = answer(line,options,current,["door",i] not in gaps,door_choice.bind(i))
	var spare = review.loose_doors()
	for i in spare.size():
		var id = spare[i].opening_id
		var way = "室外" if spare[i].get("leads_outside",false) else ws.find("room",review.open_loop(spare[i]).get("target_room_id","")).get("name","")
		var options = [["没有对上，请选择保留或删除",null],["保留"+("（通往%s）"%way if way else ""),true],["删除",false]]
		review_rows[["loose",id]] = answer(door_row(list,"旧门 %d"%(i+1)),options,func(value): return value==review.loose.get(id),["loose",id] not in gaps,loose_choice.bind(id))
	# The bar learns its range a frame later. Set it now so the list does not jump to the top first.
	sc.get_v_scroll_bar().max_value = list.get_combined_minimum_size().y
	sc.scroll_vertical = top
	if raw.fallback:
		var sketch = ui.put(p,Control.new(),504,120,292,260)
		sketch.draw.connect(draw_alignment.bind(sketch,raw))
		ui.label_at(p,"对齐旧房间  ·  微调 5 厘米" if raw.replaces else "门洞吸附  ·  微调 5 厘米",22,420,220,36)
		for i in 4: ui.button(p,["←","→","↑","↓"][i],254+48*i,420,44,36,nudge.bind(i))
		ui.label_at(p,str(review.offset),470,420,160,36)
		ui.button(p,"旋转 90 度",600,420,200,36,func(): review.rotate(); refresh())
		var hints = []
		if raw.get("autoclosed",false): hints.append("实线为拍到的墙，虚线为自动补全，浅线为已忽略的墙")
		if raw.replaces:
			var count = review.strays().size()
			hints.append("浅色区域为旧房间"+("，空心圆为没有对上的旧门" if spare else "")+("，%d 件物品超出新轮廓，将移到墙边"%count if count else ""))
			if raw.get("unsure",false): hints.append("方向无法自动判断，请核对，不对时点「旋转 90 度」")
		for i in hints.size(): ui.label_at(p,hints[i],22,460+i*24,570,24,14,"accent" if hints[i].begins_with("方向") else "ink")
	if gaps: ui.label_at(p,"还差 %d 项"%gaps.size(),600,456,200,24,14,"accent").horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.button(p,"确认替换旧房间" if raw.replaces else "确认纳入房屋",600,480,200,36,accept_review,"surface" if gaps else "accent")

# Two looks for every answer on this page: still open, or settled.
func mark(control,done,margin):
	var box = ui.wood.box("sunken" if done else "surface",4,2)
	box.content_margin_left = margin
	if not done: box.border_color = ui.wood.tone("accent")
	for key in ["normal","hover","pressed","hover_pressed"]: control.add_theme_stylebox_override(key,box)
	for key in ["","focus_","hover_","pressed_","hover_pressed_"]: control.add_theme_color_override("font_"+key+"color",ui.wood.tone("ink"))

func check(parent,title,x,y,done,fn):
	var b = ui.button(parent,title,x,y,460,36,fn)
	b.custom_minimum_size = Vector2(460,36)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	mark(b,done,34)
	var tick = ui.put(b,Panel.new(),10,10,16,16)
	tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tick.add_theme_stylebox_override("panel",ui.wood.box("accent" if done else "surface",2,2))
	if done:
		var sign = ui.label_at(tick,"✓",0,0,16,16,12,"contrast")
		sign.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		sign.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return b

func door_row(list,title):
	var line = HBoxContainer.new()
	line.custom_minimum_size = Vector2(460,36)
	line.add_theme_constant_override("separation",8)
	list.add_child(line)
	ui.label_at(line,title,0,0,132,36).custom_minimum_size = Vector2(132,36)
	return line

func answer(line,options,current,done,fn):
	var picker = OptionButton.new()
	line.add_child(picker)
	picker.custom_minimum_size = Vector2(320,36)
	picker.clip_text = true
	mark(picker,done,10)
	picker.add_theme_constant_override("modulate_arrow",1)
	for i in options.size():
		picker.add_item(options[i][0])
		picker.set_item_metadata(i,options[i][1])
		if options[i][1]!=null and current.call(options[i][1]): picker.select(i)
	picker.item_selected.connect(func(i): fn.call(picker.get_item_metadata(i)))
	return picker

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
	if not review.confirmed.erase(i): review.confirm(i,pos)
	refresh()

func door_choice(way,i):
	if way is Dictionary: review.connect_door(i,way.id,way.anchor)
	else: review.leave_door(i,way if way else "")
	refresh()

func loose_choice(keep,id):
	if keep==null: review.loose.erase(id)
	else: review.loose[id] = keep
	refresh()

func draw_alignment(canvas,raw):
	var shapes = [raw.polygon_cm.map(review.shifted)]
	for id in review.targets.values():
		var target_room = ws.find("room",id)
		if target_room and not target_room.get("placeholder",false): shapes.append(target_room.polygon_cm)
	var old = ws.find("room",raw.room_id).get("polygon_cm",[]) if raw.replaces else []
	if old: shapes.append(old)
	var rect = Rect2(Vector2(shapes[0][0][0],shapes[0][0][1]),Vector2.ZERO)
	for shape in shapes:
		for p in shape: rect = rect.expand(Vector2(p[0],p[1]))
	var scale_factor = minf(260/rect.size.x,220/rect.size.y)
	var point = func(p): return canvas.size/2+(Vector2(p[0],p[1])-rect.get_center())*scale_factor
	if old: canvas.draw_colored_polygon(PackedVector2Array(shapes.pop_back().map(point)),Color(ui.wood.tone("line"),0.2))
	for shape in shapes:
		var points = PackedVector2Array(shape.map(point))
		points.append(points[0])
		if raw.get("autoclosed",false) and is_same(shape,shapes[0]):
			for i in points.size()-1: canvas.draw_dashed_line(points[i],points[i+1],ui.wood.tone("accent"),3,8)
		else: canvas.draw_polyline(points,ui.wood.tone("line"),2)
	if raw.get("autoclosed",false):
		var outline = raw.polygon_cm.map(func(p): return Vector2(p[0],p[1]))
		for w in raw.walls:
			var middle = Vector2(w[0]+w[2],w[1]+w[3])/2
			var used = review.nearest_edge(outline,middle).distance_to(middle)<=review.JOIN_CM
			canvas.draw_line(point.call(review.shifted([w[0],w[1]])),point.call(review.shifted([w[2],w[3]])),
				ui.wood.tone("ink") if used else Color(ui.wood.tone("ink"),0.35),4 if used else 2)
	for i in raw.get("doors",[]).size():
		var position = point.call(review.shifted(raw.doors[i].position_cm))
		if review.anchors.has(i) and not raw.replaces:
			var goal = point.call(review.anchors[i])
			canvas.draw_rect(Rect2(goal-Vector2(9,9),Vector2(18,18)),ui.wood.tone("focus"))
			canvas.draw_line(goal,position,ui.wood.tone("accent"),2)
		var tint = Color(ui.wood.tone("ink"),0.35) if review.exits.get(i)=="ignore" else ui.wood.tone("accent")
		if raw.doors[i].get("passage",false): canvas.draw_rect(Rect2(position-Vector2(6,6),Vector2(12,12)),tint,false,2)
		else: canvas.draw_circle(position,6,tint)
		canvas.draw_string(ui.wood.default_font,position+Vector2(8,-7),str(i+1),HORIZONTAL_ALIGNMENT_LEFT,-1,13,ui.wood.tone("ink"))
	for door in review.loose_doors(): canvas.draw_arc(point.call(door.position_cm),6,0,TAU,20,ui.wood.tone("accent"),2)
	for window in raw.get("windows",[]):
		canvas.draw_line(point.call(review.shifted(window.a)),point.call(review.shifted(window.b)),Color("68a8a4"),3,true)

func nudge(i):
	review.nudge([-5,5,0,0][i],[0,0,-5,5][i])
	refresh()

func missing_text(gaps):
	var texts = {"count":"请先点一下确认数量","furniture":"还有 %d 件家具没确认位置","door":"还有 %d 处门没选通向哪里","loose":"还有 %d 扇原来的门没选保留还是删除"}
	var parts = []
	for part in texts:
		var count = gaps.filter(func(gap): return gap[0]==part).size()
		if count: parts.append(texts[part].replace("%d",str(count)))
	if parts.size()==1: return parts[0]
	return "还差 %d 项："%gaps.size()+"；".join(parts.slice(0,3))+("等" if parts.size()>3 else "")

func accept_review():
	var gaps = review.missing()
	if gaps:
		ui.notice(missing_text(gaps))
		var first = review_rows[gaps[0]]
		if review_list.is_ancestor_of(first): review_list.ensure_control_visible(first)
		first.grab_focus()
		return
	var name: String = review.queue[0].name
	var ok = await review.accept()
	if ok:
		interior_retakes.erase(name)
		window_retakes.erase(name)
	reading = (ok or reading) and not review.queue.is_empty()
	refresh()
	if not ok: ui.notice(review.problem)
	elif review.moved: ui.notice("%d 件物品超出新轮廓，已移到墙边，请核对"%review.moved)

func start_sync():
	link = preload("pc_sync.gd").new()
	add_child(link)
	link.storage_failed.connect(func():
		ui.modal.hide()
		pin_label = null
		ui.notice("未能保存手机凭据，请检查 Windows 凭据管理器后重新扫码"))
	if not link.start(ws,data_root!="user://pc"):
		sync_error = link.startup_error
		link.queue_free()
		link = null

func pair_phone():
	if not request_components("pair"): return
	if not link: start_sync()
	if not link:
		ui.notice(sync_error)
		return
	var names = {}
	for r in ws.rooms(): names[r.room_id] = r.name
	var qr = link.begin(ws.home.home_id,names)
	if not qr:
		ui.notice("二维码生成失败，请检查二维码组件和房间数量后重试")
		return
	var p = show_qr(qr,"配对手机","取消配对")
	pin_label = ui.label_at(p,"等待手机扫码",20,548,510,44,24)
	pin_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

func show_qr(qr,title,cancel_label):
	for child in ui.modal.get_children(): child.queue_free()
	ui.modal.show()
	var p = ui.panel(ui.modal,365,32,550,656)
	ui.modal.hidden.connect(p.queue_free,CONNECT_ONE_SHOT)
	ui.label_at(p,title,22,12,504,32,16)
	var side = mini(484,qr.get_width())
	var image = ui.put(p,TextureRect.new(),(550-side)/2,52,side,side)
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	image.texture = ImageTexture.create_from_image(qr)
	ui.button(p,cancel_label,174,604,202,36,ui.finish.bind(cancel_label))
	return p
