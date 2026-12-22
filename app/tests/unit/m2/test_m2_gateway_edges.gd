extends "res://addons/gut/gut_test.gd"
const Gateway=preload("res://core/gateway/mi_home_gateway.gd")
const Channel=preload("res://core/gateway/mi_cloud_channel.gd")
const Store=preload("res://core/gateway/mi_credential_store.gd")
const Lan=preload("res://core/gateway/lan_miio_channel.gd")
func test_auth_and_store_and_safe_log():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new(); c.responder=func(path,payload,headers): return {"code":0,"result":{"passToken":"p","serviceToken":"s"}}
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c; var s=load("res://core/gateway/mi_credential_store.gd").new(); g.set_credential_store(s); g.logger=func(msg,fields): assert_false(fields.has("serviceToken")); g.login_session("qr"); g.renew_service_token(); assert_eq(s.load().passToken,"p")
func test_inventory_boundaries_and_subdevice():
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); var d=g.normalize_devices([{"did":"a.s1","room_id":"","localip":"2001:db8::1"},{"did":"b","room_id":"r","localip":"8.8.8.8"}],[{"id":"r"}]); assert_true(d[0].unassigned); assert_eq(d[0].mijia_did,"a.s1"); assert_eq(d[1].localip,"8.8.8.8")
func test_polling_foreground_background_and_batches():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new(); c.responder=func(path,payload,headers): return {"code":0,"result":[]}
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c; var p=[]
 for i in 61: p.append({"did":str(i)})
 assert_true(g.poll_properties(p).stopped)
 g.start_polling()
 var r=g.poll_properties(p,[],20); assert_eq(r.batches,4)
 g.stop_polling(); assert_true(g.poll_properties(p).stopped)
func test_property_errors_are_local():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new(); c.responder=func(path,payload,headers): return {"code":0,"result":[{"code":-704220008},{"code":-704030013},{"code":0,"value":1}]}
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c; g.start_polling(); var r=g.poll_properties([{"did":"a"}]); assert_eq(r.errors.size(),2); assert_eq(r.values.size(),1)
func test_write_success_failure_and_windows_once():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new(); c.responder=func(path,payload,headers): return {"code":0}
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c; assert_true(g.write_once("/x",{},"light").success); assert_eq(c.request_count("/x"),1); c.responder=func(path,payload,headers): return {"code":-1,"message":"timeout"}; assert_eq(g.write_once("/x",{},"other").code,-1); assert_eq(c.request_count("/x"),2)
func test_lan_channel_is_reserved(): assert_eq(load("res://core/gateway/lan_miio_channel.gd").new().request("/x").code,-1)
func test_verify_readback_is_read_only():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new(); c.responder=func(path,payload,headers): return {"code":0,"result":[{"value":true}]}
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c
 assert_eq(g.write_once("/set",{"did":"d","siid":2,"piid":3,"value":true}).request_count,1)
 var r=g.verify_readback("/set",{"did":"d","siid":2,"piid":3,"value":true})
 assert_eq(c.request_count("/set"),1); assert_eq(c.request_count("/miotspec/prop/get"),1); assert_eq(c.requests[1].payload.params[0].did,"d"); assert_false(c.requests[1].payload.params[0].has("value")); assert_eq(r.state,"confirmed"); assert_false(r.message.contains("再点"))


