#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$RUNNER_TEMP/login-probe"
mkdir -p "$out/screens" "$out/Payload/LoginProbe.app" "$out/LoginProbe.app"
core=(BrowserEntry.swift Core.swift Flow.swift Vault.swift Cloud.swift)
python3 verify.py
python3 -B tests/test_browser_audit.py
if [[ "${ANONYMOUS_CHECK:-false}" == true || "${READER_ONLY:-false}" == true ]]; then
  swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 tests/SafeCrop.swift -o "$out/crop"
  mkdir -p "$out/reader"
  curl --retry 2 --max-time 120 -fsSL https://github.com/cameroncooke/AXe/releases/download/v2.3.0/AXe-macOS-homebrew-v2.3.0.tar.gz -o "$out/reader.tgz"
  echo "557bdd7b2b97e1f84ec316e45ab5614f00f37b43f20283a23a50173d039d6c8e  $out/reader.tgz" | shasum -a 256 -c - >/dev/null
  tar -xzf "$out/reader.tgz" -C "$out/reader"
  test -x "$out/reader/axe"
  # Reproduce the publisher's Homebrew post-install step on the verified archive.
  for component in Frameworks/FBControlCore.framework Frameworks/FBSimulatorControl.framework axe; do
    codesign --force --sign - --timestamp=none "$out/reader/$component"
    codesign --verify --strict "$out/reader/$component"
  done
  # Keep the accessibility helper and simctl on the same installed Xcode.
  sudo xcode-select -s "$DEVELOPER_DIR"
  "$out/reader/axe" --version | grep -q '2.3.0'
  echo "Reader signatures and startup verified"
fi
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
runtime="$(xcrun simctl list runtimes -j | python3 -c 'import json,sys
print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]][-1])')"
device="$(xcrun simctl create Probe com.apple.CoreSimulator.SimDeviceType.iPhone-13-Pro "$runtime")"
trap 'xcrun simctl delete "$device" >/dev/null' EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b >/dev/null
if [[ "${ANONYMOUS_CHECK:-false}" == true || "${READER_ONLY:-false}" == true ]]; then
  # Compile a separate loopback-only executable. No login code is linked.
  fixture="$out/ReaderProbe.app"
  mkdir "$fixture"
  cp Info.plist "$fixture/"
  plutil -replace CFBundleIdentifier -string com.smarthomepixel.readerfixture "$fixture/Info.plist"
  plutil -replace CFBundleExecutable -string ReaderProbe "$fixture/Info.plist"
  plutil -insert CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' "$fixture/Info.plist"
  plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$fixture/Info.plist"
  xcrun --sdk iphonesimulator swiftc -parse-as-library -swift-version 5 \
    -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target arm64-apple-ios16.0-simulator \
    tests/ReaderProbe.swift -o "$fixture/ReaderProbe"
  codesign -s - --force "$fixture"
  xcrun simctl install "$device" "$fixture"
  open -g "$DEVELOPER_DIR/Applications/Simulator.app" --args -CurrentDeviceUDID "$device" >/dev/null 2>&1
  echo "Local-only Safari fixtures. Anonymous request not started."
  python3 -B tests/reader_fixture.py "$out/reader/axe" "$device" "$out/crop"
  xcrun simctl uninstall "$device" com.smarthomepixel.readerfixture
  CAPTURE_PIPE="$(cat "$out/crop.pipe")"
  export CAPTURE_PIPE READER_VERIFIED=true
  if [[ "${READER_ONLY:-false}" == true ]]; then
    echo "Reader-only preflight passed. No anonymous request."
    exit 0
  fi
fi
build_app iphonesimulator arm64-apple-ios16.0-simulator "$sim" iPhoneSimulator tests/Fakes.swift tests/Walk.swift
codesign -s - --force "$sim"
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
  if [[ "$phase" != empty ]]; then xcrun simctl terminate "$device" "$id"; fi
  rm "$folder/done"
  cp "$folder/"*.png "$out/screens/"
done
test "$(find "$out/screens" -name '*.png' | wc -l)" -eq 15
for shot in "$out/screens/"*.png; do sips -g pixelWidth "$shot" | grep -q 'pixelWidth: 1170'; done
if [[ "${ANONYMOUS_CHECK:-false}" == true ]]; then
  python3 -B tests/browser_audit.py "$out/reader/axe" "$device" "$folder" "$out/crop" "$out/screens/12-browser-safe.png" 2>/dev/null
  test -s "$out/screens/12-browser-safe.png"
  exit 0
fi
echo "Anonymous Safari check: not-run (disabled)"
app="$out/Payload/LoginProbe.app"
build_app iphoneos arm64-apple-ios16.0 "$app" iPhoneOS -Xlinker -no_adhoc_codesign
if codesign -d "$app/LoginProbe" 2>/dev/null; then exit 1; fi
ipa="$out/LoginProbe-unsigned.ipa"
(cd "$out" && zip -q "$ipa" Payload/LoginProbe.app/{Info.plist,LoginProbe})
python3 verify.py "$ipa"
