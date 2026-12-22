extends SceneTree

func _initialize() -> void:
	print(JSON.stringify(_round(OS.get_cmdline_user_args()[0])))
	quit()
func _round(id: String) -> Dictionary:
	var thread := Thread.new()
	var result := _exchange(id, thread)
	if thread.is_started(): thread.wait_to_finish()
	return result

func _serve(raw: StreamPeerTCP, options: TLSOptions) -> void:
	var server := StreamPeerTLS.new()
	if server.accept_stream(raw, options) != OK: return
	while server.get_status() == StreamPeerTLS.STATUS_HANDSHAKING:
		server.poll()
		OS.delay_msec(1)
	if server.get_status() == StreamPeerTLS.STATUS_CONNECTED:
		server.put_data("HELLO".to_utf8_buffer())
		OS.delay_msec(100)

func _exchange(id: String, thread: Thread) -> Dictionary:
	var dir := "res://tests/fixtures/m25/"
	var cert := X509Certificate.new()
	var key := CryptoKey.new()
	var trust := X509Certificate.new()
	assert_eq(cert.load(dir + "server_" + id + "_chain.crt"), OK)
	assert_eq(key.load(dir + "leaf_" + id + ".key.pem"), OK)
	assert_eq(trust.load(dir + "ca_a.crt"), OK)
	var listener := TCPServer.new()
	assert_eq(listener.listen(0, "127.0.0.1"), OK)
	var raw := StreamPeerTCP.new()
	assert_eq(raw.connect_to_host("127.0.0.1", listener.get_local_port()), OK)
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		raw.poll()
		if listener.is_connection_available() and raw.get_status() == StreamPeerTCP.STATUS_CONNECTED: break
		OS.delay_msec(1)
	if not listener.is_connection_available(): return {}
	var client := StreamPeerTLS.new()
	assert_eq(thread.start(_serve.bind(listener.take_connection(), TLSOptions.server(key,cert))), OK)
	assert_eq(client.connect_to_stream(raw,"localhost",TLSOptions.client(trust)), OK)
	while Time.get_ticks_msec() < deadline:
		client.poll()
		var status := client.get_status()
		if status == StreamPeerTLS.STATUS_CONNECTED:
			if client.get_available_bytes() >= 5:
				return {"status":status,"hello":client.get_data(5)[1] == "HELLO".to_utf8_buffer()}
		elif status != StreamPeerTLS.STATUS_HANDSHAKING:
			return {"status":status,"hello":false}
		OS.delay_msec(1)
	return {"timeout":true}

func assert_eq(actual: int, expected: int) -> void:
	if actual != expected: push_error("TLS setup failed: %d" % actual)
