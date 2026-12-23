"""推送公开快照前扫描内网 / Tailscale 地址：python tools/scan_public_snapshot.py <目录>"""
import pathlib
import re
import sys

PATTERN = re.compile(
    r"(?<![\d.])(?:10(?:\.\d{1,3}){3}|192\.168(?:\.\d{1,3}){2}|172\.(?:1[6-9]|2\d|3[01])(?:\.\d{1,3}){2}"
    r"|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])(?:\.\d{1,3}){2})(?![\d.])"
    r"|[\w-]+\.tail[0-9a-f]+\.ts\.net"
)
# 测试里虚构的不可达地址
ALLOWED = {"192.168.250.250"}

hits = 0
root = pathlib.Path(sys.argv[1])
for path in root.rglob("*"):
    if ".git" in path.parts or not path.is_file():
        continue
    data = path.read_bytes()
    if b"\0" in data[:4096]:
        continue
    for number, line in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
        for match in PATTERN.findall(line):
            if match not in ALLOWED:
                hits += 1
                print(f"{path.relative_to(root)}:{number}: {match}")
print(f"scan_hits={hits}")
sys.exit(1 if hits else 0)
