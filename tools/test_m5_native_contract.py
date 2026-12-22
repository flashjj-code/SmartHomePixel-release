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
                       "finish_room_scan", "build_merged_structure"),
    "KeychainBridge": ("set_secret", "get_secret", "delete_secret"),
    "BonjourBridge": ("start_browse", "stop_browse", "resolve_peer"),
}


def verify():
    assert EXPORT.is_file(), "the plugin config must be inside the Godot project"
    config = configparser.ConfigParser()
    config.read(EXPORT, encoding="utf-8")
    bridge = (PLUGIN / "SmartHomeNative.mm").read_text(encoding="utf-8")
    for operation in ("initialization", "deinitialization"):
        symbol = config["config"][operation].strip('"')
        assert re.search(r'extern "C" void ' + symbol + r'\(', bridge), symbol
    for singleton, methods in METHODS.items():
        assert f'Engine::Singleton("{singleton}"' in bridge, singleton
        for method in methods:
            assert f'D_METHOD("{method}"' in bridge, method
    with (PLUGIN / "Info.plist").open("rb") as source:
        info = plistlib.load(source)
    for permission in ("NSCameraUsageDescription", "NSLocalNetworkUsageDescription",
                       "NSBonjourServices"):
        assert permission.lower() in str(list(config["plist"])).lower(), permission
        assert info[permission], permission
    keychain = (PLUGIN / "KeychainBridge.swift").read_text(encoding="utf-8")
    assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in keychain, "Keychain uses the specified accessibility class"
    assert "kSecAttrSynchronizable as String: false" in keychain
    assert '"ok"' in keychain and '"err_code"' in keychain, "Keychain read uses the frozen response shape"
    room = (PLUGIN / "RoomPlanBridge.swift").read_text(encoding="utf-8")
    writer = (PLUGIN / "FrameRecorder.swift").read_text(encoding="utf-8")
    assert "frame.capturedImage" in room and "StructureBuilder" in room
    assert "AVAssetWriterInputPixelBufferAdaptor" in writer and "AVCaptureSession" not in room + writer
    print("PASS: .gdip placement, iOS permissions, linkage symbols and three Swift bridge source contracts")


try:
    verify()
except (AssertionError, KeyError, OSError) as error:
    print(f"FAIL: {error}")
    sys.exit(1)
