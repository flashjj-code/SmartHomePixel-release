#!/usr/bin/env bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
godot_source="${1:?Pass the Godot 4.8 source directory with generated iOS headers}"
godot_source="$(cd "$godot_source" && pwd)"
mode="${2:-release}"
case "$mode" in
    release) flags=(-DNDEBUG) ;;
    debug) flags=(-DDEBUG_ENABLED) ;;
    *) echo 'Use release or debug.' >&2; exit 2 ;;
esac
export_dir="$repo/app/ios/plugins/SmartHomeNative"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
swift_sources=("$here/KeychainBridge.swift" "$here/BonjourBridge.swift" "$here/FrameRecorder.swift" "$here/RoomPlanBridge.swift" "$here/RoomScanOverlay.swift" "$here/QRScannerBridge.swift")
swift_sources+=(
    "$here/MijiaWire.swift" "$here/MijiaCloud.swift" "$here/MijiaInventory.swift"
    "$here/MijiaVault.swift" "$here/MijiaStorage.swift" "$here/MijiaConfirmation.swift" "$here/MijiaProperty.swift" "$here/MijiaCatalogData.swift" "$here/MijiaOperation.swift" "$here/MijiaOperationData.swift" "$here/MijiaCommands.swift" "$here/MijiaControl.swift"
    "$here/MijiaSimulator.swift" "$here/MijiaCopy.swift" "$here/MijiaView.swift" "$here/MijiaControlBridge.swift"
)

build_slice() {
    local sdk="$1" target="$2"
    local sdk_path
    sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
    mkdir -p "$build/$sdk"
    xcrun --sdk "$sdk" swiftc -sdk "$sdk_path" -target "$target" -swift-version 5 -O \
        -module-name SmartHomeNative -emit-library -static -emit-objc-header -import-objc-header "$here/MijiaInflate.h" \
        -emit-objc-header-path "$build/$sdk/SmartHomeNative-Swift.h" \
        -o "$build/$sdk/libSmartHomeSwift.a" "${swift_sources[@]}"
    xcrun --sdk "$sdk" clang++ -target "$target" -isysroot "$sdk_path" -std=gnu++17 \
        -fmodules -fobjc-arc -DIOS_ENABLED -DAPPLE_EMBEDDED_ENABLED -DUNIX_ENABLED -DTYPED_METHOD_BIND "${flags[@]}" \
        -I "$godot_source" -I "$godot_source/platform/ios" -I "$build/$sdk" \
        -c "$here/SmartHomeNative.mm" -o "$build/$sdk/SmartHomeNative.o"
    xcrun libtool -static "$build/$sdk/SmartHomeNative.o" "$build/$sdk/libSmartHomeSwift.a" \
        -o "$build/$sdk/libSmartHomeNative.a"
}

build_slice iphoneos arm64-apple-ios16.0
build_slice iphonesimulator arm64-apple-ios16.0-simulator
output="$export_dir/SmartHomeNative.$mode.xcframework"
if [[ -e "$output" ]]; then
    echo "Move the previous output before rebuilding: $output" >&2
    exit 2
fi
xcodebuild -create-xcframework \
    -library "$build/iphoneos/libSmartHomeNative.a" \
    -library "$build/iphonesimulator/libSmartHomeNative.a" \
    -output "$output"
