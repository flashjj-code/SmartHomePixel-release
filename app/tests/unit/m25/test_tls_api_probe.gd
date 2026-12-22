extends "res://addons/gut/gut_test.gd"
func test_tls_api_symbols() -> void:
	var cert := X509Certificate.new()
	var key := CryptoKey.new()
	assert_eq(cert.load("res://tests/fixtures/m25/ca_a.crt"), OK)
	assert_eq(key.load("res://tests/fixtures/m25/a.key.pem"), OK)
	var server := TLSOptions.server(key, cert)
	assert_true(server != null)
	var client := TLSOptions.client(cert)
	assert_true(client != null)

func test_streampeer_tls_pinned_certificate_handshake() -> void:
	var output := []
	var exit_code := OS.execute("python", [ProjectSettings.globalize_path("res://tools/m25_tls_probe.py"), OS.get_executable_path()], output, true)
	assert_eq(exit_code, 0, str(output))
	if exit_code != 0: return
	var rounds: Dictionary = JSON.parse_string(output[0])
	var good: Dictionary = rounds["A/A"]
	var bad: Dictionary = rounds["B/A"]
	var matched: bool = good.get("hello", false) == true
	var rejected: bool = bad.get("status") == StreamPeerTLS.STATUS_ERROR and not bad.get("hello", false)
	var report := {"protocol":"StreamPeerTLS","trust":"ca_a.crt + localhost","A/A":good,"B/A":bad,
		"matched_handshake":matched,"forged_certificate_rejected":rejected}
	print(JSON.stringify(report))
	var path := ProjectSettings.globalize_path("res://").path_join("../artifacts/verify/m25_day1_tls_verify.json").simplify_path()
	var file := FileAccess.open(path, FileAccess.WRITE)
	assert_true(file != null)
	if file: file.store_string(JSON.stringify(report,"\t") + "\n")
	assert_true(matched)
	assert_true(rejected)
