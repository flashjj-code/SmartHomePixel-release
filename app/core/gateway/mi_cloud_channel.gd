extends RefCounted
class_name MiCloudChannel

var requests: Array = []
var responder: Callable
func _init(response: Callable = Callable()): responder = response
func request(path: String, payload: Dictionary = {}, headers: Dictionary = {}) -> Dictionary:
 requests.append({"path": path, "payload": payload.duplicate(true), "headers": headers.duplicate(true)})
 if responder.is_valid(): return responder.call(path, payload, headers)
 return {"code": -1, "message": "no responder"}
func request_count(path: String = "") -> int:
 if path.is_empty(): return requests.size()
 var n := 0
 for r in requests:
  if r.path == path: n += 1
 return n
