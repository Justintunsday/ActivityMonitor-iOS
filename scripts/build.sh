#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-device}"
case "$mode" in
  device) sdk=iphoneos; target=arm64-apple-ios16.0; flags=() ;;
  simulator) sdk=iphonesimulator; target="$(uname -m)-apple-ios16.0-simulator"; flags=(-DAM_UI_TEST=1) ;;
  *) echo 'usage: bash scripts/build.sh [device|simulator]' >&2; exit 2 ;;
esac
if ! command -v xcrun >/dev/null; then echo '需要 macOS 和完整 Xcode / macOS with Xcode required' >&2; exit 1; fi
sdkroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
out="build/$mode"
mkdir -p "$out"
work="$(mktemp -d "$out/stage.XXXXXX")"
app="$work/Payload/ActivityMonitor.app"
mkdir -p "$app"
cp Info.plist PrivacyInfo.xcprivacy "$app/"
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
xcrun --sdk macosx clang -fobjc-arc -O2 scripts/icon.m -framework Foundation -framework CoreGraphics -framework ImageIO -o "$work/icon"
"$work/icon" "$app"
xcrun --sdk "$sdk" clang -target "$target" -isysroot "$sdkroot" -Os -fmodules -Wall -Wextra \
    -Wno-unused-parameter -Werror=implicit-function-declaration -fobjc-arc -x objective-c \
    ${flags[@]+"${flags[@]}"} Sources/*.c Sources/*.m -framework Foundation -framework UIKit \
    -framework QuartzCore -framework CoreGraphics -framework UniformTypeIdentifiers -o "$app/ActivityMonitor"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
xcrun vtool -show-build "$app/ActivityMonitor"
xcrun lipo -archs "$app/ActivityMonitor"
printf '%s\n' "$app" > "$out/bundle.txt"
if [[ "$mode" == device ]]; then
  name='ActivityMonitor-0.1.0-b3-iOS16-arm64.ipa'
  (cd "$work" && COPYFILE_DISABLE=1 /usr/bin/zip -q -r -X "$name" Payload)
  mkdir -p dist
  mv "$work/$name" "dist/$name"
  rootless="$work/ActivityMonitorRootless.app"
  ditto "$app" "$rootless"
  plutil -replace CFBundleIdentifier -string io.github.justintunsday.ActivityMonitor.rootless "$rootless/Info.plist"
  plutil -replace CFBundleDisplayName -string '活动监视器 JB' "$rootless/Info.plist"
  plutil -replace CFBundleName -string ActivityMonitorRootless "$rootless/Info.plist"
  codesign --force --sign - --timestamp=none "$rootless"
  codesign --verify --strict "$rootless"
  deb='ActivityMonitor-0.1.0-b3-iOS16-arm64-rootless.deb'
  python3 scripts/rootless.py "$rootless" "dist/$deb"
  python3 Tests/rootless.py "dist/$deb"
  bash scripts/export-device.sh "dist/$name" "dist/$deb"
fi
