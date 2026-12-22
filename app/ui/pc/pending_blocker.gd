extends RefCounted

static func show(pc):
	var list = pc.ws.pending()
	var ui = pc.ui
	if pc.placing=="":
		ui.dialog("发现 %d 个新设备"%list.size(),"放好它们的位置，才能继续"+("编辑" if pc.editing else "使用"),["放置"])
		return
	var bar = ui.panel(pc.layer,244,16,990,54)
	ui.label_at(bar,pc.ws.find("device",pc.placing).name,16,8,150,36,15)
	if pc.target=="":
		ui.label_at(bar,"先选择它所在的房间",164,8,180,36)
		var picker = ui.put(bar,OptionButton.new(),350,8,200,36)
		picker.add_item("选择房间")
		for r in pc.ws.rooms(): picker.add_item(r.name)
		picker.item_selected.connect(func(i):
			if i>0:
				pc.target = pc.ws.rooms()[i-1].room_id
				pc.refresh())
	else:
		ui.label_at(bar,pc.ws.find("room",pc.target).name+" · 拖动到实际位置",164,8,340,36)
		ui.button(bar,"确认位置",844,8,130,36,pc.confirm_position,"accent").disabled = pc.location.is_empty()
