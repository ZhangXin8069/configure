#!/bin/bash
# screen-keepalive.sh — 强制后台保活：每 interval 秒向指定 screen 会话注入一次 ls
# 仅在「会话 Attached + 画面静态 + 末行为 $/#/% 提示符」时注入；锁被占用或闸门失败时跳过并记录。
# 目标会话优先使用完整 <pid>.<name>（例如 1997.sw），避免多个同名 screen 会话歧义。
set -u

SNAME=""
interval=20
lock=""
activity=""
logf=""
pidfile=""
stopfile=""

usage() {
  cat <<'USAGE'
usage: screen-keepalive.sh --session TARGET [options]
  --session TARGET  目标 screen 会话；多同名会话时必须用完整 <pid>.<name>
  --interval SEC    保活间隔（默认 20，须为 1..29）
  --lock FILE       共享会话锁（可选；需要 flock，非阻塞获取，占用则跳过本轮）
  --activity FILE   活动心跳文件（可选；mtime 在 interval 内则跳过）
  --log FILE        日志文件（可选）
  --pidfile FILE    PID 文件（可选）
  --stopfile FILE   停止标志文件（可选；出现即退出）

Gate: Attached + screen static for >=2s + last non-empty line ends with $, # or %.
       Lone ">" (shell continuation prompt) is never accepted as a shell prompt.
Dependency: screen; flock only when --lock is given (macOS users may install
       conda-forge util-linux and prepend its bin directory to PATH).
USAGE
}

require_value() {
  local opt=$1 value=${2:-}
  if [ -z "$value" ]; then
    echo "$opt requires a value" >&2
    usage >&2
    exit 64
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --session) require_value "$1" "${2:-}"; SNAME="${2:-}"; shift 2 ;;
    --interval) require_value "$1" "${2:-}"; interval="${2:-}"; shift 2 ;;
    --lock) require_value "$1" "${2:-}"; lock="${2:-}"; shift 2 ;;
    --activity) require_value "$1" "${2:-}"; activity="${2:-}"; shift 2 ;;
    --log) require_value "$1" "${2:-}"; logf="${2:-}"; shift 2 ;;
    --pidfile) require_value "$1" "${2:-}"; pidfile="${2:-}"; shift 2 ;;
    --stopfile) require_value "$1" "${2:-}"; stopfile="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown arg: $1" >&2; usage >&2; exit 64 ;;
  esac
done

[ -n "$SNAME" ] || { usage >&2; exit 64; }
case "$interval" in ''|*[!0-9]*) echo "--interval 必须是整数" >&2; exit 64 ;; esac
if [ "$interval" -lt 1 ] || [ "$interval" -ge 30 ]; then
  echo "--interval 必须为 1..29（保活硬性要求 <30）" >&2
  exit 64
fi
command -v screen >/dev/null 2>&1 || { echo "ERROR: screen 未安装或不在 PATH 中" >&2; exit 69; }
if [ -n "$lock" ] && ! command -v flock >/dev/null 2>&1; then
  echo "ERROR: --lock 需要 flock；macOS 可用 conda-forge util-linux 提供 flock 并加入 PATH" >&2
  exit 69
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/screen-keepalive.XXXXXX") || exit 70
cleanup() { rm -rf -- "$TMP" 2>/dev/null; [ -n "$pidfile" ] && rm -f -- "$pidfile"; }
trap 'cleanup' EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP
[ -n "$pidfile" ] && printf '%s\n' "$$" > "$pidfile"

log() { [ -n "$logf" ] && printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$logf"; return 0; }

nap() {
  local n=$1
  while [ "$n" -gt 0 ]; do
    if [ -n "$stopfile" ] && [ -f "$stopfile" ]; then return 1; fi
    sleep 1
    n=$((n - 1))
  done
  return 0
}

file_mtime() {
  local file=$1 value
  value=$(stat -c %Y "$file" 2>/dev/null) \
    || value=$(stat -f %m "$file" 2>/dev/null) \
    || value=0
  case "$value" in ''|*[!0-9]*) value=0 ;; esac
  printf '%s\n' "$value"
}

