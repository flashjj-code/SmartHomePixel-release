extends Control

signal action_requested(action: String)
const Wood = preload("wood.gd")
const NAMES = {"ac":"空调","lamp":"落地灯","curtain":"窗帘","air":"空气净化器"}
const SHAPES = {
	"ac":[[277,70],[309,55],[317,59],[317,73],[284,90],[277,86]],
	"lamp":[[173,166],[189,166],[194,187],[182,190],[182,245],[190,248],[190,252],[173,252],[173,248],[180,245],[180,190],[168,187]],
	"air":[[452,221],[462,216],[471,221],[471,250],[462,254],[452,250]],
	"curtain":[[185,124],[265,86],[265,166],[255,169],[255,98],[195,127],[195,198],[185,202]]
}
var home
var desktop := false
var selected := ""
var card
var toast
var menu
var modal
var glow := Sprite2D.new()
var fade: Tween
var timer := Timer.new()
var wood
var buttons := {}
var back
var clock
var more
var whole := false

func _ready():
	home = get_parent()
	name = "Controls"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	home.room.add_child(glow)
	glow.name = "Layer5_SelectedDeviceGlow"
	glow.z_index = 60
	glow.centered = false
	glow.material = ShaderMaterial.new()
	glow.material.shader = preload("res://render/shaders/device_outline_glow.gdshader")
	timer.one_shot = true
	add_child(timer)
	timer.timeout.connect(hide_notice)
	resized.connect(layout)
	build()

func put(parent,node,x,y,w,h):
	parent.add_child(node)
	node.position = Vector2(x,y)
	node.size = Vector2(w,h)
	return node

func panel(parent,x,y,w,h):
	var p = put(parent,Panel.new(),x,y,w,h)
	p.add_theme_stylebox_override("panel",wood.box("surface",6,2,true))
	var step = put(p,Panel.new(),0,3,w,h)
	step.show_behind_parent = true
	step.mouse_filter = MOUSE_FILTER_IGNORE
	step.add_theme_stylebox_override("panel",wood.box("step",6,0))
	return p

func label_at(parent,s,x,y,w,h,fs := 14,ink := "ink"):
	var l = put(parent,Label.new(),x,y,w,h)
	l.text = s
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_color",wood.tone(ink))
	l.add_theme_font_size_override("font_size",fs)
	if fs in [15,16,24]:
		var font = wood.default_font.duplicate()
		font.font_weight = 700
		l.add_theme_font_override("font",font)
	return l

func button(parent,s,x,y,w,h,fn,fill := "surface",fs := 14,border := 2):
	var b = put(parent,Button.new(),x,y,w,h)
	b.text = s
	b.add_theme_font_size_override("font_size",fs)
	var floating = parent==self
	if floating:
		var step = put(b,Panel.new(),0,3,w,h)
		step.mouse_filter = MOUSE_FILTER_IGNORE
		step.show_behind_parent = true
		step.add_theme_stylebox_override("panel",wood.box("step",6,0))
	if parent==menu and not s.is_empty():
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	for key in ["normal","pressed","hover","disabled"]:
		var box = wood.box("sunken" if key=="hover" and fill=="surface" else fill,6 if floating else 4,border,floating)
		if b.alignment==HORIZONTAL_ALIGNMENT_LEFT: box.content_margin_left = 10
		b.add_theme_stylebox_override(key,box)
		b.add_theme_color_override("font_"+("" if key=="normal" else key+"_")+"color",wood.tone("contrast" if fill=="accent" else "ink"))
	if fn.is_valid(): b.pressed.connect(fn)
	b.button_down.connect(func(): b.position.y += 2)
	b.button_up.connect(func(): b.position.y -= 2)
	return b

func toggle(parent,x,y,on,fn,locked := false):
	var b = button(parent,"",x,y,40,24,Callable(),"accent" if on else "sunken")
	var knob = put(b,Panel.new(),20 if on else 4,4,16,16)
	knob.mouse_filter = MOUSE_FILTER_IGNORE
	knob.add_theme_stylebox_override("panel",wood.box("knob",2,0))
	b.pressed.connect(func():
		fn.call()
		if home.reduced: return
		var replacement = menu if menu.visible else card
		if not is_instance_valid(replacement): return
		for item in replacement.get_children():
			if item is Button and item.size.x==40 and item.get_child_count()>0:
				var thumb = item.get_child(0)
				thumb.create_tween().tween_property(thumb,"position:x",thumb.position.x,0.2).from(20 if on else 4))
	b.disabled = locked
	if locked: b.modulate.a = 0.45
	return b

