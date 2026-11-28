#!/bin/bash
# Deliberately requires the operator to select a duration and a new output directory.
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "Usage: velocity-stability.sh {30m|2h|8h} BENCH_APP NEW_OUTPUT" >&2
  exit 2
fi
case "$1" in
  30m) duration=1800 ;;
  2h) duration=7200 ;;
  8h) duration=28800 ;;
  *) echo "Choose 30m, 2h or 8h." >&2; exit 2 ;;
esac
[[ -x "$2/Contents/MacOS/UniNative" && ! -e "$3" ]] || exit 2
scripts="$(cd "$(dirname "$0")" && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/uni-velocity-stability.XXXXXX")"
server=""
runner=""
clean() {
  for pid in "$runner" "$server"; do
    if [[ -n "$pid" ]]; then
      kill -TERM "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  rm -rf "$scratch"
}
trap clean EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
node "$scripts/aurora-fixture.cjs" "$scratch/server" "$port" > "$scratch/fixture.log" 2>&1 &
server=$!
for _ in {1..100}; do
  if /usr/bin/grep -q '^READY ' "$scratch/fixture.log"; then break; fi
  if ! kill -0 "$server" 2>/dev/null; then cat "$scratch/fixture.log" >&2; exit 1; fi
  sleep 0.15
done
/usr/bin/grep -q '^READY ' "$scratch/fixture.log"
python3 "$scripts/aurora-native-run.py" "$2" "http://127.0.0.1:$port" "$3" --seconds "$duration" &
runner=$!
wait "$runner"
