extends "res://addons/gut/gut_test.gd"
const Gateway=preload("res://core/gateway/mi_home_gateway.gd")
const Channel=preload("res://core/gateway/mi_cloud_channel.gd")
func test_rc4_is_deterministic_and_skips():
 var a=Gateway.rc4_skip(PackedByteArray([1,2,3]),PackedByteArray([1,2,3]),1024)
 assert_eq(a.size(),3)
 assert_eq(a,Gateway.rc4_skip(PackedByteArray([1,2,3]),PackedByteArray([1,2,3]),1024))
func test_poll_chunks_and_local_errors():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new()
 c.responder=func(path,payload,headers): return {"code":0,"result":[{"did":"d","code":-704030013},{"did":"e","code":0,"value":1}]}
 
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c; g.start_polling(); var p=[]
 for i in 50: p.append({"did":str(i),"siid":1,"piid":1})
 var r=g.poll_properties(p); assert_eq(r.batches,3); assert_eq(r.errors.size(),3)
func test_write_once_code_one_no_retry():
 var c=load("res://core/gateway/mi_cloud_channel.gd").new(); c.responder=func(path,payload,headers): return {"code":1}
 var g=load("res://core/gateway/mi_home_gateway.gd").new(); g.cloud=c
 var r=g.write_once("/set",{},"curtain"); assert_true(r.accepted); assert_false(r.retry); assert_eq(r.request_count,1); assert_eq(r.verify_window_sec,6.0)

func test_rc4_known_vectors():
 # Self-contained KATs. Targets are task-fixed outputs, not Do1e production captures.
 var vectors=[
  {"key":PackedByteArray([1,2,3]),"plain":PackedByteArray([0x7c,0xa9,0xf8,0xe9,0xf5,0xa1,0x0e,0xc6]),"drop":0,"expected":"eb9f7781b734ca72"},
  {"key":PackedByteArray([4,5,6]),"plain":PackedByteArray([0xe4,0x87,0xe4,0x88,0x2d,0x42,0x56,0x4f]),"drop":1024,"expected":"30abbcc7c20b0160"},
  {"key":PackedByteArray([7,8,9]),"plain":PackedByteArray([1,2,3,4,5,6,7,8]),"drop":0,"expected":"d5f6238fd794d1ae"}
 ]
 for v in vectors: assert_eq(Gateway.rc4_skip(v.plain,v.key,v.drop).hex_encode(),v.expected)
func test_sha1_signature_vectors():
 assert_eq(Gateway.sha1_signature("/xa1b2",{},"sec"),"ef6cf51506aab627585bad4bafa703b9aa35c739")
 assert_eq(Gateway.sha1_signature("/a",{},"sec"),"ccc9627e483f3ffca00fbe3072810d8d76fa323b")
 assert_eq(Gateway.sha1_signature("/a",{},""),"2256c6ac80d3eb2693897a53c615c4840981e5aa")
func test_error_policy_table():
 for code in [-704030013,-704040002,-704040003,-704040999,-704083036,-704090001,-704010000,-704220008,-704220043]: assert_true(Gateway.ERROR_POLICIES.has(code))
 assert_eq(Gateway.ERROR_POLICIES[-704030013],"skip_unreadable")
 assert_eq(Gateway.ERROR_POLICIES[-704220008],"write_error")
