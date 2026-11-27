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
configuration="${UNI_BUILD_CONFIGURATION:-release}"
build_options=(--configuration "$configuration")
if [[ "${UNI_BUILD_BENCHMARK:-0}" == 1 ]]; then
  build_options+=(--scratch-path "$project/.build/aurora-benchmark" -Xswiftc -DUNI_AURORA_BENCH)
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
install -m 644 "$project/Info.plist" "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist" >&2
[[ "$(lipo -archs "$bundle/Contents/MacOS/UniNative")" == arm64 ]]
codesign --force --sign - --options runtime --entitlements "$project/UniNative.entitlements" "$bundle" >&2
codesign --verify --strict --verbose=2 "$bundle" >&2
mv -n "$bundle" "$app"
[[ ! -e "$bundle" ]]
printf '%s\n' "$app"
