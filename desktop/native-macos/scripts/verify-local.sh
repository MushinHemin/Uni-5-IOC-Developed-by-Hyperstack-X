#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
root="$(cd "$project/../.." && pwd)"
dependencies="${UNI_NODE_ROOT:-$root}"
node_binary="${UNI_NODE_BIN:-node}"
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/uni-native-test.XXXXXX")"
fixture_pid=
clean_up() {
  if [[ -n "$fixture_pid" ]]; then
    kill "$fixture_pid" 2>/dev/null || true
    wait "$fixture_pid" 2>/dev/null || true
  fi
  rm -rf -- "$sandbox"
}
trap clean_up EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

"$node_binary" "$project/scripts/local-fixture.cjs" "$root" "$dependencies" "$sandbox" >"$sandbox/start.log" 2>&1 &
fixture_pid=$!
endpoint=
for i in {1..80}; do
  endpoint="$(sed -n 's/^READY //p' "$sandbox/start.log")"
  if [[ -n "$endpoint" ]]; then break; fi
  if ! kill -0 "$fixture_pid" 2>/dev/null; then break; fi
  sleep 0.15
done
if [[ -z "$endpoint" ]]; then
  cat "$sandbox/start.log" >&2
  exit 1
fi

cd "$project"
"$project/scripts/prepare-webrtc.sh"
export UNI_USE_LOCAL_WEBRTC=1
frameworks="$project/.build/resonance-vendor/LiveKitWebRTC.xcframework/macos-arm64_x86_64"
export DYLD_FRAMEWORK_PATH="$frameworks"
proxy="$(sed -n 's/^PROXY //p' "$sandbox/start.log")"
control="$(sed -n 's/^CONTROL //p' "$sandbox/start.log")"
swift_flags=()
testing_plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -d "$testing_plugins" ]]; then
  swift_flags+=(-Xswiftc -plugin-path -Xswiftc "$testing_plugins")
fi
UNI_TEST_BROWSER_SCRIPT="$project/scripts/verify-web-call.cjs" UNI_TEST_BROWSER_SCRATCH="$sandbox" \
UNI_TEST_VOICE="$sandbox/voice.m4a" UNI_TEST_ENDPOINT="$endpoint" UNI_TEST_PROXY="$proxy" UNI_TEST_CONTROL="$control" swift test --disable-xctest --arch arm64 --scratch-path "$sandbox/swift-build" "${swift_flags[@]}"
