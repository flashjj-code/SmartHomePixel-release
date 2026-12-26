#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$RUNNER_TEMP/login-probe"
mkdir -p "$out/screens" "$out/Payload/LoginProbe.app" "$out/LoginProbe.app"
core=(Core.swift Flow.swift Vault.swift Cloud.swift)
python3 verify.py
swiftc -swift-version 5 -target arm64-apple-macosx14.0 "${core[@]}" tests/Fakes.swift tests/Checks.swift -o "$out/checks"
"$out/checks"

build_app() {
  local sdk="$1" target="$2" dest="$3" platform="$4"
  shift 4
  cp Info.plist "$dest/"
  plutil -insert CFBundleSupportedPlatforms -json "[\"$platform\"]" "$dest/Info.plist"
  xcrun --sdk "$sdk" swiftc -swift-version 5 -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" \
    -target "$target" -import-objc-header Inflate.h -lz -O "${core[@]}" App.swift "$@" -o "$dest/LoginProbe"
}
sim="$out/LoginProbe.app"
build_app iphonesimulator arm64-apple-ios16.0-simulator "$sim" iPhoneSimulator tests/Fakes.swift tests/Walk.swift
codesign -s - --force "$sim"
runtime="$(xcrun simctl list runtimes -j | python3 -c 'import json,sys
print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]][-1])')"
device="$(xcrun simctl create Probe com.apple.CoreSimulator.SimDeviceType.iPhone-13-Pro "$runtime")"
trap 'xcrun simctl delete "$device" >/dev/null' EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl install "$device" "$sim"
id=com.smarthomepixel.loginprobe
for phase in initial backgroundOnly missingTrial login restore empty; do
  xcrun simctl launch "$device" "$id" "$phase" >/dev/null
  folder="$(xcrun simctl get_app_container "$device" "$id" data)/Documents"
  for ((n=0; n<90; n++)); do
    [[ ! -f "$folder/failed" ]] || { echo "$phase failed"; exit 1; }
    if [[ -f "$folder/done" ]]; then break; fi
    sleep 1
  done
  test -f "$folder/done"
  xcrun simctl terminate "$device" "$id"
  rm "$folder/done"
  cp "$folder/"*.png "$out/screens/"
done
test "$(find "$out/screens" -name '*.png' | wc -l)" -eq 15
for shot in "$out/screens/"*.png; do sips -g pixelWidth "$shot" | grep -q 'pixelWidth: 1170'; done
app="$out/Payload/LoginProbe.app"
build_app iphoneos arm64-apple-ios16.0 "$app" iPhoneOS -Xlinker -no_adhoc_codesign
if codesign -d "$app/LoginProbe" 2>/dev/null; then exit 1; fi
ipa="$out/LoginProbe-unsigned.ipa"
(cd "$out" && zip -q "$ipa" Payload/LoginProbe.app/{Info.plist,LoginProbe})
python3 verify.py "$ipa"
