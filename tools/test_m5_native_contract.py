"""Check the source-only iOS plugin contract on hosts without the Apple SDK."""
import configparser
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "ios/plugins/SmartHomeNative"
EXPORT = ROOT / "app/ios/plugins/SmartHomeNative/SmartHomeNative.gdip"
METHODS = {
    "RoomPlanBridge": ("check_capability", "start_room_scan", "pause_and_abort_room",
                       "finish_room_scan", "build_merged_structure", "set_scan_overlay", "get_diagnostics"),
    "KeychainBridge": ("set_secret", "get_secret", "delete_secret"),
    "BonjourBridge": ("start_browse", "stop_browse", "resolve_peer"),
    "QRScannerBridge": ("start_scan", "stop_scan", "scan_image"),
    "MijiaControlBridge": ("show_control", "hide_control", "take_capture_request", "take_diagnostics_request"),
}


def verify():
    assert EXPORT.is_file(), "the plugin config must be inside the Godot project"
    config = configparser.ConfigParser()
    config.read(EXPORT, encoding="utf-8")
    bridge = (PLUGIN / "SmartHomeNative.mm").read_text(encoding="utf-8")
    for operation in ("initialization", "deinitialization"):
        symbol = config["config"][operation].strip('"')
        # Godot 4.8's generated iOS dummy.cpp calls the plugin entrypoints with
        # C++ linkage; the plugin intentionally defines them without extern "C".
        assert re.search(r'(?<!extern "C" )(?<!extern "C"\n)\bvoid ' + symbol + r'\(', bridge), symbol
        assert not re.search(r'extern "C" void ' + symbol + r'\(', bridge), symbol + " must use C++ linkage"
    for singleton, methods in METHODS.items():
        assert f'Engine::Singleton("{singleton}"' in bridge, singleton
        for method in methods:
            assert f'D_METHOD("{method}"' in bridge, method
    with (PLUGIN / "Info.plist").open("rb") as source:
        info = plistlib.load(source)
    for permission in ("NSCameraUsageDescription", "NSLocalNetworkUsageDescription",
                       "NSBonjourServices"):
        assert info[permission], permission
    plist_keys = str(list(config["plist"])).lower()
    preset = ROOT / "app/export_presets.cfg"
    preset_text = preset.read_text(encoding="utf-8") if preset.is_file() else ""
    camera_in_preset = re.search(r'privacy/camera_usage_description\s*=\s*"[^"]+"', preset_text) is not None
    assert "nscamerausagedescription" in plist_keys or camera_in_preset, "NSCameraUsageDescription"
    for permission in ("NSLocalNetworkUsageDescription", "NSBonjourServices"):
        assert permission.lower() in plist_keys, permission
    assert "nsphotolibraryaddusagedescription" in plist_keys
    build = (PLUGIN / "build_xcframework.sh").read_text(encoding="utf-8")
    for swift_source in PLUGIN.glob("Mijia*.swift"):
        assert swift_source.name in build, swift_source.name
    mijia_storage = (PLUGIN / "MijiaStorage.swift").read_text(encoding="utf-8")
    assert '"smarthomepixel.mijia"' in mijia_storage
    assert '"smarthomepixel.mijia.logout"' in mijia_storage
    assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in mijia_storage
    assert "kSecAttrAccessibleWhenUnlockedThisDeviceOnly" in mijia_storage
    assert "kSecAttrSynchronizable as String: false" in mijia_storage
    keychain = (PLUGIN / "KeychainBridge.swift").read_text(encoding="utf-8")
    assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in keychain, "Keychain uses the specified accessibility class"
    assert "kSecAttrSynchronizable as String: false" in keychain
    assert '"ok"' in keychain and '"err_code"' in keychain, "Keychain read uses the frozen response shape"
    room = (PLUGIN / "RoomPlanBridge.swift").read_text(encoding="utf-8")
    writer = (PLUGIN / "FrameRecorder.swift").read_text(encoding="utf-8")
    assert "frame.capturedImage" in room
    assert "RoomCaptureView(frame:" in room and "didProvide instruction" in room
    assert "willResignActiveNotification" not in room.split("#if targetEnvironment(simulator)")[0], "focus loss must not abort"
    assert "didEnterBackgroundNotification" in room
    # RoomPlan 靠 ARSession 的 delegate 收数据：原生代码不许读写它。
    for source in sorted(PLUGIN.glob("*.swift")) + sorted(PLUGIN.glob("*.mm")):
        code = "\n".join(line.split("//")[0] for line in source.read_text(encoding="utf-8").splitlines())
        assert not re.search(r"ARSessionDelegate|arSession\s*[?!]?\s*\.\s*delegate|setDelegate", code), source.name + " touches ARSession.delegate"
        # 按接收者白名单拦别名写法（let s = capture.arSession; s.delegate = ...）。
        for receiver in re.findall(r"(\w+)\s*[?!]?\s*\.\s*delegate\s*=(?!=)", code):
            assert receiver in ("captureSession", "view", "capture", "service"), f"{source.name}: {receiver}.delegate assigned"
    assert "merge_completed" not in bridge
    assert "captureView(shouldPresent" in room, "RoomCaptureView must not post-process a second time"
    assert "pauseARSession: false" not in room, "the camera must stop on the room list"
    assert "StructureBuilder" not in room, "rooms from separate sessions share no coordinates"
    assert "AVAssetWriterInputPixelBufferAdaptor" in writer and "AVCaptureSession" not in room + writer
    print("PASS: .gdip placement, iOS permissions, linkage symbols and three Swift bridge source contracts")


try:
    verify()
except (AssertionError, KeyError, OSError) as error:
    print(f"FAIL: {error}")
    sys.exit(1)
