extends RefCounted
class_name CloudMiotTransport

const ACCOUNT = "https://account.xiaomi.com"
const LOGIN = ACCOUNT+"/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN"
const QR = ACCOUNT+"/longPolling/loginUrl?"
const API = "https://api.mijia.tech/app"
const HOMES = "/v2/homeroom/gethome_merged"
const DEVICES = "/home/home_device_list"
const FIELDS = ["ua","deviceId","pass_o","passToken","userId","cUserId","ssecurity","serviceToken","expireTime"]
var host: Node
var auth = {}
var active: HTTPRequest
var stats = {"login":0,"homes":0,"devices":0,"blocked":0}
var failure = ""
var cancelled = false
var renewed = false
var needs_login = false

func _init(parent):
	host = parent

# M2 synchronous property and action calls are never forwarded.
func request(_path, _payload={}, _headers={}):
	stats.blocked += 1
	return {"code":-1}

func cancel():
	cancelled = true
	if is_instance_valid(active):
		active.cancel_request()
		active.request_completed.emit(HTTPRequest.RESULT_REQUEST_FAILED,0,PackedStringArray(),PackedByteArray())

func request_count(path=""):
	if path==HOMES: return stats.homes
	if path==DEVICES: return stats.devices
	return stats.login+stats.homes+stats.devices if path=="" else 0

static func parse(text):
	var parser = JSON.new()
	if parser.parse(text.trim_prefix("&&&START&&&"))==OK and parser.data is Dictionary:
		return parser.data
	return {}

static func identifier(value):
	if value is float: return str(int(value))
	return str(value) if value!=null else ""

func use_session(source):
	auth = {}
	for field in FIELDS:
		var value = identifier(source.get(field))
		if value.is_empty(): continue
		for c in value:
			if c.unicode_at(0)<32 or c.unicode_at(0)>126 or (field!="ua" and c==";"): return false
		auth[field] = value
	if auth.has("ssecurity"):
		var encoded = RegEx.new()
		encoded.compile("^[A-Za-z0-9+/]+={0,2}$")
		if auth.ssecurity.length()%4 or not encoded.search(auth.ssecurity): return false
	return auth.has_all(["userId","passToken","deviceId"]) and auth.userId.is_valid_int()

static func passport_url(url, poll):
	var pattern = RegEx.new()
	var suffix = "lp[.]account[.]xiaomi[.]com/lp/" if poll else "account[.]xiaomi[.]com/longPolling/login"
	pattern.compile("^https://((c[0-9]+|ak)[.])?"+suffix)
	return pattern.search(url)!=null and not ".." in url.get_slice("?",0)

static func route(url, post):
	if post:
		if url==API+HOMES: return "homes"
		if url==API+DEVICES: return "devices"
	elif url==LOGIN or url.begins_with(QR) or passport_url(url,true):
		return "login"
	elif url.begins_with("https://sts.api.mijia.tech/mijia/sts?"):
		return "login"
	return ""

func http(url, headers=[], body="", timeout=12):
	var kind = route(url,body!="")
	if kind=="" or "\r" in url or "\n" in url or "\\" in url:
		stats.blocked += 1
		failure = "地址被拒绝"
		return {}
	if cancelled or active: return {}
	active = HTTPRequest.new()
	host.add_child(active)
	active.set_tls_options(TLSOptions.client())
	active.max_redirects = 0
	active.body_size_limit = 16777216
	active.timeout = timeout
	headers.append("User-Agent: "+auth.get("ua","Android-12-7.0.0-Xiaomi-MIUI-MiHome-9.0.0"))
	headers.append("Content-Type: application/x-www-form-urlencoded")
	stats[kind] += 1
	var reply = []
	if active.request(url,headers,HTTPClient.METHOD_GET if body=="" else HTTPClient.METHOD_POST,body)==OK:
		reply = await active.request_completed
	active.queue_free()
	active = null
	if not reply or reply[0]!=HTTPRequest.RESULT_SUCCESS:
		failure = "连接失败"
		return {}
	if reply[1]!=200:
		failure = "服务拒绝请求"
		return {"code":reply[1]}
	var text = reply[3].get_string_from_utf8()
	if kind!="login" and not text.begins_with("{"): return {"_cipher":text}
	var data = parse(text)
	for line in reply[2]:
		if line.to_lower().begins_with("set-cookie:"):
			var pair = line.substr(11).strip_edges().get_slice(";",0).split("=",true,1)
			if pair.size()==2 and pair[0] in FIELDS and pair[1]!="": data[pair[0]] = pair[1]
	return data

func authorize(show_qr: Callable):
	var scan = show_qr.is_valid()
	if scan: auth = {"deviceId":Crypto.new().generate_random_bytes(8).hex_encode()}
	var cookies = "uLocale=zh_CN"
	for field in ["deviceId","pass_o","userId","cUserId","passToken"]:
		if auth.has(field): cookies += "; "+field+"="+auth[field]
	var login = await http(LOGIN,["Cookie"+": "+cookies])
	if scan:
		var query = str(login.get("location","")).get_slice("?",1)
		if not query: return false
		var info = await http(QR+query+"&theme=&bizDeviceType=&_hasLogo=false&_qrsize=240&_dc="+str(int(Time.get_unix_time_from_system()*1000)))
		if not passport_url(str(info.get("loginUrl","")),false) or not passport_url(str(info.get("lp","")),true): return false
		if not show_qr.call(info.loginUrl): return false
		login = await http(str(info.lp),[],"",125)
	if login.get("code",0)!=0 or not login.has_all(["location","ssecurity"]): return false
	var callback = str(login.location)
	if not callback.begins_with("https://sts.api.mijia.tech/mijia/sts?"): return false
	var ticket = await http(callback)
	if not ticket.has("serviceToken"): return false
	var updated = auth.duplicate()
	updated.merge(login,true)
	updated.merge(ticket,true)
	updated.expireTime = int((Time.get_unix_time_from_system()+86400*29)*1000)
	renewed = use_session(updated) and auth.has_all(["ssecurity","serviceToken","cUserId"])
	return renewed

