#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
store="$project/.build/resonance-vendor"
version=144.7559.15
checksum=2edf0cd197590157d5f07c1c619d6eab302711c5e9a6dc0e81b08c7989375821
framework="$store/LiveKitWebRTC.xcframework"
if [[ -f "$framework/Info.plist" && -f "$store/$checksum" ]]; then exit 0; fi

mkdir -p "$store"
temporary="$(mktemp -d "$store/.download.XXXXXX")"
trap 'rm -rf "$temporary"' EXIT
archive="${UNI_WEBRTC_ARCHIVE:-$temporary/webrtc.zip}"
if [[ -z "${UNI_WEBRTC_ARCHIVE:-}" ]]; then
  /usr/bin/curl --fail --show-error --silent --location --connect-timeout 15 --max-time 180 \
    "https://github.com/livekit/webrtc-xcframework/releases/download/$version/LiveKitWebRTC.xcframework.zip" \
    --output "$archive"
fi
printf '%s  %s\n' "$checksum" "$archive" | /usr/bin/shasum -a 256 -c - >&2
/usr/bin/ditto -x -k "$archive" "$temporary"
[[ -f "$temporary/LiveKitWebRTC.xcframework/Info.plist" ]]
if [[ ! -e "$framework" ]]; then
  mv "$temporary/LiveKitWebRTC.xcframework" "$framework"
else
  echo "WebRTC 构建目录已有不同内容，请使用干净的构建目录。" >&2
  exit 1
fi
touch "$store/$checksum"