func build():
	card = null
	for child in get_children():
		if child != timer:
			remove_child(child)
			child.queue_free()
	timer.stop()
	wood = Wood.new(home.night)
	theme = wood
	RenderingServer.set_default_clear_color(wood.tone("stage"))
	for id in ([] if desktop else NAMES.keys()):
		var hit = put(self,Button.new(),0,0,44,44)
		hit.flat = true
		for key in ["normal","hover","pressed","focus"]: hit.add_theme_stylebox_override(key,StyleBoxEmpty.new())
		hit.pressed.connect(select.bind(id))
		buttons[id] = [hit,button(self,"",0,0,54,24,select.bind(id),"surface",12)]
	back = button(self,"‹ 返回全屋",0,0,106,38,return_home)
	clock = button(self,"☾" if home.night else "☀",0,0,38,38,flip,"surface",17)
	more = button(self,"⋯",0,0,38,38,show_menu,"surface",17)
	menu = panel(self,0,58,200,136)
	menu.z_index = 6
	menu.hide()
	button(menu,"补拍房间",6,6,188,40,command.bind("补拍房间"),"surface",14,0)
	button(menu,"重试更新地图",6,46,188,40,command.bind("重试更新地图"),"surface",14,0)
	var line = put(menu,ColorRect.new(),6,86,188,1)
	line.color = wood.tone("sunken")
	label_at(menu,"精简动画",16,90,110,38)
	toggle(menu,144,97,home.reduced,calm)
	toast = label_at(self,"",0,12,0,38,13)
	toast.add_theme_stylebox_override("normal",wood.box("surface",6,2,true))
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.z_index = 5
	toast.hide()
	modal = put(self,ColorRect.new(),0,0,size.x,size.y)
	modal.color = wood.tone("scrim")
	modal.z_index = 8
	modal.hide()
	layout()

func return_home():
	whole = true
	home.resize_room(0.68)
	select("")

func flip():
	home.set_night(not home.night)
	build()

func calm():
	home.set_reduced(not home.reduced)
	build()
	menu.show()

func show_menu():
	select("")
	menu.visible = not menu.visible
	if menu.visible and size.x<560:
		timer.stop()
		toast.hide()


func command(key):
	menu.hide()
	action_requested.emit(key)
	if key=="重试更新地图": notice("电脑还没开机，开机后会自动更新")
	else: notice("补拍房间")

func rect_for(id):
	if desktop: return home.card_anchor(id)
	var rect := Rect2(Vector2(SHAPES[id][0][0],SHAPES[id][0][1]),Vector2.ZERO)
	for v in SHAPES[id]: rect = rect.expand(Vector2(v[0],v[1]))
	return home.room.transform * rect

func layout():
	if not is_instance_valid(clock): return
	if whole: home.resize_room(0.68)
	clock.position = Vector2(size.x-96,12)
	more.position = Vector2(size.x-50,12)
	back.position = Vector2(12,size.y-50)
	back.visible = not desktop and not whole
	clock.visible = not desktop
	more.visible = not desktop
	menu.position.x = size.x-212
	modal.size = size
	for id in ([] if desktop else NAMES.keys()):
		var rect = rect_for(id)
		var pair = buttons[id]
		pair[0].size = rect.size.max(Vector2(44,44))
		pair[0].position = rect.get_center()-pair[0].size/2
		var badge = pair[1]
		badge.show()
		var s = home.states[id]
		badge.position = rect.position+Vector2(rect.size.x/2-27,-28)
		badge.text = "离线" if s.get("offline") else ("关" if not s.get("on",true) else str(s.get("temperature",s.get("brightness",s.get("current_position",0))))+("°C" if id=="ac" else "%"))
		badge.add_theme_stylebox_override("normal",wood.box("accent" if selected==id else "surface",6,2,true))
		badge.add_theme_color_override("font_color",wood.tone("sub" if s.get("offline") else ("contrast" if selected==id else "ink")))
	if selected!="": show_card()
	if toast.visible: place_notice()