static func digest(algorithm, bytes):
	var hash = HashingContext.new()
	hash.start(algorithm)
	hash.update(bytes)
	return hash.finish()

static func signature(path, fields, key):
	var parts = ["POST",path]
	for k in fields: parts.append(k+"="+fields[k])
	parts.append(Marshalls.raw_to_base64(key))
	return Marshalls.raw_to_base64(digest(HashingContext.HASH_SHA1,"&".join(parts).to_utf8_buffer()))

func query(path, payload):
	if path not in [HOMES,DEVICES]: return request(path)
	var nonce = Crypto.new().generate_random_bytes(8)
	var minutes = int(Time.get_unix_time_from_system()/60)
	for shift in [24,16,8,0]: nonce.append((minutes>>shift)&255)
	var key = digest(HashingContext.HASH_SHA256,Marshalls.base64_to_raw(auth.ssecurity)+nonce)
	var fields = {"data":JSON.stringify(payload)}
	fields.rc4_hash__ = signature(path,fields,key)
	for k in fields:
		fields[k] = Marshalls.raw_to_base64(MiHomeGateway.rc4_skip(fields[k].to_utf8_buffer(),key))
	fields.signature = signature(path,fields,key)
	fields.ssecurity = auth.ssecurity
	fields._nonce = Marshalls.raw_to_base64(nonce)
	var cookie = "cUserId=%s; yetAnotherServiceToken=%s; serviceToken=%s; PassportDeviceId=%s; countryCode=CN; locale=zh_CN; timezone_id=Asia/Shanghai"%[auth.cUserId,auth.serviceToken,auth.serviceToken,auth.deviceId]
	var headers = ["Cookie"+": "+cookie,"miot-encrypt-algorithm: ENCRYPT-RC4","x-xiaomi-protocal-flag-cli: PROTOCAL-HTTP2"]
	var response = await http(API+path,headers,HTTPClient.new().query_string_from_dict(fields))
	if response.has("_cipher"):
		var raw = MiHomeGateway.rc4_skip(Marshalls.base64_to_raw(response._cipher),key)
		if raw.slice(0,2)==PackedByteArray([31,139]): raw = raw.decompress_dynamic(33554432,FileAccess.COMPRESSION_GZIP)
		response = parse(raw.get_string_from_utf8())
	var code = int(response.get("code",-1))
	if code!=0:
		needs_login = code in [401,3,-704010000]
		if not failure: failure = "登录已失效" if needs_login else "清单查询失败"
		return {}
	return response.get("result",{})

func inventory():
	var result = await query(HOMES,{"fg":true,"fetch_share":true,"fetch_share_dev":true,"fetch_cariot":true,"limit":300,"app_ver":7,"plat_form":0})
	if not result is Dictionary or not result.get("homelist") is Array or result.get("has_more",false): return {}
	var catalog = {}
	for home in result.homelist:
		if not home is Dictionary or not home.get("roomlist",[]) is Array: return {}
		var id = identifier(home.get("id"))
		if catalog.has(id) or not id.is_valid_int() or not LanSyncServer._safe_component(id) or not home.has("uid"): return {}
		var rooms = {}
		var assignment = {}
		for room in home.get("roomlist",[]):
			if not room is Dictionary or not room.has("id") or not room.get("dids",[]) is Array: return {}
			var rid = identifier(room.id)
			if not LanSyncServer._safe_component(rid): return {}
			rooms[rid] = str(room.get("name","房间"))
			for did in room.get("dids",[]): assignment[identifier(did)] = rid
		var devices = {}
		var seen = {}
		var cursor = ""
		while true:
			if seen.has(cursor) or seen.size()>=100: return {}
			seen[cursor] = true
			var page = await query(DEVICES,{"home_owner":int(home.uid),"home_id":int(id),"limit":100,"start_did":cursor,
				"get_split_device":true,"support_smart_home":true,"get_cariot_device":true,"get_third_device":true})
			if not page is Dictionary or not page.get("device_info") is Array: return {}
			for row in page.device_info:
				if not row is Dictionary: return {}
				var did = identifier(row.get("did"))
				if not did or identifier(row.get("home_id",id))!=id: return {}
				var rid = assignment.get(did,identifier(row.get("room_id")))
				devices[did] = {"did":did,"name":str(row.get("name","设备")),"model":str(row.get("model","")),"room_id":rid if rooms.has(rid) else ""}
			if not page.get("has_more",false): break
			cursor = identifier(page.get("max_did"))
			if not cursor: return {}
		catalog[id] = {"name":str(home.get("name","我的家")),"rooms":rooms,"devices":devices.values()}
	return catalog
