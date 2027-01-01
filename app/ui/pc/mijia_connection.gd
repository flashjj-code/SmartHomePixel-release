extends RefCounted

const Transport = preload("res://core/gateway/cloud_miot_transport.gd")
const Platform = preload("res://ui/pc/pc_sync.gd")
var pc: Node
var running = false
var current
var import_path = ""
var last_mode = ""
var counts = []
var inventory = {}
var writes_enabled = true

func select_home(id):
	pc.gateway.cloud.select_home(inventory.get(id,[]))
	pc.gateway.cloud.writes_enabled = writes_enabled

func disconnect_account():
	pc.reset_requests()
	pc.gateway.cloud.cancel()
	pc.gateway.credentials.clear()
	pc.gateway = MiHomeGateway.new(Transport.new(pc))
	current = null
	inventory.clear()
	pc.runtime.clear()
	pc.states = {}
	pc.runtime[pc.ws.home.home_id] = pc.states
	pc.refresh()

func logout():
	if running: return
	disconnect_account()
	var result = platform({"cmd":"mi_logout"})
	pc.ui.notice("已退出米家" if result.get("ok",false) else "本机会话未完全删除，请检查 Windows 凭据管理器")


func _init(owner):
	pc = owner
	pc.gateway.cloud = Transport.new(pc)

func restore():
	var result = platform({"cmd":"mi_load"})
	if result.has("error"):
		pc.ui.notice("无法读取米家会话，请检查 Windows 凭据管理器后重启")
		return
	pc.gateway.credentials = result

func platform(req):
	var helper = Platform.new()
	var result = helper.platform(req)
	helper.free()
	return result

func local_session():
	var paths = [import_path]
	if not import_path and pc.data_root=="user://pc":
		paths = [ProjectSettings.globalize_path("res://../.mijia-auth/auth.json"),
			OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("智能家居/.mijia-auth/auth.json")]
	for path in paths:
		if path and FileAccess.file_exists(path):
			var f = FileAccess.open(path,FileAccess.READ)
			if f and f.get_length()<=65536: return Transport.parse(f.get_as_text())
	return {}

func cancel():
	if running: current.cancel()

func show_code(url):
	var result = platform({"cmd":"login_qr","data":url})
	if not result.has("png"): return false
	var image = Image.new()
	if image.load_png_from_buffer(Marshalls.base64_to_raw(result.png))!=OK: return false
	pc.show_qr(image,"米家扫码登录","取消连接")
	return true

func connect_account(mode):
	if running or pc.ws.busy or pc.ws.failed: return
	pc.reset_requests()
	pc.gateway.cloud.cancel()
	for state in pc.states.values(): state.disconnected = true
	running = true
	last_mode = mode
	current = Transport.new(pc)
	var client = MiHomeGateway.new(current)
	var source = local_session() if mode=="导入本机会话" else pc.gateway.credentials
	pc.ui.dialog("连接米家","正在连接",["取消连接"])
	var catalog = await client.connect_inventory(source,show_code if mode=="扫码登录" else Callable())
	running = false
	if current.cancelled: return
	pc.ui.modal.hide()
	if not catalog:
		if current.needs_login and not current.renewed:
			pc.ui.dialog("登录已失效","请重新登录",["扫码登录","导入本机会话","取消"])
			return
		if current.renewed and current.needs_login:
			pc.gateway.credentials = current.auth.duplicate()
			pc.ui.dialog("会话已续期","请重新同步",["同步设备","取消"])
			return
		current.auth.clear()
		pc.ui.dialog("连接失败",current.failure if current.failure else "会话不可用或已过期",["重试连接","扫码登录","导入本机会话","取消"])
		return
	pc.runtime.clear()
	pc.states = {}
	inventory.clear()
	pc.gateway = client
	var saved = pc.data_root!="user://pc" or platform({"cmd":"mi_save","session":client.credentials}).get("ok",false)
	if not apply(catalog):
		pc.ui.dialog("同步未完成","本地保存失败",["取消"])
		return
	pc.ui.notice("已同步 %d 个家庭 · %d 个房间 · %d 台设备"%counts if saved else "已同步，会话仅本次有效")

func apply(catalog):
	var previous = pc.ws.home.home_id
	var names = {}
	var rooms = 0
	var devices = 0
	var registered = {}
	for id in catalog:
		var entry = catalog[id]
		var workspace = pc.ws if id==previous else pc.Workspace.new(pc.data_root,id)
		var ok = workspace.import_catalog(entry)
		if id!=previous: workspace.store.release_editor_lock(id)
		if not ok: return false
		registered[id] = workspace.server.homes[id]
		names[id] = entry.name
		rooms += entry.rooms.size()
		devices += entry.devices.size()
	counts = [names.size(),rooms,devices]
	pc.ws.store.release_editor_lock(previous)
	pc.shared.homes = registered
	pc.homes = names
	for id in catalog: inventory[id] = catalog[id].devices
	pc.open_home(previous if names.has(previous) else names.keys()[0])
	return true
