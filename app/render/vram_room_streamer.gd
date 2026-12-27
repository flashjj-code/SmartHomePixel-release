extends RefCounted
class_name VramRoomStreamer
const RESIDENT_ROOM_LIMIT:=6
var resident:Array[String]=[]
func update_visible(visible_room_id:String, adjacency:Dictionary)->Dictionary:
 var keep:Array[String]=[visible_room_id]
 for id in adjacency.get(visible_room_id,[]):
  if keep.size()<RESIDENT_ROOM_LIMIT: keep.append(str(id))
 resident=keep
 var unloaded:Array=[]
 for id in adjacency.keys():
  if str(id) not in resident: unloaded.append(str(id))
 return {"resident":resident,"unloaded":unloaded,"resident_limit":RESIDENT_ROOM_LIMIT}
