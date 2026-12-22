extends "res://addons/gut/gut_test.gd"

func fresh():
	var path = "res://artifacts/verify/m6/run-%d" % Time.get_ticks_usec()
	path += "-" + str(OS.get_process_id())
	var ws = load("res://ui/pc/workspace.gd").new(path,"home-a")
	for row in [["ac","空调",185,70],["lamp","落地灯",65,235],["air","空气净化器",435,235],["curtain","窗帘",90,90]]:
		var d = ws.create("device","r1",row[1],[row[2],row[3]])
		d.merge({"device_key":"did:"+row[0],"mijia_did":row[0],"parent_did":"did:"+row[0],"category":row[0]},true)
		ws.home.devices.append(d)
	return ws

func fixture_root(suffix):
	var path = fresh().root+suffix
	DirAccess.make_dir_recursive_absolute(path.path_join("workspace/homes/home-a"))
	return path

func test_transactions():
	var ws = fresh()
	for kind in ["fixture","opening","furniture","device"]:
		var item = ws.create(kind,"r1","测试",[100,100])
		var key = item[ws.keys[kind]]
		assert_true(ws.edit(kind,key,item))
		var n = ws.stack.past.size()
		assert_true(ws.move(kind,key,[108,122]))
		assert_eq(ws.stack.past.size(),n+1)
		assert_eq(ws.find(kind,key).position_cm,[110,120])
		assert_true(ws.rotate(kind,key))
		assert_true(ws.edit(kind,key,null))
		assert_true(ws.history(false))
		assert_eq(int(ws.find(kind,key).rotation_deg),90)
		assert_true(ws.history(true))
		assert_true(ws.find(kind,key).is_empty())
	assert_true(ws.resize(1,538))
	assert_eq(ws.rooms()[0].polygon_cm[1][0],540)
	assert_true(ws.history(false))
	var restored = load("res://ui/pc/workspace.gd").new(ws.root,"home-a")
	assert_eq(restored.stack.future.size(),1)
	assert_true(restored.recovered)
	assert_true(restored.resize(0,12))
	assert_true(restored.stack.future.is_empty())
	assert_true(restored.home.has_unpublished_user_edits)
	assert_true(restored.store.load_home("home-a").ok)

func test_pending():
	var ws = fresh()
	assert_true(ws.resize(2,413))
	var d = ws.create("device","","新设备",[0,0])
	d.unassigned = true
	ws.reconcile([d])
	assert_false(ws.history(false))
	assert_false(ws.place(d.device_key,"",[100,100]))
	assert_false(ws.resize(1,500))
	var n = ws.stack.past.size()
	assert_true(ws.place(d.device_key,"r1",[110,115]))
	assert_eq(ws.stack.past.size(),n)
	assert_false(ws.history(false))
	assert_eq(ws.home.map_version,0)
	assert_true(ws.home.placement_memory.entries.has(d.device_key))
	assert_false(ws.find("device",d.device_key).unassigned)

func test_publish():
	var ws = fresh()
	ws.resize(1,510)
	ws.resize(2,400)
	ws.history(false)
	var path = ws.directory.path_join("v1")
	DirAccess.make_dir_recursive_absolute(path)
	assert_false(await ws.publish())
	assert_true(ws.home.has_unpublished_user_edits)
	assert_eq(ws.home.map_version,0)
	DirAccess.remove_absolute(path)
	assert_true(await ws.publish())
	assert_true(await ws.publish())
	assert_eq(ws.server.versions("home-a"),[1])
	assert_eq(ws.stack.future.size(),1)
	assert_true(FileAccess.file_exists(path+"/r1-night_base.png"))
	assert_true(ws.server.changed_files("home-a",1,{}).size()>=6)
	assert_false(ws.store.load_home("home-a").home.has_unpublished_user_edits)
	assert_eq(ws.server.versions("home-b"),[])


func test_capture():
	var ws = fresh()
	var review = load("res://ui/pc/capture_review_wizard.gd").new(ws)
	var room = {"room_id":"bed","name":"卧室","polygon_cm":[[0,0],[300,0],[300,300],[0,300]],
		"furniture":[{"name":"床","position_cm":[100,150],"uncertain":true}],"doors":[{"position_cm":[0,100]}]}
	var pack = {"rooms":[room,{"room_id":"hall","name":"走廊","polygon_cm":[[800,0],[900,0],[900,300],[800,300]]}],"fallback":true}
	assert_true(ws.server.accept_capture("home-a","scan",{"capture.json":JSON.stringify(pack).to_utf8_buffer()}))
	review.scan()
	assert_eq(review.queue.size(),2)
	assert_false(await review.accept())
	review.counted = true
	review.confirm(0,[105,155])
	assert_false(await review.accept())
	review.connect_door(0,"r1",[500,90])
	review.nudge(5,0)
	assert_true(await review.accept())
	assert_true(ws.baked.has("bed"))
	assert_false(ws.baked.has("r1"))
	assert_eq(ws.home.furniture[0].position_cm,[610,145])
	assert_eq(ws.items("opening")[0].target_room_id,"r1")
	review.scan()
	assert_eq(review.queue.size(),1)
	review.counted = true
	assert_true(await review.accept())
	assert_eq(ws.rooms().size(),3)

func press(parent,title):
	for b in parent.find_children("*","Button",true,false):
		if b.is_visible_in_tree() and b.text==title and not b.is_queued_for_deletion():
			b.pressed.emit()
			return
	assert_true(false,"缺少按钮 "+title)

func test_entry():
	var pc = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	var seed = fresh()
	seed.save()
	seed.store.release_editor_lock("home-a")
	pc.data_root = seed.root
	Engine.get_main_loop().root.add_child(pc)
	await Engine.get_main_loop().process_frame
	assert_false(pc.editing)
	press(pc,"空调")
	assert_true(pc.ui.card.size.x<=260)
	press(pc,"进入编辑")
	assert_true(pc.editing)
	press(pc,"＋ 家具")
	press(pc,"旋转")
	press(pc,"撤销")
	assert_eq(pc.ws.stack.future.size(),1)
	await RenderingServer.frame_post_draw
	Engine.get_main_loop().root.get_texture().get_image().save_png("res://artifacts/verify/m6/editor.png")
	press(pc,"返回使用")
	while pc.ws.busy: await Engine.get_main_loop().process_frame
	assert_false(pc.editing)
	assert_eq(pc.ws.home.map_version,1)
	assert_eq(pc.ws.stack.future.size(),1)
	press(pc,"进入编辑")
	var adapter = pc.ws.store.native_adapter
	pc.ws.store.native_adapter = null
	press(pc,"＋ 门")
	press(pc,"完成编辑")
	assert_true(pc.ui.modal.visible)
	pc.ws.store.native_adapter = adapter
	press(pc,"返回重试")
	assert_false(pc.ws.failed)
	pc.ws.store.native_adapter = null
	press(pc,"＋ 窗")
	press(pc,"完成编辑")
	press(pc,"放弃改动并退出")
	while pc.ws.busy: await Engine.get_main_loop().process_frame
	assert_eq(pc.ws.home.map_version,2)
	assert_false(pc.editing)
	assert_eq(pc.ws.items("opening").size(),1)
	pc.free()

