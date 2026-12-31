extends RefCounted

var pid = -1
var path = ""

func can_splat(mb,integrated):
	return mb>=4096 and not integrated

func start(folder,mb,integrated):
	if running(): return
	path = folder.get_base_dir().path_join("preview-%d.png"%Time.get_ticks_usec())
	pid = OS.create_process("python",[ProjectSettings.globalize_path("res://tools/pc_preview.py"),
		ProjectSettings.globalize_path(folder),ProjectSettings.globalize_path(path),
		"splat" if can_splat(mb,integrated) else "frame"])

func running():
	return pid>0 and OS.is_process_running(pid)

func result():
	if running() or not FileAccess.file_exists(path): return null
	var img = Image.load_from_file(path)
	DirAccess.remove_absolute(path)
	return img
