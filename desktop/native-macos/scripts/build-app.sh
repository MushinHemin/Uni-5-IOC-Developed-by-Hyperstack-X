#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
destination="${1:-$project/dist}"
mkdir -p "$destination"
destination="$(cd "$destination" && pwd)"
app="$destination/Uni Native.app"
if [[ -e "$app" || -L "$app" ]]; then
  echo "输出位置已有 Uni Native.app，请指定新目录。" >&2
  exit 1
fi

cd "$project"
"$project/scripts/prepare-webrtc.sh"
export UNI_USE_LOCAL_WEBRTC=1
configuration="${UNI_BUILD_CONFIGURATION:-release}"
build_options=(--configuration "$configuration")
if [[ "${UNI_BUILD_BENCHMARK:-0}" == 1 ]]; then
  build_options+=(--scratch-path "$project/.build/aurora-benchmark" -Xswiftc -DUNI_AURORA_BENCH)
fi
if [[ "${UNI_BUILD_CONVERGENCE_STUDIO:-0}" == 1 ]]; then
  build_options+=(--scratch-path "$project/.build/convergence-studio" -Xswiftc -DUNI_CONVERGENCE_STUDIO)
fi
swift build --arch arm64 "${build_options[@]}" --product UniNative >&2
bin="$(swift build --arch arm64 "${build_options[@]}" --show-bin-path)/UniNative"
staging="$(mktemp -d "$destination/.uni-native.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
bundle="$staging/Uni Native.app"

resources="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$resources"
cp "$project"/Assets/*.png "$project"/Assets/UniGlass.metal "$resources/"
install -m 644 "$project/../../public/assets/backgrounds/sonoma.jpg" "$resources/sonoma.jpg"
iconset="$staging/Uni.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$resources/brand.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$resources/brand.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$resources/Uni.icns"
install -m 755 "$bin" "$bundle/Contents/MacOS/UniNative"
framework_name=LiveKitWebRTC.framework
web_rtc="$project/.build/resonance-vendor/LiveKitWebRTC.xcframework"
mkdir -p "$bundle/Contents/Frameworks"
framework="$bundle/Contents/Frameworks/$framework_name"
/usr/bin/ditto "$web_rtc/macos-arm64_x86_64/$framework_name" "$framework"
rtc_binary="$framework/Versions/A/LiveKitWebRTC"
if [[ "$(lipo -archs "$rtc_binary")" != arm64 ]]; then
  lipo "$rtc_binary" -thin arm64 -output "$staging/rtc-arm64"
  install -m 755 "$staging/rtc-arm64" "$rtc_binary"
fi
install -m 644 "$web_rtc/LICENSE" "$resources/LiveKitWebRTC-LICENSE.txt"
identity="${UNI_CODESIGN_IDENTITY:--}"
signing_options=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then signing_options+=(--options runtime); fi
# The ad-hoc build is for local validation. Hardened library validation needs
# matched Team IDs for a non-system framework. The shipping identity signs both.
codesign "${signing_options[@]}" "$framework" >&2
install_name_tool -change '@rpath/LiveKitWebRTC.framework/LiveKitWebRTC' \
  '@loader_path/../Frameworks/LiveKitWebRTC.framework/LiveKitWebRTC' "$bundle/Contents/MacOS/UniNative"
install -m 644 "$project/Info.plist" "$bundle/Contents/Info.plist"
if [[ "${UNI_BUILD_CONVERGENCE_STUDIO:-0}" == 1 ]]; then
  plutil -replace CFBundleIdentifier -string com.hyperstackx.uni.native.convergence.studio "$bundle/Contents/Info.plist"
fi
plutil -lint "$bundle/Contents/Info.plist" >&2
[[ "$(lipo -archs "$bundle/Contents/MacOS/UniNative")" == arm64 ]]
codesign "${signing_options[@]}" --entitlements "$project/UniNative.entitlements" "$bundle" >&2
codesign --verify --deep --strict --verbose=2 "$bundle" >&2
mv -n "$bundle" "$app"
[[ ! -e "$bundle" ]]
printf '%s\n' "$app"