func test_pair_sync():
	var ws = fresh()
	ws.resize(1,505)
	assert_true(await ws.publish())
	var link = load("res://ui/pc/pc_sync.gd").new()
	Engine.get_main_loop().root.add_child(link)
	assert_true(link.start(ws,true))
	var qr = link.begin()
	assert_true(qr is Image)
	var path = ProjectSettings.globalize_path(ws.root)
	qr.save_png(path+"/code.png")
	var wire = m5_wire()
	var out = FileAccess.open(path+"/m5.bin",FileAccess.WRITE)
	out.store_buffer(wire)
	out.close()
	var pid = OS.create_process("python",[ProjectSettings.globalize_path("res://tests/ui/pc/client.py"),path])
	var deadline = Time.get_ticks_msec()+20000
	var pin = ""
	while OS.is_process_running(pid) and Time.get_ticks_msec()<deadline:
		await Engine.get_main_loop().process_frame
		if link.pin!="": pin = link.pin
	assert_eq(pin.length(),6)
	assert_true(FileAccess.file_exists(path+"/verified"))
	assert_true(FileAccess.file_exists(ws.directory+"/captures/mobile/capture.json"))
	var review = load("res://ui/pc/capture_review_wizard.gd").new(ws)
	review.scan()
	assert_eq(review.queue.size(),1)
	assert_true(FileAccess.file_exists(ws.directory+"/captures/scan5/room.mp4"))
	assert_true(link.paired)
	link.free()
	DirAccess.remove_absolute(path+"/code.png")

func test_blocking_and_recovery():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-guard")
	Engine.get_main_loop().root.add_child(pc)
	await Engine.get_main_loop().process_frame
	var d = pc.ws.create("device","","开关",[0,0])
	d.unassigned = true
	pc.ws.reconcile([d])
	await Engine.get_main_loop().process_frame
	await Engine.get_main_loop().process_frame
	assert_true(pc.ui.modal.visible)
	press(pc,"放置")
	assert_eq(pc.target,"")
	var picker = pc.layer.find_children("*","OptionButton",true,false)[0]
	picker.item_selected.emit(1)
	assert_eq(pc.target,"r1")
	pc.location = [100,140]
	pc.refresh()
	press(pc,"确认位置")
	while pc.ws.busy: await Engine.get_main_loop().process_frame
	assert_eq(pc.ws.home.map_version,1)
	assert_eq(pc.ws.stack.past.size(),1)
	press(pc,"进入编辑")
	press(pc,"＋ 灯具")
	var new_device = pc.ws.create("device","r1","风扇",[0,0])
	pc.ws.reconcile([d,new_device])
	await Engine.get_main_loop().process_frame
	await Engine.get_main_loop().process_frame
	assert_true(pc.ui.modal.visible)
	assert_false(pc.can_exit())
	var path = pc.data_root
	pc.free()
	var restored = load("res://pc.tscn").instantiate()
	restored.data_root = path
	Engine.get_main_loop().root.add_child(restored)
	assert_true(restored.ui.modal.visible)
	press(restored,"知道了")
	assert_true(restored.ui.modal.visible)
	assert_true(restored.ws.home.has_unpublished_user_edits)
	restored.free()

func test_gestures_and_binding():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-input")
	var tree = Engine.get_main_loop()
	tree.root.add_child(pc)
	press(pc,"进入编辑")
	press(pc,"＋ 家具")
	await RenderingServer.frame_post_draw
	var board = pc.board
	var start = board.project(pc.ws.home.furniture[0].position_cm)+board.global_position
	for i in 6:
		var event = InputEventMouseButton.new() if i in [0,5] else InputEventMouseMotion.new()
		event.position = start+Vector2(10*i,0)
		if i in [0,5]:
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = i==0
		else: event.button_mask = MOUSE_BUTTON_MASK_LEFT
		tree.root.push_input(event,true)
	assert_eq(pc.ws.stack.past.size(),2)
	press(pc,"＋ 灯具")
	press(pc,"＋ 设备")
	press(pc,"控制灯具开关")
	var id = pc.ws.home.light_fixtures[0].fixture_id
	pc.bind_light(id)
	assert_eq(pc.ws.home.devices.back().bound_fixture_ids,[id])
	pc.ws.edit("fixture",id,null)
	assert_true(pc.ws.home.devices.back().bound_fixture_ids.is_empty())
	pc.ws.history(false)
	assert_eq(pc.ws.home.devices.back().bound_fixture_ids,[id])
	pc.free()

func test_qr_panel():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-qr")
	Engine.get_main_loop().root.add_child(pc)
	press(pc,"配对手机")
	assert_true(pc.ui.modal.visible)
	assert_true(pc.ui.modal.find_children("*","TextureRect",true,false).size()>0)
	press(pc,"取消配对")
	assert_false(pc.ui.modal.visible)
	assert_true(pc.link.session.is_empty())
	pc.free()

func test_map_contract_and_cloud_move():
	var ws = fresh()
	assert_true(ws.save())
	var d = ws.store.load_home("home-a").home.devices[0]
	assert_true(d.position_cm is Dictionary)
	var second = {"room_id":"r2","room_mask_id":2,"name":"次卧","polygon_cm":[[195,0],[500,0],[500,390],[195,390]]}
	ws.edit("room","r2",second)
	var inventory = ws.home.devices.duplicate(true)
	inventory[0].mijia_room_id = "r2"
	assert_true(ws.reconcile(inventory))
	assert_eq(ws.home.devices[0].room_id,"r2")
	assert_false(ws.home.devices[0].pending)
	inventory[1].mijia_room_id = "r2"
	assert_true(ws.reconcile(inventory))
	assert_true(ws.home.devices[1].pending)
	assert_eq(ws.home.devices[1].room_id,"r2")
	assert_false(ws.history(false))

func test_preview_policy():
	var preview = load("res://ui/pc/preview.gd").new()
	assert_false(preview.can_splat(4095,false))
	assert_false(preview.can_splat(8192,true))
	assert_true(preview.can_splat(4096,false))
	var path = fresh().root
	var frame = Image.create(64,64,false,Image.FORMAT_RGB8)
	frame.fill(Color.ORANGE)
	frame.save_png(path+"/frame.png")
	preview.start(path,1024,true)
	while preview.running(): await Engine.get_main_loop().process_frame
	assert_true(preview.result() is Image)

