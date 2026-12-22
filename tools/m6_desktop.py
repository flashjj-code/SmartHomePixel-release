"""Run Godot and GUT children on a separate, never activated Windows desktop."""
import os
import site
import subprocess
import sys
site.addsitedir(os.path.abspath(".tools"))
import win32service
import win32process
import win32event

name = "GodotM6"+str(os.getpid())
desktop = win32service.CreateDesktop(name, 0, 0xF01FF, None)
startup = win32process.STARTUPINFO()
startup.lpDesktop = name
command = subprocess.list2cmdline([sys.executable,"tools/m6_run.py"]+sys.argv[1:])
process, thread, _, _ = win32process.CreateProcess(
    None, command, None, None, False, subprocess.CREATE_NO_WINDOW, None, None, startup)
win32event.WaitForSingleObject(process, win32event.INFINITE)
sys.exit(win32process.GetExitCodeProcess(process))
