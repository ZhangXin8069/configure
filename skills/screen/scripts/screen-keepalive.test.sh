#!/usr/bin/env bash
_PATH=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)
_NAME=$(basename "${BASH_SOURCE[0]:-$0}")
echo "###${_NAME} in ${_PATH} is running...:$(date "+%Y-%m-%d-%H-%M-%S")###"

set -euo pipefail

TEST_DIR="${_PATH}/.screen-keepalive-test.$$"
cleanup() { rm -rf -- "${TEST_DIR}"; }
trap cleanup EXIT
mkdir -p "${TEST_DIR}/bin" "${TEST_DIR}/real-bin"

_fail() { echo "FAIL: $*" >&2; exit 1; }

REAL_SLEEP=$(command -v sleep)
REAL_SCREEN=$(command -v screen)
REAL_STAT=$(command -v stat)
REAL_FLOCK=$(command -v flock || true)

cat >"${TEST_DIR}/bin/screen" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_SCREEN_CALLS:?}"
case "$*" in
  -ls*) cat "${FAKE_SCREEN_LS:?}" ;;
  *' -X hardcopy '*)
    cp "${FAKE_SCREEN_HARDCOPY:?}" "${@: -1}"
    ;;
  *' -X stuff '*)
    printf '%s\n' "$*" >> "${FAKE_SCREEN_STUFF:?}"
    if [ -n "${FAKE_SCREEN_STOP_ON_STUFF:-}" ]; then
      : > "${FAKE_SCREEN_STOP_ON_STUFF}"
    fi
    ;;
esac
FAKE
chmod +x "${TEST_DIR}/bin/screen"

cat >"${TEST_DIR}/bin/sleep" <<FAKE
#!/usr/bin/env bash
case "\${1:-}" in
  2) exec "${REAL_SLEEP}" 0.05 ;;
  *) exec "${REAL_SLEEP}" 0.01 ;;
esac
FAKE
chmod +x "${TEST_DIR}/bin/sleep"

_run_case() {
  local dir
  dir="${TEST_DIR}/$1"
  mkdir -p "${dir}"
  CASE_DIR="${dir}"
  CASE_LS="${dir}/screen.ls"
  CASE_HARDCOPY="${dir}/hardcopy.txt"
  CASE_CALLS="${dir}/calls.log"
  CASE_STUFF="${dir}/stuff.log"
  CASE_LOG="${dir}/keepalive.log"
  CASE_BIN_DIR="${TEST_DIR}/bin"
  : >"${CASE_CALLS}"
  : >"${CASE_STUFF}"
  : >"${CASE_LOG}"
}

_invoke_keepalive() {
  local timeout_s=$1
  shift
  env PATH="${CASE_BIN_DIR}:${ORIG_PATH}" \
    FAKE_SCREEN_LS="${CASE_LS}" \
    FAKE_SCREEN_HARDCOPY="${CASE_HARDCOPY}" \
    FAKE_SCREEN_CALLS="${CASE_CALLS}" \
    FAKE_SCREEN_STUFF="${CASE_STUFF}" \
    FAKE_SCREEN_STOP_ON_STUFF="${CASE_STOP:-}" \
    timeout "${timeout_s}" bash "${_PATH}/screen-keepalive.sh" "$@"
}

ORIG_PATH=${PATH}

_test_prompt_inject() {
  local rc
  _run_case prompt
  printf 'There is a screen on:\r\n\t12345.sw\t(12/27/26 13:00:00)\t(Attached)\r\n1 Socket in /run/screen.\r\n' >"${CASE_LS}"
  printf '%s\n' '[user@host ~]$' >"${CASE_HARDCOPY}"
  CASE_STOP="${CASE_DIR}/stop"
  set +e
  _invoke_keepalive 5 --session 12345.sw --interval 10 \
    --stopfile "${CASE_STOP}" --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -eq 0 ]] || _fail "prompt case rc=${rc}"
  grep -Fq 'inject ls session=12345.sw' "${CASE_LOG}" || _fail "prompt case did not inject"
  grep -Fq -- '-S 12345.sw -X stuff ls' "${CASE_CALLS}" || _fail "stuff did not use resolved target"
}

_test_secondary_prompt_rejected() {
  local rc
  _run_case secondary
  printf 'There is a screen on:\r\n\t12345.sw\t(12/27/26 13:00:00)\t(Attached)\r\n1 Socket in /run/screen.\r\n' >"${CASE_LS}"
  printf '%s\n' '> ' >"${CASE_HARDCOPY}"
  set +e
  _invoke_keepalive 0.4 --session 12345.sw --interval 10 --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -ne 0 ]] || _fail "secondary prompt case unexpectedly exited 0"
  grep -Fq 'gate failed rc=4' "${CASE_LOG}" || _fail "secondary prompt was not rejected as rc=4"
  ! grep -Fq 'inject ls' "${CASE_LOG}" || _fail "secondary prompt must not inject"
}

_test_invalid_bytes_are_sanitized() {
  local rc
  _run_case invalidbytes
  printf 'There is a screen on:\r\n\t12345.sw\t(12/27/26 13:00:00)\t(Attached)\r\n1 Socket in /run/screen.\r\n' >"${CASE_LS}"
  printf '\377\376\000garbage\r\n[user@host ~]$\n' >"${CASE_HARDCOPY}"
  CASE_STOP="${CASE_DIR}/stop"
  set +e
  _invoke_keepalive 5 --session 12345.sw --interval 10 \
    --stopfile "${CASE_STOP}" --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -eq 0 ]] || _fail "invalid bytes case rc=${rc}"
  grep -Fq 'inject ls session=12345.sw' "${CASE_LOG}" || _fail "invalid bytes broke prompt gate"
}

