"""Fallback for source checkouts without the WinPlatform extension."""
import ctypes
import os
import sys
import time

target, stage = sys.argv[1:]
with open(stage, "rb+") as file:
    os.fsync(file.fileno())
kernel = ctypes.windll.kernel32
for delay in (0, .02, .05, .1):
    time.sleep(delay)
    if os.path.exists(target):
        ok = kernel.ReplaceFileW(target, stage, None, 0, None, None)
    else:
        ok = kernel.MoveFileExW(stage, target, 9)
    if ok:
        sys.exit(0)
sys.exit(1)