func test_ui_chinese_and_switch():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-switch")
	pc.gateway.cloud.responder = func(_path,_payload,_headers):
		return {"code":0,"result":{"homelist":[{"id":"home-a","name":"住宅"},{"id":"home-b","name":"别院"}]}}
	var tree = Engine.get_main_loop()
	tree.root.add_child(pc)
	await tree.process_frame
	press(pc,"进入编辑")
	press(pc,"＋ 门")
	var pattern = RegEx.new()
	pattern.compile("[A-Za-z]")
	for b in pc.layer.find_children("*","Button",true,false)+pc.layer.find_children("*","Label",true,false):
		if b.is_visible_in_tree(): assert_true(pattern.search(b.text)==null)
	var picker = pc.layer.find_children("*","OptionButton",true,false)[0]
	picker.item_selected.emit(1)
	press(pc,"确认切换")
	while pc.ws.busy: await tree.process_frame
	assert_eq(pc.ws.home.home_id,"home-b")
	assert_eq(pc.ws.home.map_version,0)
	assert_eq(pc.shared.homes["home-a"].version,1)
	assert_false(pc.editing)
	pc.free()

func test_capture_panel():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-capture")
	var tree = Engine.get_main_loop()
	tree.root.add_child(pc)
	var pack = {"rooms":[{"room_id":"kitchen","name":"厨房","polygon_cm":[[500,0],[800,0],[800,300],[500,300]],
		"furniture":[{"name":"餐桌","uncertain":true,"position_cm":[600,100]}],"doors":[{"position_cm":[500,90]}]}]}
	assert_true(pc.ws.server.accept_capture("home-a","demo",{"capture.json":JSON.stringify(pack).to_utf8_buffer()}))
	pc.review.scan()
	pc.refresh()
	press(pc,"1 个房间待核对")
	assert_true(pc.reading)
	press(pc,"确认数量  ·  家具 1 件   门 1 扇")
	var matched = false
	for b in pc.layer.find_children("*","Button",true,false):
		if b.text.begins_with("餐桌"):
			matched = true
			b.pressed.emit()
			break
	assert_true(matched)
	var choices = pc.layer.find_children("*","OptionButton",true,false)
	choices.back().item_selected.emit(1)
	press(pc,"确认纳入房屋")
	while pc.ws.busy: await tree.process_frame
	assert_eq(pc.ws.rooms().size(),2)
	assert_true(pc.ws.baked.has("kitchen"))
	assert_false(pc.reading)
	pc.free()

func test_gateway_and_reassignment():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-gateway")
	Engine.get_main_loop().root.add_child(pc)
	pc.gateway.cloud.responder = func(_path,_data,_headers):
		return {"code":0,"result":[{"did":"panel.s1","name":"墙壁开关","room_id":"","on":true}]}
	press(pc,"米家账号")
	press(pc,"同步设备")
	assert_eq(pc.ws.pending().size(),1)
	assert_true(pc.ui.modal.visible)
	assert_eq(pc.ws.home.devices[0].device_key,"did:panel.s1")
	assert_false(pc.ws.home.devices[0].has("on"))
	press(pc,"放置")
	pc.target = "r1"
	pc.location = [50,50]
	pc.refresh()
	press(pc,"确认位置")
	while pc.ws.busy: await Engine.get_main_loop().process_frame
	press(pc,"米家账号")
	press(pc,"同步设备")
	while pc.ws.busy: await Engine.get_main_loop().process_frame
	assert_true(pc.ws.pending().is_empty())
	assert_eq(pc.ws.home.devices[0].room_id,"r1")
	assert_eq(pc.ws.home.map_version,1)
	pc.free()

func test_select_scan_and_reject_invalid():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-select")
	Engine.get_main_loop().root.add_child(pc)
	var pack = {"rooms":[{"room_id":"bad","name":"损坏","polygon_cm":[[1],[],[]]},
		{"room_id":"r3","name":"书房","polygon_cm":[[500,0],[800,0],[800,300],[500,300]]},
		{"room_id":"r4","name":"阳台","polygon_cm":[[500,300],[800,300],[800,400],[500,400]]}]}
	assert_true(pc.ws.server.accept_capture("home-a","picked",{"capture.json":JSON.stringify(pack).to_utf8_buffer()}))
	pc.review.scan()
	assert_eq(pc.review.queue.size(),2)
	pc.refresh()
	press(pc,"2 个房间待核对")
	press(pc,"阳台 · 拍好待核对")
	assert_eq(pc.review.queue[0].room_id,"r4")
	pc.free()

func test_real_save_failure_and_door_choice():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-disk")
	Engine.get_main_loop().root.add_child(pc)
	press(pc,"进入编辑")
	press(pc,"＋ 门")
	var blocked = pc.ws.store.home_workspace("home-a").path_join("slot_B/house.json.tmp")
	assert_eq(DirAccess.make_dir_recursive_absolute(blocked),OK)
	press(pc,"＋ 门")
	assert_true(pc.ws.failed)
	press(pc,"完成编辑")
	assert_true(pc.ui.modal.visible)
	var body = pc.ui.modal.find_children("*","Label",true,false)
	assert_true(body.size()>=2 and not body[1].text.is_empty())
	assert_eq(DirAccess.remove_absolute(blocked),OK)
	press(pc,"返回重试")
	assert_false(pc.ws.failed)
	var door = pc.ws.items("opening")[1]
	pc.ws.move("opening",door.opening_id,[500,200])
	var pack = {"fallback":true,"rooms":[{"room_id":"bed","name":"卧室","polygon_cm":[[0,0],[300,0],[300,300],[0,300]],"doors":[{"position_cm":[0,100]}]}]}
	assert_true(pc.ws.server.accept_capture("home-a","doors",{"capture.json":JSON.stringify(pack).to_utf8_buffer()}))
	pc.review.scan()
	pc.refresh()
	press(pc,"1 个房间待核对")
	var picker = pc.layer.find_children("*","OptionButton",true,false).back()
	assert_eq(picker.item_count,3)
	picker.item_selected.emit(2)
	assert_eq(pc.review.offset,Vector2i(500,100))
	await RenderingServer.frame_post_draw
	Engine.get_main_loop().root.get_texture().get_image().save_png("res://artifacts/verify/m6/review.png")
	pc.free()

func test_cross_room_move():
	var ws = fresh()
	ws.edit("room","east",{"room_id":"east","name":"东厅","room_mask_id":2,"polygon_cm":[[500,0],[900,0],[900,390],[500,390]]})
	var f = ws.create("furniture","r1","桌",[90,90])
	ws.edit("furniture",f.furn_id,f)
	ws.home.undo_stack.dirty = {}
	assert_true(ws.move("furniture",f.furn_id,[612,94]))
	assert_eq(ws.home.furniture[0].room_id,"east")
	assert_eq(ws.home.furniture[0].position_cm,[610,95])
	assert_true(ws.home.undo_stack.dirty.has_all(["east","r1"]))
	assert_true(ws.history(false))
	assert_eq(ws.home.furniture[0].room_id,"r1")
	assert_true(ws.history(true))
	assert_eq(ws.store.load_home("home-a").home.furniture[0].room_id,"east")

func test_outside_move():
	var ws = fresh()
	var d = ws.create("device","r1","开关",[100,200])
	ws.edit("device",d.device_key,d)
	var count = ws.stack.past.size()
	assert_false(ws.move("device",d.device_key,[-30,-40]))
	assert_eq(ws.find("device",d.device_key).position_cm,[100,200])
	assert_eq(ws.stack.past.size(),count)
	assert_eq(ws.store.load_home("home-a").home.devices.back().position_cm.x,100.0)

