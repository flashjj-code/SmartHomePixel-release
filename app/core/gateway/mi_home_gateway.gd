extends RefCounted
class_name MiHomeGateway
const MiCloudChannelScript = preload("res://core/gateway/mi_cloud_channel.gd")
const READ_ERRORS := [-704030013, -704220008]
const ERROR_POLICIES := {
 -704030013: "skip_unreadable",
 -704040002: "invalidate_spec",
 -704040003: "drop_property",
 -704040999: "unsupported",
 -704083036: "keep_last_isolate",
 -704090001: "offline",
 -704042011: "offline",
 -704010000: "device_denied",
 -704220008: "write_error",
 -704220043: "write_error"
}
var cloud: RefCounted
var credentials: Dictionary = {}
var credential_store: RefCounted
var logger: Callable
var polling := false
var backoff_sec := 0.0
var local_channel: RefCounted
var skipped_unreadable: Dictionary = {}
var last_values: Dictionary = {}
func _init(channel: RefCounted = null): cloud = channel if channel else MiCloudChannelScript.new()
static func rc4_skip(data: PackedByteArray, key: PackedByteArray, skip: int = 1024) -> PackedByteArray:
 if key.is_empty():
  return PackedByteArray()
 var s:=PackedByteArray(); for i in 256: s.append(i)
 var j:=0
 for i in 256: j=(j+s[i]+key[i%key.size()])&255; var t=s[i]; s[i]=s[j]; s[j]=t
 var i:=0; j=0; var out:=PackedByteArray()
 for n in data.size()+skip:
  i=(i+1)&255; j=(j+s[i])&255; var t=s[i]; s[i]=s[j]; s[j]=t
  if n>=skip: out.append(data[n-skip]^s[(s[i]+s[j])&255])
 return out
static func sha1_signature(path: String, params: Dictionary, security: String) -> String:
 var keys=params.keys(); keys.sort(); var text=path
 for k in keys: text+=str(k)+str(params[k])
 var context := HashingContext.new()
 context.start(HashingContext.HASH_SHA1)
 context.update((text+security).to_utf8_buffer())
 return context.finish().hex_encode()
static func build_signed_request(path: String, params: Dictionary, security: String, nonce: PackedByteArray) -> Dictionary:
 var signed_nonce := PackedByteArray()
 var key := security.to_utf8_buffer()
 if not key.is_empty(): signed_nonce = rc4_skip(nonce, key, 0)
 var signature := sha1_signature(path, params, security)
 return {"nonce": nonce, "signed_nonce": signed_nonce, "rc4_hash__": signed_nonce.hex_encode(), "signature": signature}
static func decrypt_response(data: PackedByteArray, security: String) -> PackedByteArray:
 return rc4_skip(data, security.to_utf8_buffer(), 1024)
func set_credential_store(store: RefCounted) -> void: credential_store=store
func store_credentials(value: Dictionary) -> void:
 credentials=value.duplicate(true)
 if credential_store: credential_store.save(credentials)
func login_session(qr_token: String) -> Dictionary:
 var r=cloud.request("/oauth/login",{"qr_token":qr_token})
 log_safe("login")
 if int(r.get("code",-1))==0: store_credentials(r.get("result",{}))
 return r
func renew_service_token() -> Dictionary:
 var source=credential_store.load() if credential_store else credentials
 var r=cloud.request("/home/renew_service_token",{"passToken":source.get("passToken","")})
 log_safe("renew")
 if int(r.get("code",-1))==0: store_credentials(source.merged(r.get("result",{}),true))
 return r
func log_safe(message: String, _fields: Dictionary = {}) -> void:
 if not logger.is_valid(): return
 if message not in ["login","renew","inventory","write_confirmed","write_accepted","write_failed","write_unknown"]:
  message="gateway"
 logger.call(message,{})
func _redact(value: Variant) -> Variant:
 if value is Dictionary:
  var out={}
  for key in value:
   if String(key).to_lower().contains("token") or String(key).to_lower() in ["ssecurity","localip","did","ssid","bssid","mac","mijia_did","parent_did"]: out[key]="[REDACTED]"
   else: out[key]=_redact(value[key])
  return out
 if value is Array:
  var out=[]
  for item in value: out.append(_redact(item))
  return out
 if value is String:
  return "[REDACTED]" if RegEx.create_from_string("(?i)token|[0-9a-f]{32}|localip|did|ssid|mac").search(value) else value
 return value
func list_devices(home_id: String) -> Dictionary: return cloud.request("/home/device_list",{"home_id":home_id})
func reconcile_inventory(home_id: String, homes: Array, rooms: Array, devices: Array, placement: RefCounted, undo: RefCounted) -> Dictionary:
 for d in devices: placement.remember(d)
 if undo.has_method("push_barrier"): undo.push_barrier(home_id, "MIJIA_CLOUD_RECONCILE")
 return {"home_id":home_id,"homes":homes.size(),"rooms":rooms.size(),"devices":devices.size(),"unassigned":devices.filter(func(d): return bool(d.get("unassigned",false))).size()}
func normalize_devices(raw: Array, rooms: Array = []) -> Array:
 var room_ids={}; for room in rooms: room_ids[String(room.get("id",room.get("room_id","")))]=true
 var out=[]
 for d in raw:
  var item=d.duplicate(true); var did=String(item.get("did",item.get("mijia_did",""))); item["mijia_did"]=did; item["device_key"]=did; item["room_id"]=String(item.get("room_id","")); item["unassigned"]=item.room_id.is_empty() or not room_ids.has(item.room_id); out.append(item)
 return out