func select(id):
	selected = id
	if is_instance_valid(card):
		remove_child(card)
		card.queue_free()
		card = null
	glow.visible = not desktop and id!=""
	if not desktop and id!="":
		menu.hide()
		var poly := PackedVector2Array()
		for v in SHAPES[id]: poly.append(Vector2(v[0],v[1]))
		var mask := Image.create(640,360,false,Image.FORMAT_RGBA8)
		var r := Rect2i(home.room.transform.affine_inverse()*rect_for(id))
		for x in range(r.position.x,r.end.x):
			for y in range(r.position.y,r.end.y):
				if Geometry2D.is_point_in_polygon(Vector2(x,y),poly): mask.set_pixel(x,y,Color.WHITE)
		glow.texture = ImageTexture.create_from_image(mask)
	layout()

func change(key,value):
	if selected=="": return
	var s = home.states[selected].duplicate()
	if s.get("offline") or s.get("pending"): return
	if key=="temperature": value = clampi(value,16,30)
	if desktop:
		home.write_property(selected,key,value)
	else:
		s[key] = value
		home.apply_device(selected,s)
	layout()
	if key=="mode" and not home.reduced:
		var segment = card.find_child(value,true,false)
		segment.create_tween().tween_property(segment,"modulate:a",1.0,0.2).from(0.55)

func overlaps_badge(area: Rect2) -> bool:
	for pair in buttons.values():
		if area.intersects(pair[1].get_rect()): return true
	return false

func show_card():
	if is_instance_valid(card):
		remove_child(card)
		card.queue_free()
	var s = home.states[selected]
	var locked = s.get("offline",false) or s.get("pending",false)
	var read_only = desktop and home.connection and (not home.connection.writes_enabled or s.get("disconnected",false) or home.gateway.cloud.needs_login)
	locked = locked or read_only
	var kind = home.category(selected) if desktop else selected
	var h = 88 if locked else (156 if kind=="ac" else 110)
	var rect = rect_for(selected)
	var y = rect.end.y+10
	if y+h>size.y-62: y = rect.position.y-34-h
	var top = 104 if size.x<560 else 58
	var x = clampf(rect.get_center().x-122,226 if desktop else 12,size.x-256)
	var area = Rect2(x,clampf(y,top,maxf(top,size.y-h-62)),244,h)
	var above = Rect2(x,rect.position.y-34-h,244,h)
	if above.position.y>=top and overlaps_badge(area) and not overlaps_badge(above):
		area = above
	for pair in buttons.values():
		pair[1].visible = not area.intersects(pair[1].get_rect())
	card = panel(self,area.position.x,area.position.y,244,h)
	card.z_index = 3
	label_at(card,home.device_name(selected) if desktop else NAMES[selected],12,12,160,24,15,"sub" if locked else "ink")
	if desktop and home.connection:
		var model = home.ws.find("device",selected).get("model","")
		if model in CloudMiotTransport.APPLIANCES or model==CloudMiotTransport.SWITCH:
			label_at(card,home.device_metric(selected,true),12,42,220,30,14,"sub")
			return
	if desktop and not locked:
		var metric = home.device_metric(selected)
		if metric=="未知" or (kind=="ac" and not s.has("temperature")) or (kind=="lamp" and not s.has("brightness")):
			label_at(card,metric,12,42,220,30,14,"sub")
			if s.has("on") and kind!="curtain": toggle(card,192,12,s.on,change.bind("on",not s.on))
			return
	var on = s.get("on",true)
	if kind!="curtain": toggle(card,192,12,on,change.bind("on",not on),locked)
	if locked:
		card.modulate.a = 0.92
		var reason = "米家离线，暂时不能控制" if s.get("offline") else "先在电脑上确认位置，才能控制"
		if read_only: reason = "只读 · "+home.device_metric(selected)
		label_at(card,reason,12,44,220,28,13,"sub")
		return
	var row = put(card,Control.new(),12,70,220,h-82)
	if not on: row.modulate.a = 0.45
	if kind=="ac":
		label_at(card,("已关闭" if not on else {"cool":"制冷中","heat":"制热中","dry":"除湿中","fan":"送风中"}.get(s.get("mode",""),"运行中"))+("" if desktop else " · 室温 28°C"),12,40,220,22,12,"sub")
		for i in 2:
			var mode = ["cool","heat"][i]
			var segment = button(row,["制冷","制热"][i],i*110,0,110,32,change.bind("mode",mode),"accent" if s.get("mode")==mode else "sunken",13,0)
			segment.name = mode
			segment.disabled = not on
			var value = s.temperature+2*i-1
			button(row,["−","+"][i],186*i,40,34,34,change.bind("temperature",value),"sunken",18).disabled = not on or value<16 or value>30
		label_at(row,str(s.temperature)+"°C",40,40,140,34,24).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	else:
		if kind not in ["lamp","curtain"]:
			label_at(card,"已开启" if on else "已关闭",12,42,220,30,14,"sub")
			return
		var lamp = kind=="lamp"
		var key = "brightness" if lamp else "current_position"
		label_at(card,("亮着" if on else "关着") if lamp else "窗帘",12,40,220,22,12,"sub")
		label_at(row,"亮度" if lamp else "开合",0,0,36,24)
		var readout = label_at(row,str(s[key])+"%",176,0,44,24,15)
		var slider = put(row,HSlider.new(),40,0,128,22)
		slider.min_value = 1 if lamp and (not desktop or s[key]>0) else 0
		slider.value = s[key]
		slider.editable = on or (desktop and kind=="curtain")
		if desktop:
			slider.scrollable = false
			slider.focus_mode = Control.FOCUS_NONE
			slider.gui_input.connect(func(event):
				if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
					slider.accept_event())
			slider.drag_started.connect(func(): slider.set_meta("dragging",true))
			slider.drag_ended.connect(func(changed):
				slider.set_meta("dragging",false)
				if changed: home.write_property(selected,key,int(slider.value)))
		slider.value_changed.connect(func(v):
			readout.text = str(int(v))+"%"
			if desktop: return
			s[key] = int(v)
			home.apply_device(selected,s)
			buttons[selected][1].text = readout.text)