func fixture_inventory(ws):
	var rows = []
	for title in ["主灯","壁灯","共享灯"]:
		var lamp = ws.create("fixture","r1",title,[120,120])
		lamp.rotation_deg = 90
		ws.home.light_fixtures.append(lamp)
	for title in ["左键","右键"]:
		var d = ws.create("device","r1",title,[100,100])
		d.bound_fixture_ids = [ws.home.light_fixtures[2].fixture_id]
		rows.append(d)
	rows[0].fixture_id = ws.home.light_fixtures[0].fixture_id
	rows[0].bound_fixture_ids.append(ws.home.light_fixtures[1].fixture_id)
	ws.home.devices = rows.duplicate(true)
	ws.save()
	return rows

func test_fixture_memory_rejoin():
	var ws = fresh()
	var rows = fixture_inventory(ws)
	var id = rows[0].device_key
	var original = ws.home.light_fixtures.duplicate(true)
	assert_true(ws.reconcile([]))
	var record = ws.home.placement_memory.entries[id]
	assert_eq(record.fixture_snapshots.size(),3)
	assert_true(record.removed_at_utc!="")
	assert_eq(ws.home.light_fixtures.size(),2)
	assert_true(ws.find("fixture",rows[0].fixture_id).is_empty())
	var restored = load("res://ui/pc/workspace.gd").new(ws.root,"home-a")
	assert_true(restored.reconcile(rows))
	assert_eq(restored.home.light_fixtures.size(),3)
	for f in original:
		var lamp = restored.find("fixture",f.fixture_id)
		assert_eq(lamp.get("name"),f.name)
		assert_eq(int(lamp.get("rotation_deg",0)),90)
		assert_true(lamp.has("light_profile"))
	assert_eq(restored.home.devices[0].get("fixture_id"),rows[0].fixture_id)
	assert_eq(restored.home.devices[0].bound_fixture_ids,rows[0].bound_fixture_ids)
	assert_eq(restored.home.placement_memory.entries[id].removed_at_utc,"")

func test_shared_fixture_preserved():
	var ws = fresh()
	var rows = fixture_inventory(ws)
	assert_true(ws.reconcile([rows[1]]))
	assert_eq(ws.home.light_fixtures.size(),2)
	assert_eq(ws.home.light_fixtures.back().fixture_id,rows[1].bound_fixture_ids[0])
	ws.home.light_fixtures.back().name = "新灯名"
	assert_true(ws.reconcile(rows))
	assert_eq(ws.home.light_fixtures.size(),3)
	assert_eq(ws.find("fixture",rows[1].bound_fixture_ids[0]).name,"新灯名")


func signed_post(link,path,body):
	var stamp = str(int(Time.get_unix_time_from_system()))
	var nonce = Crypto.new().generate_random_bytes(16).hex_encode()
	var msg = "POST"+path+stamp+nonce+MapManifest._sha(body).hex_encode()
	var mac = Crypto.new().hmac_digest(HashingContext.HASH_SHA256,link.auth.credentials.phone,msg.to_utf8_buffer())
	return link.route("POST",path,{"x-sh-device":"phone","x-sh-timestamp":stamp,"x-sh-nonce":nonce,
		"x-sh-sig":Marshalls.raw_to_base64(mac)},body)

func test_m5_chunk_commit_scan():
	var ws = fresh()
	var link = load("res://ui/pc/pc_sync.gd").new()
	link.server = ws.server
	link.auth.credentials.phone = Crypto.new().generate_random_bytes(32)
	var wire = m5_wire()
	var video = "0000ftypisom".to_utf8_buffer()
	video.resize(530000)
	var base = "/homes/home-a/captures/scan5/"
	var step = CapturePackageSchema.CHUNK_BYTES
	assert_true(wire.size()>step)
	assert_eq(link.route("POST",base+"chunks/0",{},wire.slice(0,step))[0],401)
	assert_eq(signed_post(link,base+"chunks/3",wire.slice(0,3))[0],409)
	for offset in range(0,wire.size(),step):
		var response = signed_post(link,base+"chunks/"+str(offset),wire.slice(offset,offset+step))
		assert_eq(response[0],200)
		assert_eq(response[1].get("received"),mini(offset+step,wire.size()))
	var wizard = load("res://ui/pc/capture_review_wizard.gd").new(ws)
	wizard.scan()
	assert_true(wizard.queue.is_empty())
	var result = signed_post(link,base+"commit","{}".to_utf8_buffer())
	assert_eq(result[0],201)
	assert_eq(result[1].get("preview",{}).get("room_id"),"study")
	wizard.scan()
	assert_eq(wizard.queue.size(),1)
	if wizard.queue:
		var r = wizard.queue[0]
		assert_eq(r.room_id,"study")
		assert_true(r.fallback)
		assert_eq(r.polygon_cm,[[0,0],[400,0],[400,300],[0,300]])
		assert_eq(r.doors[0].position_cm,[0,95])
		assert_eq(FileAccess.get_file_as_bytes(ws.directory+"/captures/scan5/room.mp4"),video)
	assert_eq(signed_post(link,base+"commit","{}".to_utf8_buffer())[0],404)
	link.free()


func wait_clock(ms):
	var until = Time.get_ticks_msec()+ms
	while Time.get_ticks_msec()<until: await Engine.get_main_loop().process_frame

