extends "res://addons/gut/gut_test.gd"

const Transport = preload("res://core/gateway/cloud_miot_transport.gd")

class Pages extends Transport:
	var loop = false
	var pages = 0
	func query(path,payload):
		if path==HOMES:
			return {"homelist":[{"id":"1","uid":2,"roomlist":[{"id":3,"name":"书房","dids":["a"]}]},{"id":"2","uid":4,"roomlist":[]}]}
		pages += 1
		if payload.home_id==2: return {"device_info":[{"did":"a","name":"副本"}]}
		var row = {"did":"a","name":"灯","token":"ignored","localip":"ignored"}
		if not payload.start_did or loop: return {"device_info":[row],"has_more":true,"max_did":"a"}
		return {"device_info":[row,{"did":"b"}]}

func test_read_only_transport():
	var t = Transport.new(null)
	var client = MiHomeGateway.new(t)
	for path in ["/miotspec/prop/set","/miotspec/action","/scene/start","/miotspec/prop/get"]:
		assert_false(client.write_once(path,{}).success)
		assert_eq(Transport.route(Transport.API+path,true),"")
	assert_eq(t.request_count(),0)
	assert_eq(t.stats.blocked,4)
	assert_eq(Transport.route(Transport.API+Transport.HOMES,true),"homes")
	assert_eq(Transport.route(Transport.API+Transport.DEVICES,true),"devices")
	assert_eq(Transport.route(Transport.API+Transport.HOMES+"?redirect=1",true),"")
	assert_eq(Transport.route("https://account.xiaomi.com.example.org/longPolling/loginUrl?",false),"")
	assert_eq(Transport.route("http://account.xiaomi.com/longPolling/loginUrl?",false),"")
	assert_false(t.use_session({"userId":"1","deviceId":"a","passToken":"bad\r\nheader"}))

func test_pages_duplicates_and_private_fields():
	var t = Pages.new(null)
	var result = await t.inventory()
	assert_eq(t.pages,3)
	assert_eq(result["1"].devices.size(),2)
	assert_eq(result["1"].devices[0].room_id,"3")
	assert_eq(result["2"].devices[0].room_id,"")
	assert_eq(result["2"].devices[0].name,"副本")
	assert_false(JSON.stringify(result).contains("ignored"))

func test_repeated_cursor_rejects_partial_inventory():
	var t = Pages.new(null)
	t.loop = true
	assert_true((await t.inventory()).is_empty())
	assert_eq(t.pages,2)

class Expired extends Transport:
	var renewals = 0
	var reads = 0
	func authorize(_show_qr):
		renewals += 1
		renewed = true
		return true
	func inventory():
		reads += 1
		needs_login = true
		return {}

func test_expiration_renews_once_without_replay():
	var session = {"userId":"1","deviceId":"mock","passToken":"mock","ssecurity":"YQ==","serviceToken":"mock","cUserId":"mock"}
	for expiry in ["0","4102444800000"]:
		var t = Expired.new(null)
		session.expireTime = expiry
		var client = MiHomeGateway.new(t)
		assert_true((await client.connect_inventory(session)).is_empty())
		assert_eq(t.renewals,1)
		assert_eq(t.reads,1)
		assert_true(client.credentials.is_empty())

func test_passport_regional_endpoints():
	for prefix in ["","ak.","c3."]:
		assert_true(Transport.passport_url("https://"+prefix+"account.xiaomi.com/longPolling/login?test",false))
		assert_true(Transport.passport_url("https://"+prefix+"lp.account.xiaomi.com/lp/test",true))
	assert_false(Transport.passport_url("https://ak.lp.account.xiaomi.com.example.org/lp/test",true))
	assert_false(Transport.passport_url("https://ak.lp.account.xiaomi.com/lp/../test",true))
	assert_false(Transport.passport_url("https://other.lp.account.xiaomi.com/lp/test",true))

class JsonReply extends Transport:
	var body_text = ""
	func http(_url,_headers=[],_body="",_timeout=12):
		return parse(body_text)

func test_query_json_auth_codes():
	for code in [3,-704010000,401]:
		var t = JsonReply.new(null)
		t.auth = {"ssecurity":"YQ==","serviceToken":"mock","cUserId":"mock","deviceId":"mock"}
		t.body_text = '{"code":%d}'%code
		assert_true((await t.query(Transport.HOMES,{})).is_empty())
		assert_true(t.needs_login)
