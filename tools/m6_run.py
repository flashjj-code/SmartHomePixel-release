"""Capture raw Godot logs and exact arguments under the isolated worktree."""
import json
from pathlib import Path
import subprocess
import sys

out = Path("app/artifacts/verify/m6")
out.mkdir(parents=True, exist_ok=True)
binary = Path("../godot4-living-room-slice/.tools/godot/Godot_v4.8-stable_win64_console.exe")
name, mode, *args = sys.argv[1:]
cmd = [str(binary.resolve()), "--path", "app"]
if mode == "gpu":
    cmd += ["--rendering-driver", "opengl3", "--position", "-32000,-32000"]
else:
    cmd += ["--headless"]
if mode == "import":
    cmd += ["--import"]
else:
    cmd += ["-s", "addons/gut/gut_cmdln.gd", "--"]
    if args[0].startswith("test_"):
        cmd += ["--single", "res://tests/ui/pc/test_pc.gd", "--method", args[0]]
    else:
        cmd += ["-gdir=res://tests/"+args[0], "-gexit",
                "-gjunit_xml_file=res://artifacts/verify/m6/"+name+".xml"]
stdout = out/(name+".stdout")
stderr = out/(name+".stderr")
with stdout.open("wb") as o, stderr.open("wb") as e:
    result = subprocess.run(cmd, stdout=o, stderr=e, creationflags=subprocess.CREATE_NO_WINDOW)
summary = dict(command=cmd, exit=result.returncode, stderr=stderr.stat().st_size)
(out/(name+".json")).write_text(json.dumps(summary), encoding="utf8")
if result.returncode or summary["stderr"]:
    sys.exit(1)
if mode != "import" and not args[0].startswith("test_"):
    import xml.etree.ElementTree as ET
    cases = ET.parse(out/(name+".xml")).findall("testcase")
    if not cases or any(case.find("failure") is not None for case in cases):
        sys.exit(1)