func test_gateway_card_write_and_readback():
	var tree = Engine.get_main_loop()
	var pc = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	pc.data_root = fixture_root("-cards")
	var hits = []
	pc.gateway.cloud.responder = func(path,payload,_headers):
		hits.append([path,payload])
		match path:
			"/v2/homeroom/gethome": return {"code":0,"result":{"homelist":[{"id":"alpha","name":"小院"},{"id":"beta","name":"山居"}]}}
			"/home/device_list": return {"code":0,"result":[{"did":"desk.fan","room_id":"r1","category":"fan","name":"循环扇","on":false,"properties":{"on":{"siid":4,"piid":7}}}]}
			"/miotspec/prop/set": return {"code":0}
			"/miotspec/prop/get": return {"code":0,"result":[{"did":"desk.fan","siid":4,"piid":7,"value":true}]}
		return {"code":-1}
	tree.root.add_child(pc)
	assert_eq(pc.ws.home.home_id,"alpha")
	assert_true(pc.ws.home.devices.is_empty())
	var picker = pc.layer.find_children("*","OptionButton",true,false)[0]
	assert_eq(picker.item_count,2)
	assert_eq(picker.get_item_text(1),"山居")
	press(pc,"米家账号")
	press(pc,"同步设备")
	press(pc,"放置")
	pc.location = [180,130]
	pc.refresh()
	press(pc,"确认位置")
	while pc.ws.busy: await tree.process_frame
	assert_false(pc.ws.home.devices[0].has("control"))
	press(pc,"循环扇")
	assert_true(is_instance_valid(pc.ui.card))
	if is_instance_valid(pc.ui.card):
		assert_true(pc.ui.card.size.x<=260)
		hits.clear()
		press(pc.ui.card,"")
		assert_eq(hits.size(),1)
		assert_eq(pc.states["did:desk.fan"].on,hits[0][1].params[0].value)
		await wait_clock(950)
		assert_eq(hits.size(),2)
		assert_eq(hits[0][0],"/miotspec/prop/set")
		assert_eq(hits[1][0],"/miotspec/prop/get")
		assert_eq(hits[0][1].params[0],{"did":"desk.fan","siid":4,"piid":7,"value":true})
		assert_false(hits[1][1].params[0].has("value"))
		assert_true(pc.states["did:desk.fan"].on)
		assert_eq(pc.published.chips["did:desk.fan"].text,"开")
		assert_false(pc.ui.toast.visible)
		await RenderingServer.frame_post_draw
		tree.root.get_texture().get_image().save_png("res://artifacts/verify/m6/gateway-card.png")
		hits.clear()
		press(pc.ui.card,"")
		assert_eq(hits.size(),1)
		assert_eq(pc.states["did:desk.fan"].on,hits[0][1].params[0].value)
		await wait_clock(950)
		assert_eq(hits.size(),2)
		assert_false(hits[0][1].params[0].value)
		assert_false(pc.states["did:desk.fan"].on)
		assert_false(pc.ui.toast.visible)
		assert_false(pc.ws.home.devices[0].has("on"))
	pc.free()

func test_pc_chrome_and_day_editor():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-chrome")
	Engine.get_main_loop().root.add_child(pc)
	pc.ui.layout()
	assert_false(pc.ui.clock.visible or pc.ui.more.visible)
	assert_false(pc.ui.back.visible)
	press(pc,"白天")
	assert_true(pc.night)
	press(pc,"进入编辑")
	assert_false(pc.night)
	assert_eq(pc.ui.wood.tone("surface"),Color("f7efe0"))
	pc.ui.layout()
	assert_false(pc.ui.clock.visible or pc.ui.more.visible)
	assert_false(pc.ui.back.visible)
	press(pc,"返回使用")
	assert_true(pc.night)
	assert_eq(pc.ui.wood.tone("surface"),Color("2b211a"))
	assert_false(pc.ui.back.visible)
	pc.free()

func test_published_scene_layers():
	var pc = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	var tree = Engine.get_main_loop()
	var seed = fresh()
	seed.home.devices.clear()
	var lamp = seed.create("fixture","r1","吊灯",[230,180])
	seed.home.light_fixtures.append(lamp)
	for row in [["ac","空调",[130,100]],["lamp","吊灯",[230,180]],["curtain","窗帘",[85,260]]]:
		var d = seed.create("device","r1",row[1],row[2])
		d.category = row[0]
		d.device_key = "did:"+row[0]
		d.mijia_did = row[0]
		if d.category=="lamp": d.fixture_id = lamp.fixture_id
		seed.home.devices.append(d)
	seed.rooms().append({"room_id":"study","room_mask_id":2,"name":"书房","polygon_cm":[[500,0],[820,0],[820,390],[500,390]]})
	seed.save()
	seed.store.release_editor_lock("home-a")
	pc.data_root = seed.root
	tree.root.add_child(pc)
	pc.states["did:ac"] = {"on":true,"temperature":23,"mode":"cool"}
	pc.states["did:lamp"] = {"on":true,"brightness":78}
	pc.states["did:curtain"] = {"on":true,"current_position":55}
	press(pc,"进入编辑")
	press(pc,"＋ 家具")
	press(pc,"完成编辑")
	while pc.ws.busy: await tree.process_frame
	assert_false(pc.editing)
	assert_eq(pc.ws.home.map_version,1)
	assert_false(is_instance_valid(pc.board))
	var view = pc.layer.get_node_or_null("PublishedMap")
	assert_true(view!=null)
	if view:
		for phase in ["day_base","night_base"]:
			if phase=="night_base": press(pc,"白天")
			view = pc.layer.get_node("PublishedMap")
			await tree.create_timer(0.55).timeout
			await RenderingServer.frame_post_draw
			assert_eq(view.bases.size(),2)
			for id in ["r1","study"]:
				var path = seed.directory+"/v1/"+id+"-"+phase+".png"
				assert_eq(view.bases[id].texture.get_image().get_data(),Image.load_from_file(path).get_data())
			assert_true(view.fixtures[lamp.fixture_id] is LightFixtureNode)
			assert_true(view.fixtures[lamp.fixture_id].is_on)
			assert_true(view.bases.r1.material is ShaderMaterial)
			assert_true(view.effects["did:ac"].frames>0)
			assert_eq(view.chips["did:ac"].text,"23°C")
			assert_eq(view.chips["did:lamp"].text,"78%")
			assert_eq(view.chips["did:curtain"].text,"55%")
			tree.root.get_texture().get_image().save_png("res://artifacts/verify/m6/published-"+phase+".png")
		var before = tree.root.get_texture().get_image()
		pc.states["did:lamp"].on = false
		view.update_devices()
		await tree.create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
		var after = tree.root.get_texture().get_image()
		after.save_png("res://artifacts/verify/m6/published-off.png")
		var lit = Vector2i(view.world.global_transform*view.project([320,240]))
		var other = Vector2i(view.world.global_transform*view.project([650,170]))
		assert_true(before.get_pixelv(lit).r>after.get_pixelv(lit).r)
		assert_eq(before.get_pixelv(other),after.get_pixelv(other))
	pc.free()


func m5_wire():
	var shape = {"unit":"cm","room_id":"study","walls":[{"a":[0,0],"b":[400,0]},{"a":[0,300],"b":[400,300]},
		{"a":[400,300],"b":[400,0]},{"a":[0,300],"b":[0,0]}],"doors":[{"a":[0,50],"b":[0,140]}]}
	var video = "0000ftypisom".to_utf8_buffer()
	video.resize(530000)
	var package = CapturePackageSchema.single_room("study",JSON.stringify(shape).to_utf8_buffer(),video)
	assert_false(package.is_empty())
	var files = {}
	for name in package.files: files[name] = Marshalls.raw_to_base64(package.files[name])
	var wire = JSON.stringify({"capture_id":"scan5","manifest":package.manifest,"files":files}).to_utf8_buffer()
	return wire

