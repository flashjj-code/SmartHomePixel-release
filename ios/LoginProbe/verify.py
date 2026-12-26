"""Run without arguments for source checks, or pass a downloaded unsigned IPA."""
import hashlib
import plistlib
import re
import struct
import sys
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parent
plist = plistlib.loads((root / "Info.plist").read_bytes())
bundle = "com.smarthomepixel.loginprobe"
assert plist["CFBundleIdentifier"] == bundle
assert plist["CFBundleVersion"] == "3"
assert plist["CFBundleDisplayName"] == "米家登录验证"
assert "NSAppTransportSecurity" not in plist
assert "NSPhotoLibraryUsageDescription" not in plist
assert plist["NSPhotoLibraryAddUsageDescription"]
capture = root.parents[1] / "app/export_presets.cfg"
if capture.exists():
    assert bundle not in capture.read_text(encoding="utf-8")
assert bundle != "com.example.smarthomepixel"
for source in root.rglob("*.swift"):
    content = source.read_text(encoding="utf-8")
    assert not re.search(r"\b(print|debugPrint|NSLog|dump|os_log)\s*\(", content) or source.name == "Checks.swift"
    if source == root / "tests/ReaderProbe.swift":
        assert "targetEnvironment(simulator)" in content and "xiaomi.com" not in content
        assert content.count("http://localhost:") == 1
        content = content.replace("http://localhost:", "")
    assert not re.search(r"/prop/set|/miotspec/action|UIPasteboard|WKWebView|http://", content) or source.name == "Checks.swift"
    assert not re.search(r"\b(?:\d{1,3}\.){3}\d{1,3}\b|[0-9a-fA-F]{24,}", content)
print("Source checks passed")
if len(sys.argv) > 1:
    path = Path(sys.argv[1])
    prefix = "Payload/LoginProbe.app/"
    with zipfile.ZipFile(path) as archive:
        assert sorted(archive.namelist()) == [prefix + "Info.plist", prefix + "LoginProbe"]
        info = plistlib.loads(archive.read(prefix + "Info.plist"))
        assert info == dict(plist, CFBundleSupportedPlatforms=["iPhoneOS"])
        assert archive.getinfo(prefix + "LoginProbe").external_attr >> 16 & 0o111
        app = archive.read(prefix + "LoginProbe")
        magic, cpu, _, kind, count, size = struct.unpack_from("<6I", app)
        assert (magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2)
        offset = 32
        platform = None
        for _ in range(count):
            cmd, length = struct.unpack_from("<II", app, offset)
            assert length >= 8 and cmd != 0x1D, "unexpected signature or malformed binary"
            if cmd == 0x32:
                platform = struct.unpack_from("<I", app, offset + 8)[0]
            offset += length
        assert offset == 32 + size and offset <= len(app) and platform == 2
        for marker in [b"/prop/set", b"/miotspec/action", b"FakeCloud", b"example.invalid", b"SmartHomeNative"]:
            assert marker not in app
        for endpoint in [b"/miotspec/prop/get", b"/home/home_device_list", b"/v2/homeroom/gethome_merged"]:
            assert endpoint in app
    print(bundle, "arm64 unsigned", hashlib.sha256(path.read_bytes()).hexdigest())
