extends SceneTree
func _initialize() -> void:
	var a := OS.get_cmdline_user_args(); var port := int(_arg(a,"--port","49173")); var ready := _arg(a,"--ready",""); var result := _arg(a,"--result",""); var diag := _arg(a,"--diag","")
	if not diag.is_empty(): FileAccess.open(diag,FileAccess.WRITE).store_string(JSON.stringify({"args":a,"port":port}))
	var cert := X509Certificate.new(); var key := CryptoKey.new(); cert.load(_arg(a,"--cert","")); key.load(_arg(a,"--key",""))
	var server := TCPServer.new(); var err := server.listen(port,"127.0.0.1"); FileAccess.open(ready,FileAccess.WRITE).store_string(str(err))
	if err != OK: quit(1); return
	var opt := TLSOptions.server(key,cert); var deadline := Time.get_ticks_msec()+8000
	while Time.get_ticks_msec()<deadline and not server.is_connection_available(): OS.delay_msec(10)
	if not server.is_connection_available(): quit(2); return
	var tls := StreamPeerTLS.new(); var accepted := true; var accept_err := tls.accept_stream(server.take_connection(),opt); var ok := false
	if accept_err != OK: quit(3); return
	for i in 300:
		tls.poll(); if tls.get_status()==StreamPeerTLS.STATUS_CONNECTED: ok=true; break
		OS.delay_msec(10)
	var hello_err := -1
	if ok:
		hello_err = tls.put_data(PackedByteArray([72,69,76,76,79]))
		for keep in 100:
			if tls.get_status() != StreamPeerTLS.STATUS_CONNECTED: break
			tls.poll(); OS.delay_msec(10)
	if not diag.is_empty():
		var df:=FileAccess.open(diag,FileAccess.WRITE); df.store_string(JSON.stringify({"args":a,"cert_load":cert,"key_load":key,"listen":err,"accepted":accepted,"tls_status":2 if ok else tls.get_status(),"ok":ok,"put_data":hello_err if ok else -1,"hello_sent":ok})); df.flush(); df.close()
	var tmp:=result+".tmp"; var f:=FileAccess.open(tmp,FileAccess.WRITE); f.store_string(JSON.stringify({"result":"success" if ok else "rejected"})); f.flush(); f.close(); DirAccess.rename_absolute(tmp,result); server.stop(); quit(0)
func _arg(a: PackedStringArray,n:String,d:String)->String:
	for i in a.size():
		if a[i]==n and i+1<a.size(): return a[i+1]
	return d