func check_gap(gap):
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-gap")
	Engine.get_main_loop().root.add_child(pc)
	var shape = {"unit":"cm","room_id":"scan","walls":[{"a":[0,0],"b":[400,0]},{"a":[0,300],"b":[400,300]},
		{"a":[400,300],"b":[400,gap]},{"a":[0,300],"b":[0,gap]}],"doors":[]}
	var pack = CapturePackageSchema.single_room("scan",JSON.stringify(shape).to_utf8_buffer(),"0000ftypisom".to_utf8_buffer())
	assert_true(pc.ws.server.accept_capture("home-a","gap",pack.files))
	pc.review.scan()
	pc.refresh()
	assert_eq(pc.review.queue.size(),1)
	if pc.review.queue:
		press(pc,"1 个房间待核对")
		if gap<=15:
			assert_eq(pc.review.queue[0].polygon_cm.size(),4)
		else:
			await RenderingServer.frame_post_draw
			var labels = pc.layer.find_children("*","Label",true,false)
			assert_true(labels.any(func(l): return l.is_visible_in_tree() and l.text=="轮廓未闭合，请补拍"))
			assert_false(await pc.review.accept())
			assert_true(FileAccess.file_exists(pc.ws.directory+"/captures/gap/room.mp4"))
			Engine.get_main_loop().root.get_texture().get_image().save_png("res://artifacts/verify/m6/unclosed.png")
	pc.free()

func test_gap_1cm(): await check_gap(1)
func test_gap_3cm(): await check_gap(3)
func test_gap_10cm(): await check_gap(10)
func test_gap_unclosed(): await check_gap(30)

func test_switch_keeps_pendant():
	var ws = fresh()
	var rows = fixture_inventory(ws)
	var pendant = rows[0].bound_fixture_ids[1]
	rows[0].erase("fixture_id")
	ws.home.devices = [rows[0]]
	assert_true(ws.reconcile([]))
	assert_false(ws.find("fixture",pendant).is_empty())
	assert_eq(ws.home.placement_memory.entries[rows[0].device_key].fixture_snapshots.size(),2)

func test_shared_wall_door():
	var ws = fresh()
	ws.rooms().append({"room_id":"east","name":"东厅","room_mask_id":2,"polygon_cm":[[500,0],[900,0],[900,390],[500,390]]})
	var door = ws.create("opening","east","门",[550,100])
	door.target_room_id = "r1"
	door.connects_room_ids = ["east","r1"]
	var id = door.opening_id
	ws.edit("opening",id,door)
	for x in [500,485]:
		assert_true(ws.move("opening",id,[x,100]))
		assert_eq(ws.find("opening",id).room_id,"east")
	ws.home.undo_stack.dirty = {}
	assert_true(ws.move("opening",id,[475,100]))
	var moved = ws.find("opening",id)
	assert_eq(moved.room_id,"r1")
	assert_eq(moved.target_room_id,"east")
	assert_eq(moved.connects_room_ids,["r1","east"])
	assert_true(ws.home.undo_stack.dirty.has_all(["east","r1"]))
	assert_false(ws.move("opening",id,[-30,100]))
	assert_true(ws.history(false))
	assert_eq(ws.find("opening",id).target_room_id,"r1")

func timed_pc(log,code):
	var pc = load("res://pc.tscn").instantiate()
	var seed = fresh()
	for d in seed.home.devices:
		d.properties = {"brightness":{"siid":2,"piid":2},"on":{"siid":2,"piid":1},"current_position":{"siid":2,"piid":3}}
	seed.save()
	seed.store.release_editor_lock("home-a")
	pc.data_root = seed.root
	Engine.get_main_loop().root.add_child(pc)
	pc.gateway.cloud.responder = func(path,payload,_headers):
		var prop = payload.params[0]
		var write = path.ends_with("/set")
		log.append([prop.did,write,Time.get_ticks_msec(),prop.get("value")])
		if write: return {"code":code}
		return {"code":0,"result":[{"value":35 if prop.piid==2 else (20 if prop.did=="curtain" else true)}]}
	return pc

func test_slider_release_once():
	var log = []
	var pc = timed_pc(log,1)
	pc.states["did:lamp"] = {"on":true,"brightness":35}
	press(pc,"落地灯")
	var tree = Engine.get_main_loop()
	await tree.process_frame
	var slider = pc.ui.card.find_children("*","HSlider",true,false)[0]
	var start = slider.global_position+Vector2(46,11)
	for i in 7:
		var event = InputEventMouseButton.new() if i in [0,6] else InputEventMouseMotion.new()
		event.position = start+Vector2(i*10,0)
		if i in [0,6]:
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = i==0
		else:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT
			event.relative = Vector2(10,0)
		tree.root.push_input(event,true)
		if i<6: assert_eq(log.size(),0)
	assert_eq(log.size(),1)
	assert_true(slider.value>60)
	assert_true(visible_text(pc,"落地灯 · 已发送，等待设备响应"))
	await wait_clock(1500)
	assert_eq(log.size(),2)
	assert_true(visible_text(pc,"落地灯 · 设备没确认，请查看实际状态"))
	assert_eq(slider.value,35.0)
	print("slider ",log)
	pc.free()

func test_accepted_windows():
	var log = []
	var pc = timed_pc(log,1)
	pc.states["did:ac"] = {"on":false}
	pc.states["did:curtain"] = {"on":true,"current_position":20}
	for id in ["lamp","ac","curtain"]:
		pc.state_for(pc.ws.find("device","did:"+id))
		pc.write_property("did:"+id,"current_position" if id=="curtain" else "on",80 if id=="curtain" else true)
	assert_eq(log.size(),3)
	assert_false(pc.states["did:ac"].on)
	await wait_clock(8450)
	assert_true(pc.states["did:ac"].on)
	assert_true(pc.states["did:lamp"].on)
	assert_eq(pc.states["did:curtain"].current_position,20)
	assert_eq(log.size(),7)
	print("windows ",log)
	for pair in [["lamp",1200],["ac",2500],["curtain",3000],["curtain",8000]]:
		var rows = log.filter(func(row):return row[0]==pair[0])
		assert_true(rows.any(func(row):return not row[1] and abs(row[2]-rows[0][2]-pair[1])<300))
	pc.free()

func test_stale_callback():
	var log = []
	var pc = timed_pc(log,0)
	pc.state_for(pc.ws.find("device","did:ac"))
	pc.write_property("did:ac","on",true)
	await wait_clock(250)
	pc.write_property("did:ac","on",false)
	await wait_clock(1050)
	assert_eq(log.size(),3)
	assert_false(pc.states["did:ac"].on)
	assert_false(pc.ui.toast.visible)
	print("silent ",log)
	if log.size()==3: assert_true(abs(log[2][2]-log[1][2]-800)<250)
	pc.free()

func adjacent_rooms():
	var ws = fresh()
	# r1 is enumerated before the current room east.
	ws.rooms().append({"room_id":"east","name":"东厅","room_mask_id":2,"polygon_cm":[[500,0],[900,0],[900,390],[500,390]]})
	return ws

func test_shared_wall_non_doors():
	var ws = adjacent_rooms()
	for kind in ["fixture","device","furniture","opening"]:
		var obj = ws.create(kind,"east","窗" if kind=="opening" else "测试",[500,100])
		var id = obj[ws.keys[kind]]
		assert_true(ws.edit(kind,id,obj))
		assert_true(ws.move(kind,id,[500,180]))
		assert_eq(ws.find(kind,id).room_id,"east",kind)
		assert_eq(ws.find(kind,id).position_cm,[500,180])

