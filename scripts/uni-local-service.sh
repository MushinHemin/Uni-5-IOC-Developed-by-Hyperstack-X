#!/bin/bash
set -euo pipefail
umask 077

project="$(cd "$(dirname "$0")/.." && pwd)"
entry="$project/server.js"
runtime="${UNI_LOCAL_RUNTIME:-$(dirname "$project")/uni-local-service/runtime}"
pidfile="$runtime/server.pid"
address=127.0.0.1:3200

owned_pid() {
  local pid running
  [[ -f "$pidfile" ]] && IFS= read -r pid < "$pidfile" && [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  running="$(/bin/ps -ww -p "$pid" -o command= 2>/dev/null)" || return 1
  [[ "$running" == *" $entry" ]] || return 1
  printf '%s\n' "$pid"
}

status() {
  local pid response listeners
  if ! pid="$(owned_pid)"; then
    printf 'Uni 本机服务未启动。\n'
    return 1
  fi
  if ! response="$(/usr/bin/curl --noproxy '*' -fsS --max-time 2 "http://$address/api/local-status" 2>/dev/null)"; then
    printf 'Uni 进程尚未响应。日志：%s\n' "$runtime/server.log" >&2
    return 1
  fi
  if [[ "$(/usr/bin/plutil -extract service raw -o - - <<< "$response")" != uni-express ||
        "$(/usr/bin/plutil -extract pid raw -o - - <<< "$response")" != "$pid" ]]; then
    printf '3200 当前响应来自其他服务。\n' >&2
    return 1
  fi
  listeners="$(/usr/sbin/lsof -nP -a -p "$pid" -iTCP -sTCP:LISTEN -Fn 2>/dev/null | /usr/bin/sed -n 's/^n//p')" || true
  if [[ "$listeners" != "$address" ]]; then
    printf '监听校验失败，预期只有 %s。\n' "$address" >&2
    return 1
  fi
  printf 'Uni Express 运行中 · http://%s · PID %s\n' "$address" "$pid"
}

case "${1:-status}" in
  start|run|stop)
    mkdir -p "$runtime"
    chmod 700 "$runtime"
    lock="$runtime/operation.lock"
    if ! mkdir "$lock" 2>/dev/null; then
      printf '已有本机服务操作正在进行。\n' >&2
      exit 1
    fi
    trap 'rmdir "$lock"' EXIT
    ;;
esac

case "${1:-status}" in
  start|run)
    if owned_pid >/dev/null; then
      status
      exit
    fi
    if /usr/sbin/lsof -nP -iTCP:3200 -sTCP:LISTEN -t >/dev/null 2>&1; then
      printf '3200 端口已被其他服务占用。\n' >&2
      exit 1
    fi
    data="${UNI_LOCAL_DATA_DIR:?请指定现有 Uni 数据目录}"
    data="$(cd "$data" && pwd)"
    node="${UNI_NODE_BIN:-$(command -v node || true)}"
    [[ -x "$node" && -s "$data/beluga-chat.sqlite" && ! -L "$data/beluga-chat.sqlite" && -f "$data/.env" && -d "$data/node_modules" ]] || {
      printf '缺少 Node、现有数据库、配置或依赖。\n' >&2
      exit 1
    }
    log="$runtime/server.log"
    touch "$log"
    chmod 600 "$log"
    cd "$data"
    command=(/usr/bin/env -i HOME="$HOME" PATH="$PATH" UNI_LOCAL_DATA_DIR="$data"
             NODE_PATH="$data/node_modules" "$node" "$entry")
    if [[ "$1" == run ]]; then
      printf '%s\n' "$$" > "$pidfile"
      rmdir "$lock"
      trap - EXIT
      exec "${command[@]}" >>"$log" 2>&1
    fi
    /usr/bin/nohup "${command[@]}" </dev/null >>"$log" 2>&1 &
    child=$!
    printf '%s\n' "$child" > "$pidfile"
    for attempt in {1..30}; do
      if status > "$runtime/status.txt" 2>/dev/null; then
        cat "$runtime/status.txt"
        exit
      fi
      if ! kill -0 "$child" 2>/dev/null; then break; fi
      sleep 0.2
    done
    if pid="$(owned_pid)"; then kill "$pid"; fi
    printf '启动或监听验证失败，已停止该进程。日志：%s\n' "$log" >&2
    exit 1
    ;;
  stop)
    if pid="$(owned_pid)"; then
      kill "$pid"
      for attempt in {1..25}; do
        if ! owned_pid >/dev/null; then break; fi
        sleep 0.2
      done
      if owned_pid >/dev/null; then
        printf 'Uni 仍在退出。\n' >&2
        exit 1
      fi
    fi
    printf 'Uni 本机服务已停止。\n'
    ;;
  status) status ;;
  *) printf '用法：%s {start|run|stop|status}\n' "$0" >&2; exit 2 ;;
esac
