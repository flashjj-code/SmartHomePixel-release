extends SceneTree

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var single_path := _arg_value(args, "--single", "")
	var single_method := _arg_value(args, "--method", "")
	if not single_path.is_empty():
		await process_frame
		var single_result := await _run_single(single_path, single_method)
		quit(1 if not single_result.ok else 0)
		return
	var test_dir := _arg_value(args, "-gdir", "res://tests/unit")
	var files := _find_tests(test_dir)
	var failures := 0
	var errors := 0
	var test_count := 0
	var junit_path := _arg_value(args, "-gjunit_xml_file", "")
	var junit_cases: Array[String] = []
	for path in files:
		var script = load(path)
		if script == null or not script.can_instantiate():
			errors += 1
			continue
		var probe = script.new()
		for method in probe.get_method_list():
			var method_name := String(method.name)
			if not method_name.begins_with("test_"):
				continue
			test_count += 1
			var isolated := _run_isolated(path, method_name)
			if not isolated.ok:
				printerr("GUT_CASE_ERROR %s %s exit=%s output=%s" % [path, method_name, isolated.get("exit_code", -1), isolated.get("output", "")])
				if isolated.runtime_error:
					errors += 1
				else:
					failures += 1
				junit_cases.append("<testcase classname=\"%s\" name=\"%s\"><failure/></testcase>" % [path, method_name])
			else:
				junit_cases.append("<testcase classname=\"%s\" name=\"%s\"/>" % [path, method_name])
	_write_junit(junit_path, test_count, failures, errors, junit_cases)
	print("M1 GUT: %d test files, %d tests, %d failures, %d errors" % [files.size(), test_count, failures, errors])
	quit(1 if failures > 0 or errors > 0 else 0)

func _run_isolated(path: String, method_name: String) -> Dictionary:
	var output: Array[String] = []
	var project_path := ProjectSettings.globalize_path("res://")
	var arguments := PackedStringArray(["--headless", "--path", project_path, "-s", "res://addons/gut/gut_cmdln.gd", "--", "--single", path, "--method", method_name])
	if DisplayServer.get_name() != "headless":
		arguments.remove_at(0)
		arguments.insert(0,"opengl3")
		arguments.insert(0,"--rendering-driver")
	var exit_code := OS.execute(OS.get_executable_path(), arguments, output, true)
	var text := "\n".join(output)
	var runtime_error := text.contains("SCRIPT ERROR") or text.contains("ERROR:") or text.contains("Parse Error")
	return {"ok": exit_code == 0 and not runtime_error, "runtime_error": runtime_error, "exit_code": exit_code, "output": text}

func _run_single(path: String, method_name: String) -> Dictionary:
	var script = load(path)
	if script == null or not script.can_instantiate():
		push_error("cannot load test script " + path)
		return {"ok": false}
	var test = script.new()
	if not test.has_method(method_name):
		push_error("missing test method " + method_name)
		return {"ok": false}
	await test.call(method_name)
	if test.has_method("failures") and not test.failures().is_empty():
		push_error("%s/%s: %s" % [path, method_name, test.failure_messages()])
		return {"ok": false}
	return {"ok": true}

func _arg_value(args: PackedStringArray, name: String, fallback: String) -> String:
	for index in args.size():
		if args[index].begins_with(name + "="):
			return args[index].substr(name.length() + 1)
		if args[index] == name and index + 1 < args.size():
			return args[index + 1]
	return fallback

func _write_junit(path: String, test_count: int, failures: int, errors: int, cases: Array[String]) -> void:
	if path.is_empty():
		return
	if not path.begins_with("res://") and not path.begins_with("user://"):
		path = "res://" + path
	var parent := path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(parent) if parent.begins_with("res://") else parent)
	var junit := FileAccess.open(path, FileAccess.WRITE)
	if junit == null:
		return
	junit.store_string("<?xml version=\"1.0\" encoding=\"UTF-8\"?><testsuite name=\"m1\" tests=\"%d\" failures=\"%d\" errors=\"%d\">" % [test_count, failures, errors])
	for testcase in cases:
		junit.store_string(testcase)
	junit.store_string("</testsuite>")
	junit.flush()

func _find_tests(path: String) -> Array[String]:
	var result: Array[String] = []
	var directory := DirAccess.open(path)
	if directory == null:
		return result
	for filename in directory.get_files():
		if filename.begins_with("test_") and filename.ends_with(".gd"):
			result.append(path.path_join(filename))
	for subdir in directory.get_directories():
		result.append_array(_find_tests(path.path_join(subdir)))
	return result
