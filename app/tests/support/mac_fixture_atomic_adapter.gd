extends RefCounted

const REPLACE_SCRIPT := "res://tests/support/mac_fixture_atomic_replace.py"

func atomic_replace_file(target_path: String, staging_path: String) -> bool:
	if OS.get_name() != "macOS": return false
	var target := ProjectSettings.globalize_path(target_path)
	var staging := ProjectSettings.globalize_path(staging_path)
	if target.get_base_dir() != staging.get_base_dir(): return false
	var helper := ProjectSettings.globalize_path(REPLACE_SCRIPT)
	return OS.execute("python", ["-S", helper, target, staging]) == 0
