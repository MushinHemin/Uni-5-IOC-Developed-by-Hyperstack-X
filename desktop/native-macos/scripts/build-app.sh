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
swift build --arch arm64 --configuration release --product UniNative >&2
bin="$(swift build --arch arm64 --configuration release --show-bin-path)/UniNative"
staging="$(mktemp -d "$destination/.uni-native.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
bundle="$staging/Uni Native.app"

mkdir -p "$bundle/Contents/MacOS"
install -m 755 "$bin" "$bundle/Contents/MacOS/UniNative"
install -m 644 "$project/Info.plist" "$bundle/Contents/Info.plist"
plutil -lint "$bundle/Contents/Info.plist" >&2
[[ "$(lipo -archs "$bundle/Contents/MacOS/UniNative")" == arm64 ]]
codesign --force --sign - --options runtime "$bundle" >&2
codesign --verify --strict --verbose=2 "$bundle" >&2
mv -n "$bundle" "$app"
[[ ! -e "$bundle" ]]
printf '%s\n' "$app"