func sync_property(id,key,value):
	if selected!=id or not is_instance_valid(card): return
	if key not in ["brightness","current_position"] or value==null:
		show_card()
		return
	var sliders = card.find_children("*","HSlider",true,false)
	if sliders and not sliders[0].get_meta("dragging",false):
		if value==0: sliders[0].min_value = 0
		sliders[0].value = value

func place_notice():
	toast.size = Vector2(minf(size.x-(24 if size.x<560 else 220),wood.default_font.get_string_size(toast.text,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x+32),38)
	toast.position = Vector2((size.x-toast.size.x)/2,60 if size.x<560 else 12)

func notice(msg):
	if fade: fade.kill()
	if size.x<560: menu.hide()
	toast.text = msg
	place_notice()
	toast.show()
	toast.modulate.a = 1
	if not home.reduced:
		toast.modulate.a = 0
		fade = create_tween()
		fade.tween_property(toast,"modulate:a",1,0.25)
	timer.start(3.5)

func hide_notice():
	if home.reduced:
		toast.hide()
		return
	fade = create_tween()
	fade.tween_property(toast,"modulate:a",0,0.25)
	fade.parallel().tween_property(toast,"position:y",toast.position.y-10,0.25)
	fade.tween_callback(toast.hide)

func request_exit(pending,failed):
	if failed:
		dialog("有改动没保存上","退出会丢失上次成功保存后的改动。",["返回重试","放弃改动并退出"])
	elif pending:
		dialog("发现新设备待确认","先在电脑上确认位置，才能控制",["稍后","放进地图"])
	return not pending and not failed

func recovered(time,rooms,furniture,devices):
	dialog("上次没有正常退出","已恢复到 %s 的房屋状态：%d 个房间、%d 件家具、%d 个设备\n没保存的改动找不回了"%[time,rooms,furniture,devices],["知道了"])

func dialog(title,body,actions):
	for child in modal.get_children(): child.queue_free()
	modal.show()
	var w = minf(size.x-32,300)
	var h = 130+actions.size()*44
	var p = panel(modal,(size.x-w)/2,(size.y-h)/2,w,h)
	label_at(p,title,18,18,w-36,24,16)
	label_at(p,body,18,46,w-36,70,14,"sub").autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for i in actions.size():
		button(p,actions[i],18,116+i*44,w-36,36,finish.bind(actions[i]),"accent" if i==0 else "surface")

func finish(key):
	modal.hide()
	action_requested.emit(key)

func _unhandled_input(event):
	if event.is_action_pressed("ui_cancel"):
		if modal.visible: modal.hide()
		elif menu.visible: menu.hide()
		else: select("")
	elif event is InputEventMouseButton and event.pressed:
		if menu.visible: menu.hide()
		elif selected!="": select("")
		elif whole:
			whole = false
			home.resize_room()
			layout()