func start_polling() -> void: polling=true
func stop_polling() -> void: polling=false
func poll_properties(props: Array, visible: Array = [], batch_size: int = 24) -> Dictionary:
 var size=clampi(batch_size,1,30); var result=[]; var errors=[]
 if not polling and props.size()>0: return {"values":[],"errors":[],"batches":0,"stopped":true}
 var ordered := visible.duplicate()
 for p in props:
  if not ordered.has(p): ordered.append(p)
 props = ordered
 props = props.filter(func(p): return not skipped_unreadable.has(_property_key(p)))
 for start in range(0,props.size(),size):
  var response=cloud.request("/miotspec/prop/get",{"params":props.slice(start,start+size)})
  if int(response.get("code",0))!=0: backoff_sec=min(30.0,max(1.0,backoff_sec*2.0)); continue
  backoff_sec=0.0
  for row in response.get("result",[]):
   var code := int(row.get("code",0)); var key := _property_key(row)
   if code == 0:
    last_values[key] = row.duplicate(true); result.append(row); continue
   var policy: String = ERROR_POLICIES.get(code, "keep_last_isolate")
   match policy:
    "skip_unreadable": skipped_unreadable[key] = true; errors.append(row)
    "keep_last_isolate":
     if last_values.has(key): result.append(last_values[key])
     else: errors.append(row)
    "drop_property", "invalidate_spec", "unsupported", "offline", "device_denied", "write_error": errors.append(row)
    _: result.append(row)
 return {"values":result,"errors":errors,"batches":ceili(float(props.size())/size),"backoff_sec":backoff_sec}
func _property_key(p: Dictionary) -> String:
 return "%s/%s/%s" % [p.get("did",""), p.get("siid",""), p.get("piid","")]
static func matching(response, prop):
 var rows=response.get("result")
 if not rows is Array or not prop is Dictionary or not prop.get("did") is String: return {}
 var siid=response_code(prop.get("siid"))
 var piid=response_code(prop.get("piid"))
 if siid==null or piid==null: return {}
 var found={}
 for row in rows:
  if not row is Dictionary or not row.get("did") is String: continue
  if row.did==prop.did and response_code(row.get("siid"))==siid and response_code(row.get("piid"))==piid:
   if found: return {}
   found=row
 return found

static func response_code(value):
 # Godot JSON numbers are floats. Never truncate fractional or coerce string codes.
 if value is float and is_finite(value) and abs(value)<=2147483648 and value==floor(value): return int(value)
 return value if value is int else null

static func usable_source(data):
 if not data.has("datasource"): return true
 return response_code(data.datasource) in [0,1,2]

static func write_state(response, prop):
 var top=response_code(response.get("code"))
 var row=matching(response,prop)
 var item=response_code(row.get("code"))
 if row.has("code") and item==null: return "unknown"
 if response.get("blocked",false): return "failed"
 if -704083036 in [top,item]: return "unknown"
 if item!=null and item not in [0,1] and item not in ERROR_POLICIES.keys(): return "unknown"
 if top in [0,1]:
  if item in [0,1]: return "accepted" if 1 in [top,item] else "confirmed"
  if item in ERROR_POLICIES.keys(): return "failed"
 elif (top in ERROR_POLICIES.keys() or top in [401,403,429,3]) and item not in [0,1]:
  return "failed"
 return "unknown"

func write_once(path: String, payload: Dictionary, category: String = "other") -> Dictionary:
 var rows=payload.get("params",[])
 var prop=rows[0] if rows is Array and rows.size()==1 and rows[0] is Dictionary else {}
 var response=await cloud.request(path,payload)
 var state=write_state(response,prop)
 var window=1.2 if category in ["light","lamp","switch","socket","plug","outlet"] else (8.0 if category in ["curtain","vacuum","robot_vacuum"] else 2.5)
 log_safe("write_"+state)
 var code=matching(response,prop).get("code",response.get("code",-1))
 return {"code":code,"state":state,"accepted":state=="accepted","success":state=="confirmed","verify_window_sec":window,"request_count":cloud.request_count(path),"retry":false}

func read_batch(params: Array, direct=false, cache=false):
 var payload={"params":params}
 if direct: payload.datasource=2
 elif cache: payload.datasource=3
 return await cloud.request("/miotspec/prop/get",payload)

func verify_readback(_path: String, payload: Dictionary, direct=true) -> Dictionary:
 var params=payload.duplicate()
 params.erase("value")
 var response=await read_batch([params],direct)
 var row=matching(response,params)
 var usable=usable_source(response) and usable_source(row)
 var actual=row.get("value") if usable and response_code(response.get("code"))==0 and response_code(row.get("code"))==0 else null
 var target=payload.value
 var comparable=typeof(actual)==typeof(target) or ((actual is int or actual is float) and (target is int or target is float))
 var confirmed=comparable and actual==target
 return {"actual":actual if comparable else null,"state":"confirmed" if confirmed else "unconfirmed","message":"" if confirmed else "设备没确认，请查看实际状态"}

# Live inventory uses an asynchronous, read-only channel. No command retries.
func connect_inventory(source: Dictionary, show_qr := Callable()) -> Dictionary:
 if show_qr.is_valid():
  if not await cloud.authorize(show_qr): return {}
 elif not cloud.use_session(source):
  return {}
 elif not cloud.auth.has_all(["serviceToken","ssecurity","cUserId"]) or int(cloud.auth.get("expireTime",0))<=Time.get_unix_time_from_system()*1000:
  if not await cloud.authorize(Callable()): return {}
 var catalog = await cloud.inventory()
 if cloud.needs_login and not cloud.cancelled:
  # Renew for the next explicit sync, never replay the failed inventory.
  if not cloud.renewed: await cloud.authorize(Callable())
  else: cloud.renewed = false
 if catalog and not cloud.cancelled: credentials = cloud.auth.duplicate()
 return catalog
