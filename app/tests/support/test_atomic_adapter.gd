extends RefCounted
class_name TestAtomicAdapter

func atomic_replace_file(target_path: String, staging_path: String) -> bool:
	if FileAccess.file_exists(target_path):
		DirAccess.remove_absolute(target_path)
	return DirAccess.rename_absolute(staging_path, target_path) == OK

func flush_file(_path: String) -> bool:
	return true