func test_outer_wall_device():
	var ws = fresh()
	var d = ws.create("device","r1","墙壁开关",[0,100])
	var id = d.device_key
	assert_true(ws.edit("device",id,d))
	assert_true(ws.move("device",id,[-5,150]))
	var depth = ws.stack.past.size()
	for x in [-5,-30]:
		if x==-30: assert_false(ws.move("device",id,[x,150]))
		assert_eq(ws.find("device",id).position_cm,[-5,150])
		assert_eq(ws.stack.past.size(),depth)
		var saved = ws.store.load_home("home-a").home.devices.back()
		assert_eq(saved.device_key,id)
		assert_eq(saved.room_id,"r1")
		assert_eq([int(saved.position_cm.x),int(saved.position_cm.y)],[-5,150])

func test_near_wall_crossing():
	var ws = adjacent_rooms()
	var f = ws.create("furniture","east","桌",[505,110])
	assert_true(ws.edit("furniture",f.furn_id,f))
	ws.home.undo_stack.dirty = {}
	assert_true(ws.move("furniture",f.furn_id,[495,110]))
	assert_eq(ws.home.furniture[0].room_id,"r1")
	assert_true(ws.home.undo_stack.dirty.has_all(["east","r1"]))
	assert_true(ws.history(false))
	assert_eq(ws.home.furniture[0].room_id,"east")
	assert_true(ws.history(true))
	assert_eq(ws.store.load_home("home-a").home.furniture[0].room_id,"r1")

func visible_text(parent,text):
	return parent.find_children("*","Label",true,false).any(func(l): return l.is_visible_in_tree() and l.text==text)

func test_slider_input_guard():
	var log = []
	var pc = timed_pc(log,1)
	pc.states["did:lamp"] = {"on":true,"brightness":35}
	press(pc,"落地灯")
	var tree = Engine.get_main_loop()
	await tree.process_frame
	var slider = pc.ui.card.find_children("*","HSlider",true,false)[0]
	for button in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		for down in [true,false]:
			var mouse = InputEventMouseButton.new()
			mouse.button_index = button
			mouse.pressed = down
			mouse.position = slider.global_position+Vector2(46,11)
			tree.root.push_input(mouse,true)
			assert_eq(slider.value,35.0)
	assert_true(slider.is_inside_tree())
	assert_eq(slider.focus_mode,Control.FOCUS_NONE)
	assert_false(slider.scrollable)
	for key in [KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN]:
		for down in [true,false]:
			var event = InputEventKey.new()
			event.keycode = key
			event.pressed = down
			tree.root.push_input(event,true)
			assert_eq(slider.value,35.0)
	assert_eq(log.size(),0)
	pc.free()

func overlap_pc(log,confirm):
	var pc = timed_pc(log,1)
	pc.states["did:lamp"] = {"on":true,"brightness":35}
	pc.states["did:ac"] = {"on":true,"temperature":23}
	pc.write_property("did:lamp","brightness",35 if confirm else 80)
	pc.write_property("did:ac","on",false)
	return pc

func test_independent_waits():
	var log = []
	var pc = overlap_pc(log,true)
	assert_true(visible_text(pc,"落地灯 · 已发送，等待设备响应"))
	assert_true(visible_text(pc,"空调 · 已发送，等待设备响应"))
	await wait_clock(1500)
	assert_false(visible_text(pc,"落地灯 · 已发送，等待设备响应"))
	assert_true(visible_text(pc,"空调 · 已发送，等待设备响应"))
	await wait_clock(1300)
	assert_true(visible_text(pc,"空调 · 设备没确认，请查看实际状态"))
	assert_false(visible_text(pc,"落地灯 · 设备没确认，请查看实际状态"))
	assert_eq(log.size(),4)
	pc.free()

func test_double_timeout():
	var log = []
	var pc = overlap_pc(log,false)
	await wait_clock(1500)
	assert_true(visible_text(pc,"落地灯 · 设备没确认，请查看实际状态"))
	assert_true(visible_text(pc,"空调 · 已发送，等待设备响应"))
	await wait_clock(1300)
	assert_true(visible_text(pc,"落地灯 · 设备没确认，请查看实际状态"))
	assert_true(visible_text(pc,"空调 · 设备没确认，请查看实际状态"))
	assert_eq(pc.states["did:lamp"].brightness,35)
	assert_true(pc.states["did:ac"].on)
	assert_eq(log.size(),4)
	await RenderingServer.frame_post_draw
	Engine.get_main_loop().root.get_texture().get_image().save_png("res://artifacts/verify/m6/polish-timeouts.png")
	pc.free()

func test_superseded_wait():
	var log = []
	var pc = overlap_pc(log,false)
	await wait_clock(500)
	pc.write_property("did:lamp","brightness",35)
	await wait_clock(900)
	assert_true(visible_text(pc,"落地灯 · 已发送，等待设备响应"))
	assert_true(visible_text(pc,"空调 · 已发送，等待设备响应"))
	assert_eq(log.size(),3)
	await wait_clock(450)
	assert_false(visible_text(pc,"落地灯 · 已发送，等待设备响应"))
	assert_true(visible_text(pc,"空调 · 已发送，等待设备响应"))
	assert_eq(log.size(),4)
	pc.free()

func test_unknown_until_sync():
	var seed = fresh()
	seed.resize(1,510)
	assert_true(await seed.publish())
	seed.store.release_editor_lock("home-a")
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = seed.root
	Engine.get_main_loop().root.add_child(pc)
	press(pc,"空调")
	assert_true(visible_text(pc.ui.card,"未知"))
	assert_true(visible_text(pc.layer,"未知"))
	for chip in pc.published.chips.values(): assert_eq(chip.text,"未知")
	assert_false(pc.states["did:ac"].has("temperature"))
	await RenderingServer.frame_post_draw
	Engine.get_main_loop().root.get_texture().get_image().save_png("res://artifacts/verify/m6/polish-unknown.png")
	pc.gateway.cloud.responder = func(_path,_payload,_headers):
		return {"code":0,"result":[{"did":"ac","room_id":"r1","category":"ac","name":"空调","on":true,"temperature":26},
			{"did":"lamp","room_id":"r1","category":"lamp","name":"落地灯","on":false},
			{"did":"curtain","room_id":"r1","category":"curtain","name":"窗帘","current_position":0}]}
	await pc.sync_devices()
	assert_eq(pc.published.chips["did:lamp"].text,"关")
	assert_eq(pc.published.chips["did:curtain"].text,"0%")
	assert_eq(pc.published.chips["did:ac"].text,"26°C")
	assert_true(visible_text(pc.layer,"0%"))
	press(pc,"空调")
	assert_true(visible_text(pc.ui.card,"26°C"))
	press(pc,"窗帘")
	assert_true(visible_text(pc.ui.card,"0%"))
	pc.free()