_test_detached_rejected() {
  local rc
  _run_case detached
  printf 'There is a screen on:\r\n\t12345.sw\t(12/27/26 13:00:00)\t(Detached)\r\n1 Socket in /run/screen.\r\n' >"${CASE_LS}"
  printf '%s\n' '[user@host ~]$' >"${CASE_HARDCOPY}"
  set +e
  _invoke_keepalive 0.4 --session 12345.sw --interval 10 --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -ne 0 ]] || _fail "detached case unexpectedly exited 0"
  grep -Fq 'gate failed rc=5' "${CASE_LOG}" || _fail "detached session was not rejected as rc=5"
  ! grep -Fq 'inject ls' "${CASE_LOG}" || _fail "detached session must not inject"
}

_test_ambiguous_bare_name_rejected() {
  local rc
  _run_case ambiguous
  printf 'There is a screen on:\r\n\t111.sw\t(12/27/26 13:00:00)\t(Attached)\r\n\t222.sw\t(12/27/26 13:00:00)\t(Attached)\r\n1 Socket in /run/screen.\r\n' >"${CASE_LS}"
  printf '%s\n' '[user@host ~]$' >"${CASE_HARDCOPY}"
  set +e
  _invoke_keepalive 0.4 --session sw --interval 10 --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -ne 0 ]] || _fail "ambiguous name case unexpectedly exited 0"
  grep -Fq 'session resolve failed rc=3' "${CASE_LOG}" || _fail "duplicate bare name was not rejected"
  ! grep -Fq 'inject ls' "${CASE_LOG}" || _fail "ambiguous session must not inject"
}

_test_argument_validation() {
  local rc
  set +e
  bash "${_PATH}/screen-keepalive.sh" --session >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -eq 64 ]] || _fail "--session without value rc=${rc}, expected 64"
  set +e
  bash "${_PATH}/screen-keepalive.sh" --session 12345.sw --interval 30 >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -eq 64 ]] || _fail "--interval 30 rc=${rc}, expected 64"
}

_test_macos_stat_fallback() {
  local rc
  _run_case statfallback
  CASE_BIN_DIR="${CASE_DIR}/bin"
  mkdir -p "${CASE_BIN_DIR}"
  cat >"${CASE_BIN_DIR}/stat" <<STAT_FAKE
#!/usr/bin/env bash
if [ "\${1:-}" = "-c" ]; then
  echo "stat: illegal option -- c" >&2
  exit 1
fi
if [ "\${1:-}" = "-f" ] && [ "\${2:-}" = "%m" ]; then
  exec "${REAL_STAT}" -c %Y "\${3:?}"
fi
exec "${REAL_STAT}" "\$@"
STAT_FAKE
  chmod +x "${CASE_BIN_DIR}/stat"
  printf 'There is a screen on:\r\n\t12345.sw\t(12/27/26 13:00:00)\t(Attached)\r\n' >"${CASE_LS}"
  printf '%s\n' '[user@host ~]$' >"${CASE_HARDCOPY}"
  : >"${CASE_DIR}/activity"
  set +e
  _invoke_keepalive 0.3 --session 12345.sw --interval 10 \
    --activity "${CASE_DIR}/activity" --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  [[ "${rc}" -ne 0 ]] || _fail "fresh activity case unexpectedly exited 0"
  ! grep -Fq 'inject ls' "${CASE_LOG}" || _fail "macOS stat fallback failed to read fresh activity mtime"
  ! grep -Fq -- '-X stuff' "${CASE_CALLS}" || _fail "macOS stat fallback injected despite fresh activity"
}

_test_lock_busy_skips() {
  local rc holder
  [[ -n "${REAL_FLOCK}" ]] || return 0
  _run_case lockbusy
  printf 'There is a screen on:\r\n\t12345.sw\t(12/27/26 13:00:00)\t(Attached)\r\n' >"${CASE_LS}"
  printf '%s\n' '[user@host ~]$' >"${CASE_HARDCOPY}"
  "${REAL_FLOCK}" "${CASE_DIR}/keepalive.lock" "${REAL_SLEEP}" 2 &
  holder=$!
  sleep 0.05
  set +e
  _invoke_keepalive 0.3 --session 12345.sw --interval 10 \
    --lock "${CASE_DIR}/keepalive.lock" --log "${CASE_LOG}" >/dev/null 2>&1
  rc=$?
  set -e
  kill "${holder}" 2>/dev/null || true
  wait "${holder}" 2>/dev/null || true
  [[ "${rc}" -ne 0 ]] || _fail "lock busy case unexpectedly exited 0"
  grep -Fq 'lock busy, skip' "${CASE_LOG}" || _fail "busy flock was not reported as lock busy"
  ! grep -Fq 'inject ls' "${CASE_LOG}" || _fail "busy flock must prevent injection"
  ! grep -Fq -- '-X stuff' "${CASE_CALLS}" || _fail "busy flock must not call stuff"
}

main() {
  _test_prompt_inject
  _test_secondary_prompt_rejected
  _test_invalid_bytes_are_sanitized
  _test_detached_rejected
  _test_ambiguous_bare_name_rejected
  _test_macos_stat_fallback
  _test_lock_busy_skips
  _test_argument_validation
}

main "$@"

echo "###${_NAME} in ${_PATH} is done......:$(date "+%Y-%m-%d-%H-%M-%S")###"