# 解析目标会话：完整 <pid>.<name> 精确匹配；裸 pid/裸名称仅在唯一匹配时允许。
resolve_session() {
  local lines sid rest n=0 found=""
  lines=$(screen -ls 2>/dev/null) || return 2
  lines=$(printf '%s\n' "$lines" | tr -d '\r')
  # screen -ls 使用前导/分隔制表符并带 CR；用默认 IFS（空格/制表符）拆分首列。
  while read -r sid rest; do
    case "$sid" in
      *.*)
        if [ "$sid" = "$SNAME" ]; then
          printf '%s\n' "$sid"
          return 0
        fi
        case "$SNAME" in
          *.*) ;;
          *[!0-9]*)
            case "$sid" in
              *."$SNAME") n=$((n + 1)); found=$sid ;;
            esac
            ;;
          *)
            case "$sid" in
              "$SNAME".*) printf '%s\n' "$sid"; return 0 ;;
            esac
            ;;
        esac
        ;;
    esac
  done <<GROUPS_EOF
$lines
GROUPS_EOF
  if [ "$n" -eq 1 ]; then
    printf '%s\n' "$found"
    return 0
  fi
  if [ "$n" -gt 1 ]; then return 3; fi
  return 2
}

session_attached() {
  local sid=$1 lines
  lines=$(screen -ls 2>/dev/null) || return 1
  lines=$(printf '%s\n' "$lines" | tr -d '\r')
  printf '%s\n' "$lines" | awk -v s="$sid" '
    $1 == s && tolower($0) ~ /attached/ { found = 1 }
    END { exit(found ? 0 : 1) }
  '
}

# 清洗 hardcopy：去掉 NUL/CR/控制字节与非法字节，避免 screen 缓冲无效字节导致 tr 失败。
last_line_of() {
  local file=$1
  LC_ALL=C tr -d '\000\r' < "$file" 2>/dev/null \
    | LC_ALL=C tr -cd '\11\12\40-\176' 2>/dev/null \
    | LC_ALL=C sed -e 's/[[:space:]]*$//' 2>/dev/null \
    | grep -v '^$' \
    | tail -1
}

gate() {
  local sid=$1 a="$TMP/g1" b="$TMP/g2" last
  [ -n "$sid" ] || return 2
  session_attached "$sid" || return 5
  screen -S "$sid" -X hardcopy "$a" 2>/dev/null || return 2
  sleep 2
  screen -S "$sid" -X hardcopy "$b" 2>/dev/null || return 2
  cmp -s "$a" "$b" || return 3
  last=$(last_line_of "$b")
  case "$last" in
    *'$'|*'#'|*'%') return 0 ;;
    *) return 4 ;;
  esac
}

log "start pid=$$ session=$SNAME interval=$interval"
while :; do
  if [ -n "$stopfile" ] && [ -f "$stopfile" ]; then log "stop requested"; break; fi

  if [ -n "$activity" ] && [ -f "$activity" ]; then
    now=$(date +%s); mt=$(file_mtime "$activity")
    if [ $((now - mt)) -lt "$interval" ]; then nap 5 || break; continue; fi
  fi

  if [ -n "$lock" ]; then
    exec 9>>"$lock" || { log "lock open failed"; nap 5 || break; continue; }
    if ! flock -n 9; then exec 9>&-; log "lock busy, skip"; nap 5 || break; continue; fi
  fi

  if sid=$(resolve_session); then
    if gate "$sid"; then
      screen -S "$sid" -X stuff "ls"
      screen -S "$sid" -X stuff "$(printf '\r')"
      log "inject ls session=$sid"
    else
      gate_rc=$?
      log "gate failed rc=$gate_rc session=$sid, skip (background 不自动清除阻塞)"
    fi
  else
    resolve_rc=$?
    log "session resolve failed rc=$resolve_rc, skip"
  fi

  [ -n "$lock" ] && exec 9>&-
  nap "$interval" || break
done
log "exit pid=$$"
exit 0