func test_discard_exit_restores_published_version():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-discard")
	var exits = []
	pc.quit_action = func(): exits.append(true)
	Engine.get_main_loop().root.add_child(pc)
	press(pc,"进入编辑")
	pc.add_item("furniture","保留")
	press(pc,"完成编辑")
	while pc.ws.busy: await Engine.get_main_loop().process_frame
	var version = pc.ws.home.map_version
	assert_eq(version,1)
	press(pc,"进入编辑")
	pc.add_item("furniture","草稿")
	assert_eq(pc.ws.store.load_home("home-a").home.furniture.size(),2)
	pc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	press(pc,"不保存退出")
	assert_eq(exits.size(),1)
	var reopened = load("res://ui/pc/workspace.gd").new(pc.data_root,"home-a")
	assert_false(reopened.recovered)
	assert_eq(int(reopened.home.map_version),version)
	assert_eq(reopened.home.furniture.size(),1)
	assert_eq(reopened.home.furniture[0].name,"保留")
	assert_false(reopened.home.has_unpublished_user_edits)
	assert_false(DirAccess.dir_exists_absolute(reopened.directory+"/v2"))
	pc.free()

func test_live_pair_panel_to_m5_review():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-mobile")
	var tree = Engine.get_main_loop()
	tree.root.add_child(pc)
	assert_true(pc.ws.import_catalog({"name":"家庭","rooms":{"study":"书房"},"devices":[{"did":"a","room_id":"study","name":"灯","model":"mock"}]}))
	pc.open_home("home-a")
	press(pc,"配对手机")
	var image = pc.ui.modal.find_children("*","TextureRect",true,false)[0].texture.get_image()
	var pipe = OS.execute_with_pipe("python",[ProjectSettings.globalize_path("res://tests/ui/pc/decode_pair.py")])
	pipe.stdio.store_line(Marshalls.raw_to_base64(image.save_png_to_buffer()))
	pipe.stdio.flush()
	var data = JSON.parse_string(pipe.stdio.get_line())
	assert_true(data is Dictionary and data.has("qr"))
	if not data is Dictionary or not data.has("qr"):
		pc.free()
		return
	assert_eq(data.home_id,"home-a")
	assert_eq(data.rooms.study,"书房")
	var client = load("res://ui/capture/capture_sync.gd").new()
	pc.add_child(client)
	assert_true(client.configure(data.host,data.qr,"local-test"))
	assert_true(await client.start_pairing())
	await tree.process_frame
	assert_true(pc.link.pin.length()==6 and pc.link.pin==client.pairing_code())
	assert_true(pc.pin_label.text.replace(" ","").ends_with(pc.link.pin))
	assert_false((await client.pair(client.pairing_code())).is_empty())
	var payload = JSON.parse_string(m5_wire().get_string_from_utf8())
	for key in payload.files: payload.files[key] = Marshalls.base64_to_raw(payload.files[key])
	var response = await client.upload(data.home_id,"study",payload)
	assert_true(response.get("stored",false))
	pc.clock_scan = 3
	await tree.process_frame
	await tree.process_frame
	assert_eq(pc.review.queue.size(),1)
	if pc.review.queue: assert_eq(pc.review.queue[0].room_id,"study")
	pc.free()

func test_live_reconcile_and_reopen():
	var ws = load("res://ui/pc/workspace.gd").new(fixture_root("-live"),"home-a")
	var entry = {"name":"家庭","rooms":{"r2":"书房"},"devices":[{"did":"a","room_id":"r2","name":"灯","model":"mock"},{"did":"b","room_id":"","name":"开关","model":"mock"}]}
	assert_true(ws.import_catalog(entry))
	assert_true(ws.place("did:a","r2",[100,100]))
	var obj = ws.create("furniture","r2","书桌",[200,100])
	assert_true(ws.edit("furniture",obj.furn_id,obj))
	var barriers = ws.stack.barriers.size()
	assert_true(ws.import_catalog(entry))
	assert_eq(ws.stack.barriers.size(),barriers)
	ws.store.release_editor_lock("home-a")
	var restored = load("res://ui/pc/workspace.gd").new(ws.root,"home-a")
	entry.devices[0].name = "阅读灯"
	assert_true(restored.import_catalog(entry))
	assert_eq(restored.home.devices.size(),2)
	assert_eq(restored.pending().size(),1)
	assert_eq(restored.home.furniture[0].name,"书桌")
	var d = restored.find("device","did:a")
	assert_eq(d.name,"阅读灯")
	assert_false(d.pending)
	assert_eq(int(d.position_cm[0]),100)
	assert_eq(int(d.position_cm[1]),100)

func test_discard_keeps_use_mode_placement():
	var pc = load("res://pc.tscn").instantiate()
	pc.data_root = fixture_root("-placement-discard")
	var exits = []
	pc.quit_action = func(): exits.append(true)
	Engine.get_main_loop().root.add_child(pc)
	var devices = []
	for id in ["a","b","c"]:
		devices.append({"did":id,"room_id":"study","name":id,"model":"mock"})
	assert_true(pc.ws.import_catalog({"name":"家庭","rooms":{"study":"书房"},"devices":devices}))
	pc.open_home("home-a")
	press(pc,"待放置 · a")
	pc.location = [100,125]
	pc.refresh()
	press(pc,"确认位置")
	assert_false(pc.editing)
	assert_false(pc.ws.failed)
	assert_false(pc.ws.before_edit.devices[0].pending)
	var version = int(pc.ws.home.map_version)
	var previous = pc.ws.before_edit
	press(pc,"进入编辑")
	assert_false(is_same(previous,pc.ws.before_edit))
	pc.add_item("furniture","草稿")
	press(pc,"待放置 · b")
	pc.location = [200,225]
	pc.refresh()
	var adapter = pc.ws.store.native_adapter
	pc.ws.store.native_adapter = null
	press(pc,"确认位置")
	assert_true(pc.ws.failed)
	assert_true(pc.ws.before_edit.devices[1].pending)
	assert_true(pc.ws.before_edit.furniture.is_empty())
	pc.ws.store.native_adapter = adapter
	press(pc,"返回重试")
	assert_false(pc.ws.failed)
	assert_true(pc.editing)
	assert_true(pc.ws.before_edit.furniture.is_empty())
	press(pc,"待放置 · c")
	pc.location = [300,325]
	pc.refresh()
	press(pc,"确认位置")
	assert_true(pc.ws.before_edit.devices[2].pending)
	pc.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	press(pc,"不保存退出")
	assert_eq(exits.size(),1)
	var reopened = load("res://ui/pc/workspace.gd").new(pc.data_root,"home-a")
	var saved = reopened.find("device","did:a")
	assert_false(saved.pending)
	assert_eq(saved.room_id,"study")
	assert_eq(int(saved.position_cm[0]),100)
	assert_eq(int(saved.position_cm[1]),125)
	assert_true(reopened.find("device","did:b").pending)
	assert_true(reopened.home.furniture.is_empty())
	assert_eq(int(reopened.home.map_version),version)
	assert_false(DirAccess.dir_exists_absolute(reopened.directory+"/v%d"%(version+1)))
	pc.free()
