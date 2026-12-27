#!/usr/bin/env bash

set -Eeuo pipefail

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
launcher="$script_dir/agent.sh"
status_script="$script_dir/agent-status.sh"
test_root=$(mktemp -d "${TMPDIR:-/tmp}/agent-launcher-test.XXXXXX")
# macOS 的 TMPDIR（/var → /private/var 符号链接）会让字面路径断言歧义，realpath 化
test_root=$(cd "$test_root" && pwd -P)

cleanup() {
    rm -rf -- "$test_root"
}
trap cleanup EXIT HUP INT TERM

# 屏蔽宿主环境导出的真实 key/模型变量，保证断言确定性（测试内显式前缀赋值仍可覆盖）
unset DEEPSEEK_PAY_API_KEY OPENCODE_GO_API_KEY OPENCODE_API_KEY DEEPSEEK_API_KEY \
      COMMANDCODE_GOAT_API_KEY COMMAND_CODE_API_KEY COMMANDCODE_MODEL COMMANDCODE_EFFORT \
      COMMANDCODE_REASONING_EFFORT COMMANDCODE_PROVIDER COMMAND_CODE_BIN OPENDESIGN_GO_API_KEY \
      CLI_PROXY_API_KEY CLI_PROXY_MANAGEMENT_KEY OPENCODE_ZEN_API_KEY ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_MODEL \
      ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL \
      CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_EFFORT_LEVEL CLAUDE_MODEL OPENCODE_MODEL OPENCODE_VARIANT \
      CODEX_MODEL CODEX_REASONING_EFFORT CODEX_SANDBOX CODEX_APPROVAL CLAUDE_PROVIDER OPENCODE_PROVIDER \
      CODEX_PROVIDER_ID CODEX_PROVIDER_BASE_URL CODEX_PROVIDER_ENV_KEY OPENCODE_AUTOUPDATE \
      CODEX_CHECK_FOR_UPDATE_ON_STARTUP AGENT_ONCE AGENT_AUTO_RESUME AGENT_RESUME_ACTIVE \
      AGENT_DISPATCH_MINIMAL AGENT_DISPATCH_TASK AGENT_DISPATCH_OUTPUT_FILE \
      AGENT_PARENT_LAUNCHER AGENT_PARENT_AGENT AGENT_PARENT_PROVIDER AGENT_PARENT_MODEL \
      AGENT_PARENT_STRENGTH AGENT_PARENT_CWD AGENT_PARENT_WORKSPACE AGENT_PARENT_DATA_ROOT \
      AGENT_PARENT_RUN_ID AGENT_PARENT_MANIFEST AGENT_PARENT_SECURE AGENT_PARENT_SANDBOX \
      AGENT_PARENT_APPROVAL 2>/dev/null || true
# 除显式恢复用例外，关闭 TUI watcher 以保证测试进程和共享 call log 按用例确定性收敛。
AGENT_AUTO_RESUME=0
export AGENT_AUTO_RESUME
# 测试用命令替换会等待继承 stdout 的后台进程；关闭仅面向终端的关键活动监视器，
# 避免 tail -F 持有捕获管道，驱动逻辑本身仍完整执行。
AGENT_LIVE_LOG=0
export AGENT_LIVE_LOG

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

assert_contains() {
    case "$1" in
        *"$2"*) ;;
        *) fail "输出缺少：$2\n实际输出：\n$1" ;;
    esac
}

assert_file_contains() {
    [[ -f "$1" ]] || fail "文件不存在：$1"
    assert_contains "$(cat -- "$1")" "$2"
}

assert_file_not_contains() {
    [[ -f "$1" ]] || fail "文件不存在：$1"
    if command -v rg >/dev/null 2>&1; then
        if rg -Fq -- "$2" "$1"; then
            fail "$1 不应包含：$2"
        fi
    elif grep -Fq -- "$2" "$1"; then
        fail "$1 不应包含：$2"
    fi
}

make_fake() {
    local name="$1"
    local script="$test_root/${name}.sh"
    cat > "$script" <<'EOF'
#!/usr/bin/env bash
set -u
# 模型目录探测调用（codex --version / codex debug models）不计入 FAKE_CALL_LOG
if [[ "$(basename -- "$0")" == fake-codex.sh ]]; then
    case "$*" in
        '--version') printf 'codex-cli 9.9.9%s\n' "${FAKE_CODEX_VERSION_SUFFIX:-}"; exit 0;;
        'debug models'*)
            if [[ "${FAKE_MODELS_REJECT:-0}" == 1 && "$*" == *' -c '* ]]; then
                exit 3
            fi
            if [[ "${FAKE_MODELS_BAD:-0}" == 1 ]]; then
                printf 'not-json\n'
            else
                printf '%s\n' '{"models":[{"slug":"gpt-5.4-mini","display_name":"GPT-5.4-Mini","context_window":272000,"priority":23,"visibility":"hide","supported_reasoning_levels":[{"effort":"low","description":"Fast responses with lighter reasoning"},{"effort":"medium","description":"Balances speed and reasoning depth"},{"effort":"high","description":"Greater reasoning depth"},{"effort":"xhigh","description":"Extra high reasoning depth"}],"base_instructions":"fake template instructions"},{"slug":"gpt-6-astra","display_name":"GPT-6-Astra","context_window":272000,"supported_reasoning_levels":[{"effort":"low","description":"Fast responses with lighter reasoning"},{"effort":"medium","description":"Balances speed and reasoning depth"},{"effort":"high","description":"Greater reasoning depth"},{"effort":"xhigh","description":"Extra high reasoning depth"},{"effort":"max","description":"Maximum reasoning depth for the hardest problems"},{"effort":"ultra","description":"Maximum reasoning depth for the hardest problems"}],"base_instructions":"fake astra instructions"}]}'
            fi
            exit 0;;
    esac
fi
case "$(basename -- "$0")" in
    fake-opencode.sh|fake-opencode-v2.sh)
        if [[ "${1:-}" == '--version' ]]; then
            if [[ "$(basename -- "$0")" == 'fake-opencode-v2.sh' ]]; then
                printf 'opencode v2.0.16\n'
            else
                printf '1.18.32\n'
            fi
            exit 0
        fi
        ;;
esac
if [[ "$(basename -- "$0")" == fake-commandcode.sh ]]; then
    printf '%s\t%s\n' "$0" "$*" >> "$FAKE_CALL_LOG"
    printf 'commandcode-env key=%s model=%s effort=%s\n' \
        "${COMMAND_CODE_API_KEY:-}" "${COMMANDCODE_MODEL:-}" "${COMMANDCODE_EFFORT:-}" >> "$FAKE_CALL_LOG"
    if [[ "${FAKE_COMMANDCODE_FAIL_TUI:-0}" == 1 && "$*" != *' -p '* ]]; then
        printf '%s\n' 'Error: Interactive mode requires a TTY terminal.' >&2
        printf '%s\n' 'Please run this command directly in your terminal, not through a pipe or redirect.' >&2
        exit "${FAKE_COMMANDCODE_TUI_EXIT:-3}"
    fi
    printf '%s\n' '{"type":"event","event":{"type":"run_start","sessionId":"session-commandcode"}}'
    printf '%s\n' '{"type":"result","subtype":"success","sessionId":"session-commandcode","finalText":"CM_OK"}'
    exit 0
fi
printf '%s\t%s\n' "$0" "$*" >> "$FAKE_CALL_LOG"
if [[ "${FAKE_FAIL_RESUMES:-0}" == 1 &&
      "$(basename -- "$0")" == fake-codex.sh &&
      "$*" == *'exec resume'* ]]; then
    fail_count=0
    if [[ -r "${FAKE_FAIL_COUNT_FILE:-}" ]]; then
        fail_count="$(cat -- "$FAKE_FAIL_COUNT_FILE")"
    fi
    [[ "$fail_count" =~ ^[0-9]+$ ]] || fail_count=0
    fail_count=$((fail_count + 1))
    printf '%s\n' "$fail_count" > "${FAKE_FAIL_COUNT_FILE}"
    printf 'simulated resume failure %s\n' "$fail_count" >&2
    exit 7
fi
case "$(basename -- "$0")" in
    fake-codex.sh)
        printf 'codex-session-header %s\n' "${CODEX_OPENCODE_SESSION:-}" >> "$FAKE_CALL_LOG"
        printf 'codex-opencode-keys go=%s api=%s\n' \
            "${OPENCODE_GO_API_KEY:-}" "${OPENCODE_API_KEY:-}" >> "$FAKE_CALL_LOG"
        printf 'codex-zen-key=%s\n' "${OPENCODE_ZEN_API_KEY:-}" >> "$FAKE_CALL_LOG"
        printf 'parent-context launcher=%s agent=%s provider=%s model=%s strength=%s secure=%s\n' \
            "${AGENT_PARENT_LAUNCHER:-}" "${AGENT_PARENT_AGENT:-}" "${AGENT_PARENT_PROVIDER:-}" \
            "${AGENT_PARENT_MODEL:-}" "${AGENT_PARENT_STRENGTH:-}" "${AGENT_PARENT_SECURE:-}" >> "$FAKE_CALL_LOG"
        printf '{"type":"thread.started","thread_id":"thread-fake"}\n'
        if [[ "${FAKE_TRANSIENT_FIRST:-0}" == 1 && "$*" != *'exec resume'* &&
              ! -e "${FAKE_TRANSIENT_MARKER:?}" ]]; then
            : > "$FAKE_TRANSIENT_MARKER"
            printf '{"type":"error","message":"exceeded retry limit, last status: 429 Too Many Requests"}\n' >&2
            printf '{"type":"turn.failed","error":{"message":"exceeded retry limit, last status: 429 Too Many Requests"}}\n' >&2
            exit 1
        fi
        ;;
    fake-opencode.sh|fake-opencode-v2.sh)
        if [[ "$(basename -- "$0")" == 'fake-opencode-v2.sh' ]]; then
            if [[ "${1:-}" == 'session' && "${2:-}" == 'export' ]]; then
                printf '%s\n' '{"messages":[]}'
            else
                printf '%s\n' '{"type":"text","timestamp":1,"sessionID":"session-v2","part":{"type":"text","text":"MOCK_V2_OK"}}'
            fi
        else
            printf 'timestamp=x level=INFO session.id=session-fake message=started\n' >&2
        fi
        printf 'opencode-config: %s\n' "${OPENCODE_CONFIG_CONTENT:-}" >> "$FAKE_CALL_LOG"
        ;;
    fake-claude.sh)
        _json_output=0
        _prev=''
        for _arg in "$@"; do
            printf 'claude-arg: %s\n' "$_arg" >> "$FAKE_CALL_LOG"
            if [[ "${_prev}" == '--output-format' && "${_arg}" == 'json' ]]; then
                _json_output=1
            fi
            if [[ "${_prev}" == '--settings' && -f "${_arg}" ]]; then
                printf 'claude-settings: %s\n' "$(cat -- "${_arg}")" >> "$FAKE_CALL_LOG"
                printf 'claude-settings-path: %s\n' "${_arg}" >> "$FAKE_CALL_LOG"
            fi
            _prev="${_arg}"
        done
        if (( _json_output )) && [[ "${FAKE_CLAUDE_NO_JSON:-0}" != 1 ]]; then
            printf '{"type":"result","subtype":"success","is_error":false,"duration_ms":1,"num_turns":1,"result":"FAKE_CLAUDE_OK","session_id":"session-fake","total_cost_usd":0}\n'
        else
            printf 'session_id=session-fake\n' >&2
            (( _json_output )) && printf 'FAKE_CLAUDE_TEXT_ONLY\n'
        fi
        printf 'claude-env ANTHROPIC_BASE_URL=%s ANTHROPIC_MODEL=%s ANTHROPIC_DEFAULT_OPUS_MODEL=%s ANTHROPIC_DEFAULT_SONNET_MODEL=%s ANTHROPIC_DEFAULT_HAIKU_MODEL=%s ANTHROPIC_AUTH_TOKEN=%s ANTHROPIC_API_KEY=%s CLAUDE_CODE_SUBAGENT_MODEL=%s CLAUDE_CODE_EFFORT_LEVEL=%s CLAUDE_CODE_AUTO_COMPACT_WINDOW=%s LANG=%s LC_ALL=%s\n' \
            "${ANTHROPIC_BASE_URL:-}" "${ANTHROPIC_MODEL:-}" "${ANTHROPIC_DEFAULT_OPUS_MODEL:-}" \
            "${ANTHROPIC_DEFAULT_SONNET_MODEL:-}" "${ANTHROPIC_DEFAULT_HAIKU_MODEL:-}" \
            "${ANTHROPIC_AUTH_TOKEN:-}" "${ANTHROPIC_API_KEY:-}" "${CLAUDE_CODE_SUBAGENT_MODEL:-}" \
            "${CLAUDE_CODE_EFFORT_LEVEL:-}" "${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}" \
            "${LANG:-}" "${LC_ALL:-}" >> "$FAKE_CALL_LOG"
        ;;
esac
exit 0
EOF
    chmod 0755 "$script"
    printf '%s\n' "$script"
}

repo="$test_root/repo"
data="$test_root/data"
mkdir -p "$repo/nested" "$data"
git -C "$repo" init -q
printf '%s\n' '# root instructions' > "$repo/AGENTS.md"
printf '%s\n' '# nested instructions' > "$repo/nested/AGENTS.md"
printf '%s\n' 'first instruction' > "$repo/first.txt"
call_log="$test_root/calls.log"
: > "$call_log"

call_count() {
    awk -F '\t' '$1 ~ /fake-.*[.]sh$/ {n++} END {print n + 0}' "$call_log"
}

fake_codex=$(make_fake fake-codex)
fake_opencode=$(make_fake fake-opencode)
fake_opencode_v2=$(make_fake fake-opencode-v2)
fake_claude=$(make_fake fake-claude)
fake_commandcode=$(make_fake fake-commandcode)
commandcode_home="$test_root/commandcode-home"
mkdir -p "$commandcode_home"

python3 - "$script_dir/agent-config.json" "$script_dir/agent-custom.json.refer" <<'PY' \
    || fail 'agent 配置供应商集合不符合预期'
import json
import sys

expected = {'deepseek-pay', 'opencode-go', 'opencode-zen', 'commandcode-goat', 'opendesign-go', 'cli-proxy-api'}
for path in sys.argv[1:]:
    with open(path, encoding='utf-8') as handle:
        config = json.load(handle)
    assert set(config['providers']) == expected, (path, sorted(config['providers']))
with open(sys.argv[1], encoding='utf-8') as handle:
    base = json.load(handle)
assert set(base['agents']['opencode']['key_providers']) == expected
for name in ('opencode-go', 'opencode-zen', 'commandcode-goat', 'opendesign-go', 'cli-proxy-api'):
    provider = base['providers'][name]
    openai_base = provider['base_url'].rstrip('/')
    assert openai_base.endswith('/v1'), (name, openai_base)
    assert provider['anthropic_base_url'].rstrip('/') == openai_base[:-3], (
        name, provider['anthropic_base_url'], openai_base)
dgo = base['providers']['opendesign-go']
assert (dgo.get('claude') or {}).get('bridge_models') in (None, []), dgo.get('claude')
assert dgo['codex']['bridge_models'] == ['*'], dgo['codex']
assert set(dgo['supported_strengths']) >= {'low', 'medium', 'high', 'xhigh', 'max'}, dgo
with open(sys.argv[2], encoding='utf-8') as handle:
    custom = json.load(handle)
dgo_defaults = custom['providers']['opendesign-go']
assert dgo_defaults['default_models'] == {
    'claude': 'deepseek-v4.1-flash[1m]',
    'opencode': 'opendesign-go/deepseek-v4.1-flash',
    'codex': 'deepseek-v4.1-flash',
    'commandcode': 'deepseek-v4.1-flash',
}, dgo_defaults
assert set(dgo_defaults['default_strengths'].values()) == {'max'}, dgo_defaults
cpa_provider = base['providers']['cli-proxy-api']
assert cpa_provider['env_key'] == 'CLI_PROXY_API_KEY', cpa_provider
assert cpa_provider['base_url'].rstrip('/') == 'https://nat200.natappvip.cc/v1', cpa_provider
assert cpa_provider['anthropic_base_url'].rstrip('/') == 'https://nat200.natappvip.cc', cpa_provider
assert cpa_provider['anthropic_auth'] == 'auth_token', cpa_provider
assert cpa_provider['wire_api'] == 'responses', cpa_provider
assert cpa_provider['models_url'] == 'https://nat200.natappvip.cc/v1/models', cpa_provider
assert 'deepseek-v4.1-flash-free' in cpa_provider['models'], cpa_provider['models'].keys()
zen_provider = base['providers']['opencode-zen']
assert zen_provider['env_key'] == 'OPENCODE_ZEN_API_KEY', zen_provider
assert zen_provider['env_key_fallback'] == 'OPENCODE_GO_API_KEY', zen_provider
assert zen_provider['base_url'].rstrip('/') == 'https://opencode.ai/zen/v1', zen_provider
assert zen_provider['anthropic_base_url'].rstrip('/') == 'https://opencode.ai/zen', zen_provider
assert zen_provider['anthropic_auth'] == 'api_key', zen_provider
assert zen_provider['opencode_provider_id'] == 'opencode', zen_provider
assert 'deepseek-v4.1-flash-free' in zen_provider['models'], zen_provider['models'].keys()
zen_defaults = custom['providers']['opencode-zen']
assert zen_defaults['default_models'] == {
    'claude': 'deepseek-v4.1-flash-free',
    'opencode': 'opencode/deepseek-v4.1-flash-free',
    'codex': 'deepseek-v4.1-flash-free',
    'commandcode': 'deepseek-v4.1-flash-free',
}, zen_defaults
assert set(zen_defaults['default_strengths'].values()) == {'max'}, zen_defaults
cpa_defaults = custom['providers']['cli-proxy-api']
assert cpa_defaults['default_models'] == {
    'claude': 'deepseek-v4.1-flash[1m]',
    'opencode': 'cli-proxy-api/deepseek-v4.1-flash',
    'codex': 'deepseek-v4.1-flash',
    'commandcode': 'deepseek-v4.1-flash',
}, cpa_defaults
assert set(cpa_defaults['default_strengths'].values()) == {'max'}, cpa_defaults
PY
printf 'PASS: agent 供应商集合包含 deepseek-pay/opencode-go/opencode-zen/commandcode-goat/opendesign-go/cli-proxy-api\n'

if ! python3 "$script_dir/agent-protocol-bridge.test.py" >/dev/null 2>&1; then
    fail 'agent-protocol-bridge.py 协议测试失败（单独运行该测试查看详情）'
fi
printf 'PASS: Responses/Messages 到 Chat Completions 的协议桥测试\n'

if ! bash "$script_dir/agent-dispatch.test.sh" >/dev/null 2>&1; then
    fail 'agent-dispatch.sh 派发接口测试失败（单独运行该测试查看详情）'
fi
printf 'PASS: 子 agent 派发接口默认继承、覆盖与 JSON 输出\n'

dispatch_data="$test_root/dispatch-data"
dispatch_before=$(wc -l < "$call_log")
dispatch_output=$(AGENT_DATA_DIR="$dispatch_data" AGENT_MODEL_DISCOVERY=0 \
    CODEX_BIN="$fake_codex" OPENCODE_GO_API_KEY=test-key FAKE_CALL_LOG="$call_log" \
    "$script_dir/agent-dispatch.sh" --agent co --provider go \
    --model fake-dispatch-model --strength low --cwd "$repo/nested" \
    --task 'minimal dispatch integration task' --json)
printf '%s' "$dispatch_output" | python3 -c '
import json,sys
x=json.load(sys.stdin)
assert x["ok"] is True and x["run_id"]
assert x["agent"]=="co" and x["model"]=="fake-dispatch-model"
' || fail "agent-dispatch 与 co 集成失败：$dispatch_output"
dispatch_log=$(printf '%s\n' "$dispatch_output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["log_file"])')
[[ -f "$dispatch_log" ]] || fail "agent-dispatch 日志不存在：$dispatch_log"
dispatch_new=$(tail -n +$((dispatch_before + 1)) "$call_log")
assert_contains "$dispatch_new" '--skip-git-repo-check'
assert_contains "$dispatch_new" 'minimal dispatch integration task'
case "$dispatch_new" in
    *'你是一个多身份智能体'*) fail 'minimal dispatch 不应注入完整 agent prompt' ;;
esac
printf 'PASS: agent-dispatch 与 co 最小 prompt、非 Git trust 参数和任务注入闭环\n'

run_launcher() {
    local name="$1"
    shift
    local binary="$1"
    shift
    local script_root="${AGENT_TEST_SCRIPT_DIR:-$script_dir}"
    local launcher_data="${AGENT_TEST_DATA_DIR:-$data}"
    ln -sf "$launcher" "$test_root/$name"
    case "$name" in
        co) (cd "$repo/nested" && \
            AGENT_DATA_DIR="$launcher_data" AGENT_SCRIPT_DIR="$script_root" \
            AGENT_MODEL_DISCOVERY="${AGENT_MODEL_DISCOVERY:-0}" \
            AGENT_AUTO_RESUME="${AGENT_AUTO_RESUME:-1}" \
            AGENT_RESUME_DELAY="${AGENT_RESUME_DELAY:-10}" \
            FAKE_CALL_LOG="$call_log" \
            FAKE_TRANSIENT_FIRST="${FAKE_TRANSIENT_FIRST:-0}" \
            FAKE_TRANSIENT_MARKER="${FAKE_TRANSIENT_MARKER:-}" \
            FAKE_FAIL_RESUMES="${FAKE_FAIL_RESUMES:-}" \
            FAKE_FAIL_COUNT_FILE="${FAKE_FAIL_COUNT_FILE:-}" \
            CODEX_BIN="$binary" \
            CODEX_PROVIDER_ID="${CODEX_PROVIDER_ID:-}" \
            CODEX_PROVIDER_BASE_URL="${CODEX_PROVIDER_BASE_URL:-}" \
            CODEX_PROVIDER_ENV_KEY="${CODEX_PROVIDER_ENV_KEY:-}" \
            OPENCODE_GO_API_KEY="${OPENCODE_GO_API_KEY:-}" \
            OPENCODE_API_KEY="${OPENCODE_API_KEY:-}" \
            OPENDESIGN_GO_API_KEY="${OPENDESIGN_GO_API_KEY:-}" \
            CLI_PROXY_API_KEY="${CLI_PROXY_API_KEY:-}" \
            OPENCODE_ZEN_API_KEY="${OPENCODE_ZEN_API_KEY:-}" \
            DEEPSEEK_PAY_API_KEY="${DEEPSEEK_PAY_API_KEY:-}" \
            DEEPSEEK_API_KEY= \
            "$test_root/$name" "$@") ;;
        op) (cd "$repo/nested" && \
            AGENT_DATA_DIR="$launcher_data" AGENT_SCRIPT_DIR="$script_root" \
            AGENT_MODEL_DISCOVERY="${AGENT_MODEL_DISCOVERY:-0}" \
            AGENT_AUTO_RESUME="${AGENT_AUTO_RESUME:-1}" \
            AGENT_RESUME_DELAY="${AGENT_RESUME_DELAY:-10}" \
            FAKE_CALL_LOG="$call_log" \
            FAKE_FAIL_RESUMES="${FAKE_FAIL_RESUMES:-}" \
            FAKE_FAIL_COUNT_FILE="${FAKE_FAIL_COUNT_FILE:-}" \
            OPENCODE_BIN="$binary" \
            OPENCODE_GO_API_KEY="${OPENCODE_GO_API_KEY:-}" \
            OPENCODE_API_KEY="${OPENCODE_API_KEY:-}" \
            OPENDESIGN_GO_API_KEY="${OPENDESIGN_GO_API_KEY:-}" \
            CLI_PROXY_API_KEY="${CLI_PROXY_API_KEY:-}" \
            OPENCODE_ZEN_API_KEY="${OPENCODE_ZEN_API_KEY:-}" \
            DEEPSEEK_PAY_API_KEY="${DEEPSEEK_PAY_API_KEY:-}" \
            DEEPSEEK_API_KEY= \
            "$test_root/$name" "$@") ;;
        cl) (cd "$repo/nested" && \
            AGENT_DATA_DIR="$launcher_data" AGENT_SCRIPT_DIR="$script_root" \
            AGENT_MODEL_DISCOVERY="${AGENT_MODEL_DISCOVERY:-0}" \
            AGENT_AUTO_RESUME="${AGENT_AUTO_RESUME:-1}" \
            AGENT_RESUME_DELAY="${AGENT_RESUME_DELAY:-10}" \
            FAKE_CALL_LOG="$call_log" \
            FAKE_FAIL_RESUMES="${FAKE_FAIL_RESUMES:-}" \
            FAKE_FAIL_COUNT_FILE="${FAKE_FAIL_COUNT_FILE:-}" \
            CLAUDE_BIN="$binary" \
            ANTHROPIC_BASE_URL=https://external.invalid/anthropic ANTHROPIC_MODEL=external-model \
            ANTHROPIC_AUTH_TOKEN=external-token \
            ANTHROPIC_DEFAULT_OPUS_MODEL=external-opus ANTHROPIC_DEFAULT_SONNET_MODEL=external-sonnet \
            ANTHROPIC_DEFAULT_HAIKU_MODEL=external-haiku CLAUDE_CODE_SUBAGENT_MODEL=external-subagent \
            CLAUDE_CODE_EFFORT_LEVEL=low CLAUDE_CODE_AUTO_COMPACT_WINDOW=123 \
            DEEPSEEK_PAY_API_KEY="${DEEPSEEK_PAY_API_KEY:-test-deepseek-key}" \
            OPENCODE_GO_API_KEY="${OPENCODE_GO_API_KEY:-}" \
            OPENCODE_API_KEY="${OPENCODE_API_KEY:-}" \
            OPENDESIGN_GO_API_KEY="${OPENDESIGN_GO_API_KEY:-}" \
            CLI_PROXY_API_KEY="${CLI_PROXY_API_KEY:-}" \
            OPENCODE_ZEN_API_KEY="${OPENCODE_ZEN_API_KEY:-}" \
            DEEPSEEK_API_KEY= \
            "$test_root/$name" "$@") ;;
        cm) (cd "$repo/nested" && \
            HOME="$commandcode_home" \
            AGENT_DATA_DIR="$launcher_data" AGENT_SCRIPT_DIR="$script_root" \
            AGENT_MODEL_DISCOVERY="${AGENT_MODEL_DISCOVERY:-0}" \
            AGENT_AUTO_RESUME="${AGENT_AUTO_RESUME:-1}" \
            AGENT_RESUME_DELAY="${AGENT_RESUME_DELAY:-10}" \
            FAKE_CALL_LOG="$call_log" \
            COMMAND_CODE_BIN="$binary" \
            COMMANDCODE_PROVIDER="${COMMANDCODE_PROVIDER:-}" \
            COMMANDCODE_MODEL="${COMMANDCODE_MODEL:-}" \
            COMMANDCODE_EFFORT="${COMMANDCODE_EFFORT:-}" \
            COMMANDCODE_GOAT_API_KEY="${COMMANDCODE_GOAT_API_KEY:-}" \
            COMMAND_CODE_API_KEY="${COMMAND_CODE_API_KEY:-}" \
            OPENCODE_GO_API_KEY="${OPENCODE_GO_API_KEY:-}" \
            OPENCODE_API_KEY="${OPENCODE_API_KEY:-}" \
            OPENDESIGN_GO_API_KEY="${OPENDESIGN_GO_API_KEY:-}" \
            CLI_PROXY_API_KEY="${CLI_PROXY_API_KEY:-}" \
            OPENCODE_ZEN_API_KEY="${OPENCODE_ZEN_API_KEY:-}" \
            DEEPSEEK_PAY_API_KEY="${DEEPSEEK_PAY_API_KEY:-}" \
            DEEPSEEK_API_KEY= \
            "$test_root/$name" "$@") ;;
        *) fail "未知测试 launcher：$name" ;;
    esac
}

set +e
default_codex_output=$(CODEX_MODEL= CODEX_REASONING_EFFORT= CODEX_SERVICE_TIER= CODEX_FAST_MODE= \
    run_launcher co "$fake_codex" --once 2>&1)
default_codex_status=$?
set -e
(( default_codex_status == 0 )) || fail "Codex 默认配置 fake launcher 失败：$default_codex_output"
assert_contains "$default_codex_output" 'Codex: deepseek-v4.1-flash（agent 默认） | reasoning=max'
assert_contains "$default_codex_output" 'provider: opencode-go | tier=standard'
assert_file_contains "$call_log" '--model deepseek-v4.1-flash'
assert_file_contains "$call_log" 'features.fast_mode=false'
assert_file_contains "$call_log" 'model_reasoning_effort="max"'
assert_file_contains "$call_log" 'check_for_update_on_startup=false'
assert_contains "$default_codex_output" 'bridge: Responses -> chat_completions'
assert_file_contains "$call_log" 'model_providers.opencode-go.base_url="http://127.0.0.1:'
assert_file_contains "$call_log" 'model_providers.opencode-go.env_key="OPENCODE_GO_API_KEY"'
assert_file_contains "$call_log" 'model_providers.opencode-go.wire_api="responses"'
assert_file_contains "$call_log" 'model_providers.opencode-go.supports_websockets=false'
assert_file_contains "$call_log" "### 全局 Agent 配置目录（按需读取） ###"
assert_file_contains "$call_log" '用户未指定具体技能时，必须默认进入 auto+all 两技能'
assert_file_contains "$call_log" '不得因任务简单、单步、只读、可直接回答或看起来无需迭代而跳过 auto+all'
assert_file_not_contains "$call_log" '简单单步任务可径直按【工作流程】完成，不强套编排'
assert_file_not_contains "$call_log" 'service_tier='
printf 'PASS: Codex 默认模型、reasoning、默认 opencode-go 途径与 Fast 关闭\n'

default_key_before=$(wc -l < "$call_log")
set +e
default_key_output=$(OPENCODE_API_KEY=test-default-key run_launcher co "$fake_codex" --once 2>&1)
default_key_status=$?
set -e
(( default_key_status == 0 )) || fail "默认 go 基础设置使用 OPENCODE_API_KEY 失败：$default_key_output"
default_key_new=$(tail -n +$((default_key_before + 1)) "$call_log")
assert_contains "$default_key_new" 'codex-opencode-keys go=test-default-key api=test-default-key'
printf 'PASS: 未指定方案时优先 OPENCODE_API_KEY 并沿用 go 基础设置\n'

set +e
codex_output=$(run_launcher co "$fake_codex" --once --model fake-model --reasoning-effort low 2>&1)
codex_status=$?
set -e
(( codex_status == 0 )) || fail "Codex fake launcher 失败：$codex_output"
assert_contains "$codex_output" 'run:'
assert_contains "$codex_output" 'state:'
assert_contains "$codex_output" 'context: 2 层说明文件'
assert_contains "$codex_output" 'max-turns=100'

codex_run_id=$(printf '%s\n' "$codex_output" | sed -n 's/^  run: //p' | head -1)
codex_run="$data/runs/$codex_run_id"
[[ -n "$codex_run" ]] || fail 'Codex run 目录未创建'
assert_file_contains "$codex_run/manifest.env" 'state=finished'
assert_file_contains "$codex_run/manifest.env" 'model=fake-model'
assert_file_contains "$codex_run/context.txt" 'nested/AGENTS.md'
assert_file_contains "$codex_run/context.txt" 'repo/AGENTS.md'
assert_file_contains "$codex_run/events.jsonl" '"event":"session-end"'
assert_file_contains "$call_log" '--model fake-model'
printf 'PASS: Codex --once、模型覆盖、分层上下文和持久状态\n'

transient_before=$(wc -l < "$call_log")
transient_marker=$test_root/transient-first.marker
set +e
transient_output=$(AGENT_AUTO_RESUME=1 AGENT_RESUME_DELAY=0 FAKE_TRANSIENT_FIRST=1 \
    FAKE_TRANSIENT_MARKER="$transient_marker" \
    run_launcher co "$fake_codex" --once --model transient-recovery-model 2>&1)
transient_status=$?
set -e
(( transient_status != 0 )) || fail '首次 429 回合应返回非零，由后台恢复接管'
transient_run_id=$(printf '%s\n' "$transient_output" | sed -n 's/^  run: //p' | head -1)
[[ -n "$transient_run_id" ]] || fail '429 回合未创建可恢复 run'
transient_run="$data/runs/$transient_run_id"
for _attempt in $(seq 1 100); do
    [[ -f "$transient_run/manifest.env" ]] || { sleep 0.1; continue; }
    if grep -Fq 'state=finished' "$transient_run/manifest.env" &&
       grep -Fq 'resume_count=1' "$transient_run/manifest.env" &&
       grep -Fq '"event":"resume-end"' "$transient_run/events.jsonl"; then
        break
    fi
    sleep 0.1
done
assert_file_contains "$transient_run/manifest.env" 'state=finished'
assert_file_contains "$transient_run/manifest.env" 'resume_count=1'
assert_file_contains "$transient_run/manifest.env" 'thread_id=thread-fake'
assert_file_contains "$transient_run/events.jsonl" '"event":"resume-scheduled"'
assert_file_contains "$transient_run/events.jsonl" '"event":"resume-end"'
transient_new=$(tail -n +$((transient_before + 1)) "$call_log")
assert_contains "$transient_new" 'exec resume --model transient-recovery-model'
printf 'PASS: 普通 Codex 进程遇 429 后由 runtime hook 自动恢复同一 thread\n'

set +e
resume_output=$(run_launcher co "$fake_codex" --resume "$codex_run_id" --once 2>&1)
resume_status=$?
set -e
(( resume_status == 0 )) || fail "Codex resume fake launcher 失败：$resume_output"
assert_file_contains "$codex_run/manifest.env" 'resume_count=1'
assert_file_contains "$codex_run/events.jsonl" '"event":"session-resume"'
assert_file_contains "$call_log" 'exec resume'
assert_file_contains "$call_log" 'exec resume --model fake-model'
printf 'PASS: Codex --resume 复用 session 并追加生命周期事件\n'

manifest_backup="$test_root/manifest.env.bak"
cp -- "$codex_run/manifest.env" "$manifest_backup"
awk 'BEGIN {done=0} /^run_id=/ {print "run_id=other-run"; done=1; next} {print} END {if (!done) print "run_id=other-run"}' \
    "$manifest_backup" > "$codex_run/manifest.env"
set +e
run_id_mismatch_output=$(run_launcher co "$fake_codex" --resume "$codex_run_id" --once 2>&1)
run_id_mismatch_status=$?
set -e
cp -- "$manifest_backup" "$codex_run/manifest.env"
(( run_id_mismatch_status != 0 )) || fail 'manifest run_id 与目录名不一致时不应恢复'
assert_contains "$run_id_mismatch_output" 'run_id='
printf 'PASS: manifest run_id 错配会拒绝恢复\n'

stale_pid=999999
while kill -0 "$stale_pid" 2>/dev/null; do
    stale_pid=$((stale_pid + 1))
done
printf '%s\n' "$stale_pid" > "$codex_run/.lock"
set +e
stale_output=$(run_launcher co "$fake_codex" --resume "$codex_run_id" --once 2>&1)
stale_status=$?
set -e
(( stale_status == 0 )) || fail "stale lock 恢复失败：$stale_output"
assert_file_contains "$codex_run/manifest.env" 'resume_count=2'
[[ ! -e "$codex_run/.lock" ]] || fail 'stale lock 恢复后不应残留锁文件'
printf 'PASS: Unix stale lock 可回收且不阻塞恢复\n'

printf '%s\n' "$$" > "$codex_run/.lock"
set +e
busy_output=$(run_launcher co "$fake_codex" --resume "$codex_run_id" --once 2>&1)
busy_status=$?
set -e
(( busy_status == 75 )) || fail "并发锁冲突应返回 75，实际为 ${busy_status}：${busy_output}"
[[ -f "$codex_run/.lock" ]] || fail '锁获取失败时不应删除其他进程的锁'
assert_contains "$(cat "$codex_run/.lock")" "$$"
rm -f -- "$codex_run/.lock"
printf 'PASS: 锁获取失败时不会误删 owner 的锁\n'

co_tui_resume_before=$(wc -l < "$call_log")
printf 'codex-resume-log-sentinel\n' >> "$codex_run/agent.log"
set +e
co_tui_resume_output=$(AGENT_CODEX_APP_SERVER=0 \
    run_launcher co "$fake_codex" --resume "$codex_run_id" 2>&1)
co_tui_resume_status=$?
set -e
(( co_tui_resume_status == 0 )) || fail "Codex TUI resume fake launcher 失败：$co_tui_resume_output"
assert_contains "$co_tui_resume_output" "mode: TUI resume | run=$codex_run_id | thread=thread-fake"
co_tui_resume_new=$(tail -n +$((co_tui_resume_before + 1)) "$call_log")
assert_contains "$co_tui_resume_new" 'resume --model fake-model'
assert_contains "$co_tui_resume_new" 'thread-fake'
case "$co_tui_resume_new" in
    *' exec resume '*) fail 'Codex TUI resume 不应进入 headless exec resume' ;;
esac
assert_file_contains "$codex_run/agent.log" 'codex-resume-log-sentinel'
printf 'PASS: Codex --resume 单独使用进入原生 TUI，且保留原日志\n'

release_lock_dir="$test_root/release-lock"
mkdir -p "$release_lock_dir"
set +e
release_lock_output=$(bash -c '
    set -Eeuo pipefail
    runtime="$1"
    run_dir="$2"
    source "$runtime"
    _NAME=co
    AGENT_RUN_ID=release-test
    AGENT_RUN_DIR="$run_dir"
    AGENT_RUNTIME_STATE=finished
    _agent_runtime_acquire_lock
    printf "%s\n" "other-owner" > "$AGENT_LOCK_FILE"
    _agent_runtime_on_exit 0
' bash "$script_dir/agent-runtime.sh" "$release_lock_dir" 2>&1)
release_lock_status=$?
set -e
(( release_lock_status == 0 )) || fail "非 owner 锁释放测试失败：$release_lock_output"
assert_contains "$(cat -- "$release_lock_dir/.lock")" 'other-owner'
printf 'PASS: 退出清理不会释放非本进程 owner 的锁\n'

set +e
agent_mismatch_output=$(run_launcher op "$fake_opencode" --resume "$codex_run_id" --once 2>&1)
agent_mismatch_status=$?
set -e
(( agent_mismatch_status != 0 )) || fail '不同 agent 不应恢复同一 run'
assert_contains "$agent_mismatch_output" 'agent='
printf 'PASS: 不同 agent 的恢复请求被拒绝\n'

other_repo="$test_root/other-repo"
mkdir -p "$other_repo"
git -C "$other_repo" init -q
set +e
workspace_mismatch_output=$(cd "$other_repo" && \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" \
    FAKE_CALL_LOG="$call_log" CODEX_BIN="$fake_codex" \
    "$test_root/co" --resume "$codex_run_id" --once 2>&1)
workspace_mismatch_status=$?
set -e
(( workspace_mismatch_status != 0 )) || fail '不同 workspace 不应恢复同一 run'
assert_contains "$workspace_mismatch_output" 'workspace_root='
printf 'PASS: 不同 workspace 的恢复请求被拒绝\n'

set +e
op_output=$(OPENCODE_GO_API_KEY=test-go-key DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    run_launcher op "$fake_opencode" --once --file "$repo/first.txt" --time 1s 2>&1)
op_status=$?
set -e
(( op_status == 0 )) || fail "OpenCode fake launcher 失败：$op_output"
assert_contains "$op_output" 'user-input list:'
op_run_id=$(printf '%s\n' "$op_output" | sed -n 's/^  run: //p' | head -1)
op_run="$data/runs/$op_run_id"
assert_file_contains "$op_run/manifest.env" 'agent=opencode'
assert_file_contains "$op_run/manifest.env" 'state=finished'
assert_file_contains "$op_run/inputs.txt" ''
assert_file_contains "$call_log" 'first instruction'
assert_file_contains "$call_log" '"apiKey":"{env:DEEPSEEK_PAY_API_KEY}"'
assert_file_contains "$call_log" '"apiKey":"{env:OPENCODE_GO_API_KEY}"'
assert_file_contains "$call_log" '"model":"opencode-go/deepseek-v4.1-flash","variant":"max"'
assert_file_contains "$call_log" '"autoupdate":false'
assert_file_contains "$call_log" "### 全局 Agent 配置目录（按需读取） ###"
assert_file_contains "$call_log" '### configure Agent Runtime Contract v1 ###'
op_config_json=$(sed -n 's/^opencode-config: //p' "$call_log" | tail -1)
printf '%s' "$op_config_json" | python3 -c 'import json,sys; json.load(sys.stdin)' \
    || fail "OPENCODE_CONFIG_CONTENT 不是合法 JSON：$op_config_json"
printf 'PASS: OpenCode --once、双途径 key 注入与数据目录隔离\n'

# ---- OpenCode V2：原生配置、隔离 server、JSON 会话解析与无 --agent TUI ----
v2_op_before=$(wc -l < "$call_log")
set +e
v2_op_output=$(OPENCODE_GO_API_KEY=test-go-key DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    run_launcher op "$fake_opencode_v2" --once --file "$repo/first.txt" 2>&1)
v2_op_status=$?
set -e
(( v2_op_status == 0 )) || fail "OpenCode V2 fake launcher 失败：$v2_op_output"
assert_contains "$v2_op_output" 'MOCK_V2_OK'
v2_op_run_id=$(printf '%s\n' "$v2_op_output" | sed -n 's/^  run: //p' | head -1)
v2_op_run="$data/runs/$v2_op_run_id"
assert_file_contains "$v2_op_run/manifest.env" 'session_id=session-v2'
assert_file_contains "$v2_op_run/manifest.env" 'state=finished'
v2_op_new=$(tail -n +$((v2_op_before + 1)) "$call_log")
assert_contains "$v2_op_new" '--standalone --model opencode-go/deepseek-v4.1-flash#max --agent build --format json'
assert_contains "$v2_op_new" '--log-level debug'
v2_config_json=$(printf '%s\n' "$v2_op_new" | sed -n 's/^opencode-config: //p' | tail -1)
printf '%s' "$v2_config_json" | python3 -c '
import json,sys
c=json.load(sys.stdin)
assert c["default_agent"]=="build"
assert c["update"]=="disable"
assert c["model"]=="opencode-go/deepseek-v4.1-flash"
assert c["agents"]["build"]["model"]=="opencode-go/deepseek-v4.1-flash#max"
assert set(c["providers"])=={"deepseek","opencode-go","opencode"}
assert c["providers"]["opencode-go"]["options"]["apiKey"]=="{env:OPENCODE_GO_API_KEY}"
assert c["providers"]["opencode"]["options"]["apiKey"]=="{env:OPENCODE_ZEN_API_KEY}"
' || fail "OpenCode V2 原生配置不正确：$v2_config_json"

v2_tui_before=$(wc -l < "$call_log")
set +e
v2_tui_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher op "$fake_opencode_v2" 2>&1)
v2_tui_status=$?
set -e
(( v2_tui_status == 0 )) || fail "OpenCode V2 TUI fake launcher 失败：$v2_tui_output"
v2_tui_new=$(tail -n +$((v2_tui_before + 1)) "$call_log")
assert_contains "$v2_tui_new" '--standalone --auto --prompt'
assert_contains "$v2_tui_new" '--log-level debug'
case "$v2_tui_new" in
    *' --agent '*) fail 'OpenCode V2 顶层 TUI 不应传 --agent' ;;
    *' --port '*) fail 'OpenCode V2 顶层 TUI 不应传 --port（2.2.0 起不支持）' ;;
esac
printf 'PASS: OpenCode V2 原生配置、standalone、JSON 会话解析与 TUI 参数兼容\n'

v2_resume_before=$(wc -l < "$call_log")
printf 'opencode-resume-log-sentinel\n' >> "$v2_op_run/agent.log"
set +e
v2_resume_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher op "$fake_opencode_v2" --resume "$v2_op_run_id" 2>&1)
v2_resume_status=$?
set -e
(( v2_resume_status == 0 )) || fail "OpenCode V2 TUI resume fake launcher 失败：$v2_resume_output"
assert_contains "$v2_resume_output" "mode: TUI resume | run=$v2_op_run_id | session=session-v2"
v2_resume_new=$(tail -n +$((v2_resume_before + 1)) "$call_log")
assert_contains "$v2_resume_new" '--standalone --session session-v2 --auto'
case "$v2_resume_new" in
    *' --prompt '*) fail 'OpenCode TUI resume 不应发送新初始 prompt' ;;
    *' run --standalone -s '*) fail 'OpenCode TUI resume 不应进入 headless run 模式' ;;
esac
assert_file_contains "$v2_op_run/agent.log" 'opencode-resume-log-sentinel'
printf 'PASS: OpenCode --resume 单独使用进入原生 TUI，且保留原日志\n'

set +e
# 未显式选途径：途径取 agents.claude.provider=opencode-go，模型取 agent 层 agents.claude.model
cl_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" --once --file "$repo/first.txt" 2>&1)
cl_status=$?
set -e
(( cl_status == 0 )) || fail "Claude fake launcher 失败：$cl_output"
cl_run_id=$(printf '%s\n' "$cl_output" | sed -n 's/^  run: //p' | head -1)
cl_run="$data/runs/$cl_run_id"
assert_file_contains "$cl_run/manifest.env" 'agent=claude'
assert_file_contains "$cl_run/manifest.env" 'session_id=session-fake'
assert_file_contains "$cl_run/manifest.env" 'model=deepseek-v4.1-flash'
assert_file_contains "$cl_run/events.jsonl" '"event":"session-bound"'
assert_contains "$cl_output" 'FAKE_CLAUDE_OK'
assert_file_contains "$call_log" '--output-format json'
assert_file_contains "$call_log" '--model deepseek-v4.1-flash'
assert_file_contains "$call_log" 'claude-env ANTHROPIC_BASE_URL=https://opencode.ai/zen/go ANTHROPIC_MODEL=deepseek-v4.1-flash[1m] ANTHROPIC_DEFAULT_OPUS_MODEL=deepseek-v4.1-flash[1m] ANTHROPIC_DEFAULT_SONNET_MODEL=deepseek-v4.1-flash[1m] ANTHROPIC_DEFAULT_HAIKU_MODEL=deepseek-v4.1-flash ANTHROPIC_AUTH_TOKEN= ANTHROPIC_API_KEY=test-go-key CLAUDE_CODE_SUBAGENT_MODEL=deepseek-v4.1-flash CLAUDE_CODE_EFFORT_LEVEL=max CLAUDE_CODE_AUTO_COMPACT_WINDOW=1000000'
assert_file_not_contains "$call_log" 'ANTHROPIC_MODEL=external-model'
assert_file_not_contains "$call_log" 'ANTHROPIC_BASE_URL=https://external.invalid/anthropic'
assert_file_not_contains "$call_log" 'ANTHROPIC_AUTH_TOKEN=external-token'
assert_file_not_contains "$call_log" 'CLAUDE_CODE_EFFORT_LEVEL=low'
assert_file_not_contains "$call_log" 'CLAUDE_CODE_AUTO_COMPACT_WINDOW=123'
assert_file_contains "$call_log" '--settings'
settings_line=$(sed -n 's/^claude-settings: //p' "$call_log" | head -1)
assert_contains "$settings_line" '"ANTHROPIC_BASE_URL":"https://opencode.ai/zen/go"'
assert_contains "$settings_line" '"ANTHROPIC_API_KEY":"test-go-key","ANTHROPIC_AUTH_TOKEN":""'
assert_contains "$settings_line" '"ANTHROPIC_MODEL":"deepseek-v4.1-flash[1m]"'
assert_contains "$settings_line" '"CLAUDE_CODE_AUTO_COMPACT_WINDOW":"1000000"'
assert_contains "$settings_line" '"DISABLE_AUTOUPDATER":"1"'
assert_contains "$settings_line" '"statusLine":{"type":"command","command":'
sl_cmd=$(printf '%s' "$settings_line" | python3 -c 'import json,sys; print(json.load(sys.stdin)["statusLine"]["command"])')
[[ "$sl_cmd" == "\"$script_dir/agent-statusline.sh\"" ]] || fail "settings statusLine command 不正确：$sl_cmd"
printf '%s' "$settings_line" | python3 -c 'import json,sys; json.load(sys.stdin)' \
    || fail "claude --settings 不是合法 JSON：$settings_line"
printf '%s' "$settings_line" | python3 -c '
import json,sys
settings=json.load(sys.stdin)
helper=settings.get("apiKeyHelper", "")
assert "OPENCODE_GO_API_KEY" in helper, helper
' || fail "claude --settings 缺少 apiKeyHelper：$settings_line"
settings_path=$(sed -n 's/^claude-settings-path: //p' "$call_log" | head -1)
[[ -n "$settings_path" ]] || fail '未记录 claude --settings 临时文件路径'
[[ ! -e "$settings_path" ]] || fail "claude --settings 临时文件退出后未清理：$settings_path"
assert_file_contains "$call_log" "### 全局 Agent 配置目录（按需读取） ###"
assert_file_contains "$call_log" "### 全局技能（${HOME}/configure/skills） ###"
assert_file_contains "$call_log" '### configure Agent Runtime Contract v1 ###'
printf 'PASS: Claude --once、session 绑定、opencode-go 端点定死环境注入（env+--settings）和持久事件\n'

# --- cl 编码兜底：非 UTF-8 locale 下启动时切换到可用 UTF-8 locale ---
: > "$call_log"
set +e
cl_c_locale_output=$(LC_ALL=C LANG=C OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" --once 2>&1)
cl_c_locale_status=$?
set -e
(( cl_c_locale_status == 0 )) || fail "LC_ALL=C 下 cl 启动失败：$cl_c_locale_output"
# 不同机器可用的 UTF-8 locale 不同：有 C.UTF-8 时优先用它，否则回退 en_US 等。
# 断言"已切换到某个可用 UTF-8 locale"，而不是硬编码某一个名称。
if printf '%s\n' "$cl_c_locale_output" | grep -Eq '已切换为 (C\.UTF-8|C\.utf8|en_US\.UTF-8|en_US\.utf8|zh_CN\.UTF-8|zh_CN\.utf8)'; then
    :
else
    fail "cl 未切换到可用的 UTF-8 locale：$cl_c_locale_output"
fi
if printf '%s\n' "$cl_c_locale_output" | grep -q '已切换为 C\.UTF-8'; then
    assert_file_contains "$call_log" 'LANG=C.UTF-8 LC_ALL=C.UTF-8'
fi
printf 'PASS: cl 在非 UTF-8 locale 下自动切换到可用 UTF-8 locale\n'

# --- screen 内 TERM 归一化：旧会话的 screen/dumb 提升为可用 256 色 term ---
screen_term_fn=$(sed -n '/^_ensure_screen_terminal() {/,/^}/p' "$launcher")
screen_term_out=$(STY=12345.test SCREEN_TERM=screen-256color TERM=screen bash -c "${screen_term_fn}"$'\n''_ensure_screen_terminal; printf "%s\n" "$TERM"')
[[ "$screen_term_out" == 'screen-256color' ]] || fail "screen 内 TERM 未归一化：$screen_term_out"
screen_term_out=$(STY=12345.test SCREEN_TERM=screen-256color TERM=dumb bash -c "${screen_term_fn}"$'\n''_ensure_screen_terminal; printf "%s\n" "$TERM"')
[[ "$screen_term_out" == 'screen-256color' ]] || fail "screen 内 dumb TERM 未归一化：$screen_term_out"
screen_term_out=$(STY='' SCREEN_TERM=screen-256color TERM=screen bash -c "${screen_term_fn}"$'\n''_ensure_screen_terminal; printf "%s\n" "$TERM"')
[[ "$screen_term_out" == 'screen' ]] || fail "screen 外 TERM 不应被修改：$screen_term_out"
printf 'PASS: screen 内 TERM 提升为 256 色且 screen 外保持不变\n'

# --- 实时日志截断按字符进行，不产生半个 UTF-8 字符 ---
clip_fn=$(sed -n '/^_clip_text() {/,/^}/p' "$launcher")
clip_out=$(LC_ALL=C bash -c "${clip_fn}"$'\n''_clip_text "中文测试" 3')
[[ "$clip_out" == '中文测' ]] || fail "LC_ALL=C 下 _clip_text 截断错误：$clip_out"
printf 'PASS: 实时日志截断按字符进行，不产生半个 UTF-8 字符\n'

# --- -file 读取去除 CRLF 的 CR，避免 TUI 显示 ^M ---
crlf_file="$test_root/crlf-instruction.txt"
printf '第一行\r\n第二行\r\n' > "$crlf_file"
: > "$call_log"
set +e
cl_crlf_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" --once --file "$crlf_file" 2>&1)
cl_crlf_status=$?
set -e
(( cl_crlf_status == 0 )) || fail "CRLF 指令 cl 启动失败：$cl_crlf_output"
assert_file_contains "$call_log" 'claude-arg: 第一行'
if ! python3 - "$call_log" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
sys.exit(1 if b"\r" in data else 0)
PY
then
    fail '-file 读取后仍向 claude 传入 CR（会显示 ^M）'
fi
printf 'PASS: -file 指令去除 CRLF 的 CR\n'

cl_drive_before=$(call_count)
set +e
cl_drive_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" --time 1s --max-turns 1 2>&1)
cl_drive_status=$?
set -e
(( cl_drive_status == 0 )) || fail "Claude 多轮驱动 fake launcher 失败：$cl_drive_output"
cl_drive_run_id=$(printf '%s\n' "$cl_drive_output" | sed -n 's/^  run: //p' | head -1)
cl_drive_run="$data/runs/$cl_drive_run_id"
assert_file_contains "$cl_drive_run/manifest.env" 'session_id=session-fake'
assert_file_contains "$cl_drive_run/manifest.env" 'last_reason=达到 max-turns=1'
assert_file_contains "$cl_drive_run/events.jsonl" '"event":"session-bound"'
cl_drive_new=$(tail -n +$((cl_drive_before + 1)) "$call_log")
assert_contains "$cl_drive_new" '--output-format json'
assert_contains "$cl_drive_new" '--resume session-fake'
cl_drive_delta=$(( $(call_count) - cl_drive_before ))
(( cl_drive_delta == 2 )) || fail "Claude 驱动应执行初始回合+1 次继续，实际调用数：$cl_drive_delta"
printf 'PASS: Claude 首轮 JSON 解析 session 并完成继续回合（max-turns=1）\n'

cl_fallback_before=$(call_count)
set +e
cl_fallback_output=$(FAKE_CLAUDE_NO_JSON=1 OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" --time 1s --max-turns 1 2>&1)
cl_fallback_status=$?
set -e
(( cl_fallback_status == 0 )) || fail "Claude JSON 解析回退 fake launcher 失败：$cl_fallback_output"
cl_fallback_run_id=$(printf '%s\n' "$cl_fallback_output" | sed -n 's/^  run: //p' | head -1)
cl_fallback_run="$data/runs/$cl_fallback_run_id"
assert_contains "$cl_fallback_output" '回退 stderr 会话提取'
assert_file_contains "$cl_fallback_run/manifest.env" 'session_id=session-fake'
cl_fallback_delta=$(( $(call_count) - cl_fallback_before ))
(( cl_fallback_delta == 2 )) || fail "Claude 回退路径应继续完成回合，实际调用数：$cl_fallback_delta"
printf 'PASS: Claude JSON 解析失败时回退 stderr 会话提取\n'

cl_dispatch_text=$(AGENT_DATA_DIR="$dispatch_data" AGENT_MODEL_DISCOVERY=0 \
    CLAUDE_BIN="$fake_claude" OPENCODE_GO_API_KEY=test-key FAKE_CALL_LOG="$call_log" \
    "$script_dir/agent-dispatch.sh" --agent cl --provider go \
    --model deepseek-v4.1-flash --cwd "$repo/nested" \
    --task 'minimal claude dispatch task' --text)
[[ "$cl_dispatch_text" == 'FAKE_CLAUDE_OK' ]] || fail "Claude 派发结果未取到 JSON result 文本：$cl_dispatch_text"
printf 'PASS: Claude 派发结果取自 JSON result 文本\n'

tui_cl_before=$(wc -l < "$call_log")
set +e
tui_cl_output=$(run_launcher cl "$fake_claude" 2>&1)
tui_cl_status=$?
set -e
(( tui_cl_status == 0 )) || fail "Claude TUI fake launcher 失败：$tui_cl_output"
tui_cl_new=$(tail -n +$((tui_cl_before + 1)) "$call_log")
assert_contains "$tui_cl_new" '你是一个多身份智能体'
assert_contains "$tui_cl_new" '### 全局 Agent 配置目录（按需读取） ###'
assert_contains "$tui_cl_new" '### configure Agent Runtime Contract v1 ###'
assert_contains "$tui_cl_new" '【子 agent 派发与降级】'
assert_contains "$tui_cl_new" 'agent-dispatch.sh'
assert_contains "$tui_cl_new" '由本 agent 单独串行完成全部子任务'
printf 'PASS: Claude TUI 以初始提示词启动（含注入清单）\n'

cl_tui_resume_before=$(wc -l < "$call_log")
printf 'claude-resume-log-sentinel\n' >> "$cl_run/agent.log"
set +e
cl_tui_resume_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cl "$fake_claude" --resume "$cl_run_id" 2>&1)
cl_tui_resume_status=$?
set -e
(( cl_tui_resume_status == 0 )) || fail "Claude TUI resume fake launcher 失败：$cl_tui_resume_output"
assert_contains "$cl_tui_resume_output" "mode: TUI resume | run=$cl_run_id | session=session-fake"
cl_tui_resume_new=$(tail -n +$((cl_tui_resume_before + 1)) "$call_log")
assert_contains "$cl_tui_resume_new" '--resume session-fake --settings'
case "$cl_tui_resume_new" in
    *' -p '*) fail 'Claude TUI resume 不应进入 headless -p 模式' ;;
esac
assert_file_contains "$cl_run/agent.log" 'claude-resume-log-sentinel'
printf 'PASS: Claude --resume 单独使用进入原生 TUI，且保留原日志\n'

max_turns_before=$(call_count)
set +e
max_turns_output=$(run_launcher co "$fake_codex" --time 1s --max-turns 1 2>&1)
max_turns_status=$?
set -e
(( max_turns_status == 0 )) || fail "max-turns fake launcher 失败：$max_turns_output"
max_turns_run_id=$(printf '%s\n' "$max_turns_output" | sed -n 's/^  run: //p' | head -1)
max_turns_run="$data/runs/$max_turns_run_id"
assert_file_contains "$max_turns_run/manifest.env" 'state=finished'
assert_file_contains "$max_turns_run/manifest.env" 'last_reason=达到 max-turns=1'
max_turns_delta=$(( $(call_count) - max_turns_before ))
(( max_turns_delta == 2 )) || fail "max-turns 应执行初始回合+1 次继续，实际调用数：$max_turns_delta"
printf 'PASS: max-turns 限制继续回合数\n'

max_runtime_before=$(call_count)
set +e
max_runtime_output=$(run_launcher co "$fake_codex" --time 2s --max-runtime 1 2>&1)
max_runtime_status=$?
set -e
(( max_runtime_status == 0 )) || fail "max-runtime fake launcher 失败：$max_runtime_output"
max_runtime_run_id=$(printf '%s\n' "$max_runtime_output" | sed -n 's/^  run: //p' | head -1)
max_runtime_run="$data/runs/$max_runtime_run_id"
assert_file_contains "$max_runtime_run/manifest.env" 'state=finished'
assert_file_contains "$max_runtime_run/manifest.env" 'last_reason=达到 max-runtime=1s'
max_runtime_delta=$(( $(call_count) - max_runtime_before ))
(( max_runtime_delta == 1 )) || fail "max-runtime 到期后不应多发继续回合，实际调用数：$max_runtime_delta"
printf 'PASS: max-runtime 在等待后阻止额外回合\n'

fail_count_file="$test_root/fail-count"
: > "$fail_count_file"
set +e
blocked_output=$(FAKE_FAIL_RESUMES=1 FAKE_FAIL_COUNT_FILE="$fail_count_file" \
    run_launcher co "$fake_codex" --time 1s 2>&1)
blocked_status=$?
set -e
(( blocked_status != 0 )) || fail '连续 resume 失败应返回非零状态'
blocked_run_id=$(printf '%s\n' "$blocked_output" | sed -n 's/^  run: //p' | head -1)
blocked_run="$data/runs/$blocked_run_id"
assert_file_contains "$blocked_run/manifest.env" 'state=blocked'
assert_file_contains "$blocked_run/manifest.env" 'failed_turns=3'
assert_file_contains "$blocked_run/manifest.env" 'last_exit=7'
assert_file_contains "$blocked_run/events.jsonl" '"status":"blocked"'
printf 'PASS: 连续三次继续失败进入 blocked 终态\n'

stop_file="$test_root/stop"
touch "$stop_file"
set +e
stop_output=$(AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" \
    FAKE_CALL_LOG="$call_log" CODEX_BIN="$fake_codex" AGENT_STOP_PATH="$stop_file" \
    "$test_root/co" --time 1s --max-turns 2 --stop-file "$stop_file" 2>&1)
stop_status=$?
set -e
(( stop_status == 0 )) || fail "stop-file fake launcher 失败：$stop_output"
assert_contains "$stop_output" 'run:'
stop_run_id=$(printf '%s\n' "$stop_output" | sed -n 's/^  run: //p' | head -1)
stop_run="$data/runs/$stop_run_id"
assert_file_contains "$stop_run/manifest.env" 'state=stopped'
assert_file_contains "$stop_run/events.jsonl" '"event":"session-stop"'

status_json=$(AGENT_DATA_DIR="$data" "$status_script" --all --json)
if ! printf '%s\n' "$status_json" | python3 -c '
import json, sys
runs = json.load(sys.stdin)
stop_run_id = sys.argv[1]
sys.exit(0 if runs and all(r.get("run_id") for r in runs)
         and any(r["run_id"] == stop_run_id for r in runs) else 1)
' "$stop_run_id"; then
    fail "agent-status JSON 结果不完整：$status_json"
fi
printf 'PASS: stop-file 与 agent-status JSON 只读查询\n'

if find "$repo" -maxdepth 1 -name '.agent.*' -print | grep -q .; then
    fail '工作目录不应生成 .agent.* 运行产物'
fi
printf 'PASS: 工作目录无运行时垃圾\n'

# ---- 临时产物落点：工作区 Git 根 data/tmp，且默认被忽略 ----
assert_file_contains "$codex_run/manifest.env" "scratch_root=$repo/data/tmp"
[[ -d "$repo/data/tmp" ]] || fail "临时产物根未建立：$repo/data/tmp"
git -C "$repo" check-ignore -q -- data/tmp \
    || fail '工作区 data/tmp 应被本地忽略'
[[ -z "$(git -C "$repo" status --porcelain -- data)" ]] \
    || fail "临时产物不应污染 git status：$(git -C "$repo" status --porcelain -- data)"
printf 'PASS: 临时产物落在工作区 data/tmp 且不污染 git status\n'

# ---- 提示词硬约束：关键闸门不得在重构中丢失 ----
prompt_file="$script_dir/agent-prompt.txt"
[[ -r "$prompt_file" ]] || fail "prompt 单一来源缺失：$prompt_file"
for anchor in '请求不阻塞任务推进' '五类必须显式确认的操作' '输出前自查清单' '冲突裁决' \
              '身份体系' '思维方法论' '诚实原则' '访问边界' '通用运行契约' \
              '运行时数据与临时产物落点' 'AGENT_SCRATCH_ROOT'; do
    assert_file_contains "$prompt_file" "$anchor"
done
assert_file_contains "$prompt_file" '一律按【请求不阻塞】直接执行，不得询问'
assert_file_contains "$prompt_file" '本地 `git commit`、`git push`、创建本地标签'
case "$(cat -- "$prompt_file")" in
    *'${CONFIGURE_ROOT}'*) ;;
    *) fail 'prompt 丢失 ${CONFIGURE_ROOT} 占位符' ;;
esac
printf 'PASS: 提示词保留请求不阻塞闸门、五类例外与自查清单\n'

# ---- 配置文件加载：agent-custom.json 替代 refer、坏配置报错 ----
alt_dir="$test_root/altbin"
mkdir -p "$alt_dir"
ln -sf "$script_dir/agent-runtime.sh" "$alt_dir/agent-runtime.sh"
ln -sf "$script_dir/agent-model-catalog.py" "$alt_dir/agent-model-catalog.py"
ln -sf "$script_dir/agent-prompt.txt" "$alt_dir/agent-prompt.txt"
cp -- "$script_dir/agent-config.json" "$alt_dir/agent-config.json"
cat > "$alt_dir/agent-custom.json" <<'EOF'
{
  "providers": {
    "opencode-go": {
      "default_models": {
        "claude": "custom-claude-model",
        "opencode": "opencode-go/custom-op-model",
        "codex": "custom-codex-model"
      },
      "default_strengths": {
        "claude": "medium",
        "opencode": "high",
        "codex": "medium"
      }
    },
    "deepseek-pay": {
      "default_models": {
        "codex": "custom-codex-model"
      },
      "default_strengths": {
        "codex": "low"
      }
    }
  },
  "agents": {
    "claude": {
      "provider": "opencode-go"
    },
    "opencode": {
      "provider": "opencode-go",
      "variant": "low"
    },
    "codex": {
      "provider": "deepseek-pay",
      "reasoning": "high"
    }
  }
}
EOF

custom_cl_before=$(wc -l < "$call_log")
set +e
custom_cl_output=$(AGENT_TEST_SCRIPT_DIR="$alt_dir" OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cl "$fake_claude" --once 2>&1)
custom_cl_status=$?
set -e
(( custom_cl_status == 0 )) || fail "custom 覆盖 cl 失败：$custom_cl_output"
custom_cl_new=$(tail -n +$((custom_cl_before + 1)) "$call_log")
assert_contains "$custom_cl_new" '--model custom-claude-model'
assert_contains "$custom_cl_new" 'claude-env ANTHROPIC_BASE_URL=https://opencode.ai/zen/go'
assert_contains "$custom_cl_new" 'ANTHROPIC_API_KEY=test-go-key'
assert_contains "$custom_cl_new" 'ANTHROPIC_AUTH_TOKEN= '
assert_contains "$custom_cl_new" 'ANTHROPIC_DEFAULT_OPUS_MODEL=custom-claude-model'
assert_contains "$custom_cl_new" 'ANTHROPIC_DEFAULT_SONNET_MODEL=custom-claude-model'
assert_contains "$custom_cl_new" 'CLAUDE_CODE_EFFORT_LEVEL=medium'
printf 'PASS: 个性化 cl 切途径为 opencode-go（x-api-key 认证），模型别名跟随解析链、agent 层未配置时模型/强度回退途径默认\n'

custom_op_before=$(wc -l < "$call_log")
set +e
custom_op_output=$(AGENT_TEST_SCRIPT_DIR="$alt_dir" OPENCODE_GO_API_KEY=test-go-key \
    run_launcher op "$fake_opencode" --once 2>&1)
custom_op_status=$?
set -e
(( custom_op_status == 0 )) || fail "custom 覆盖 op 失败：$custom_op_output"
custom_op_new=$(tail -n +$((custom_op_before + 1)) "$call_log")
assert_contains "$custom_op_new" '"model":"opencode-go/custom-op-model","variant":"low"'
assert_contains "$custom_op_new" '"opencode-go":{"options":{"apiKey":"{env:OPENCODE_GO_API_KEY}"}'
case "$custom_op_new" in
    *DEEPSEEK_PAY_API_KEY*) fail 'custom op 不应注入 key 缺失的途径' ;;
esac
printf 'PASS: 个性化 op 覆盖模型，未显式选途径时旧键 variant 优先于途径默认强度，缺 key 途径不注入\n'

custom_co_before=$(wc -l < "$call_log")
set +e
custom_co_output=$(AGENT_TEST_SCRIPT_DIR="$alt_dir" \
    run_launcher co "$fake_codex" --once 2>&1)
custom_co_status=$?
set -e
(( custom_co_status == 0 )) || fail "custom 覆盖 co 失败：$custom_co_output"
custom_co_new=$(tail -n +$((custom_co_before + 1)) "$call_log")
assert_contains "$custom_co_new" '--model custom-codex-model'
assert_contains "$custom_co_new" 'model_provider="deepseek-pay"'
assert_contains "$custom_co_new" 'model_providers.deepseek-pay.base_url="https://api.deepseek.com"'
assert_contains "$custom_co_new" 'model_providers.deepseek-pay.env_key="DEEPSEEK_PAY_API_KEY"'
assert_contains "$custom_co_new" 'model_providers.deepseek-pay.wire_api="responses"'
assert_contains "$custom_co_new" 'model_reasoning_effort="high"'
printf 'PASS: 个性化 co 切途径为 deepseek-pay，未显式选途径时旧键 reasoning 优先于途径默认强度\n'

# ---- agent 层默认优先于供应商层（两层相互独立；命令行显式模型 > agent 默认 > 途径默认） ----
alt2_dir="$test_root/altbin2"
mkdir -p "$alt2_dir"
ln -sf "$script_dir/agent-runtime.sh" "$alt2_dir/agent-runtime.sh"
ln -sf "$script_dir/agent-model-catalog.py" "$alt2_dir/agent-model-catalog.py"
ln -sf "$script_dir/agent-prompt.txt" "$alt2_dir/agent-prompt.txt"
cp -- "$script_dir/agent-config.json" "$alt2_dir/agent-config.json"
cat > "$alt2_dir/agent-custom.json" <<'EOF'
{
  "providers": {
    "deepseek-pay": {
      "default_models": {
        "claude": "provider-claude-model",
        "opencode": "deepseek/provider-op-model",
        "codex": "provider-codex-model"
      },
      "default_strengths": {
        "claude": "low",
        "opencode": "low",
        "codex": "low"
      }
    },
    "opencode-go": {
      "default_models": {
        "codex": "provider-go-codex-model"
      },
      "default_strengths": {
        "codex": "medium"
      }
    }
  },
  "agents": {
    "claude": {
      "provider": "deepseek-pay",
      "model": "agent-claude-model",
      "strength": "high"
    },
    "opencode": {
      "provider": "deepseek-pay",
      "model": "agent-op-model",
      "strength": "xhigh"
    },
    "codex": {
      "provider": "deepseek-pay",
      "model": "agent-codex-model",
      "strength": "high"
    }
  }
}
EOF

alt2_cl_before=$(wc -l < "$call_log")
set +e
alt2_cl_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" run_launcher cl "$fake_claude" --once 2>&1)
alt2_cl_status=$?
set -e
(( alt2_cl_status == 0 )) || fail "agent 层 cl 默认失败：$alt2_cl_output"
alt2_cl_new=$(tail -n +$((alt2_cl_before + 1)) "$call_log")
assert_contains "$alt2_cl_new" '--model agent-claude-model'
assert_contains "$alt2_cl_new" 'ANTHROPIC_MODEL=agent-claude-model'
assert_contains "$alt2_cl_new" 'ANTHROPIC_DEFAULT_OPUS_MODEL=agent-claude-model'
assert_contains "$alt2_cl_new" 'ANTHROPIC_DEFAULT_SONNET_MODEL=agent-claude-model'
assert_contains "$alt2_cl_new" 'CLAUDE_CODE_EFFORT_LEVEL=high'
printf 'PASS: 未显式选途径时 cl 取 agent 层默认模型/强度（优先于途径默认值）\n'

alt2_op_before=$(wc -l < "$call_log")
set +e
alt2_op_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    run_launcher op "$fake_opencode" --once 2>&1)
alt2_op_status=$?
set -e
(( alt2_op_status == 0 )) || fail "agent 层 op 默认失败：$alt2_op_output"
alt2_op_new=$(tail -n +$((alt2_op_before + 1)) "$call_log")
assert_contains "$alt2_op_new" '"model":"deepseek/agent-op-model","variant":"xhigh"'
printf 'PASS: 未显式选途径时 op 取 agent 层默认模型/强度（优先于途径默认值）\n'

alt2_co_before=$(wc -l < "$call_log")
set +e
alt2_co_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" run_launcher co "$fake_codex" --once 2>&1)
alt2_co_status=$?
set -e
(( alt2_co_status == 0 )) || fail "agent 层 co 默认失败：$alt2_co_output"
alt2_co_new=$(tail -n +$((alt2_co_before + 1)) "$call_log")
assert_contains "$alt2_co_new" '--model agent-codex-model'
assert_contains "$alt2_co_new" 'model_provider="deepseek-pay"'
assert_contains "$alt2_co_new" 'model_reasoning_effort="high"'
printf 'PASS: 未显式选途径时 co 取 agent 层默认模型/强度（优先于途径默认值）\n'

alt2_co_switch_before=$(wc -l < "$call_log")
set +e
alt2_co_switch_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" OPENCODE_GO_API_KEY=test-go-key \
    run_launcher co "$fake_codex" go --once 2>&1)
alt2_co_switch_status=$?
set -e
(( alt2_co_switch_status == 0 )) || fail "agent 层 co 显式切途径失败：$alt2_co_switch_output"
alt2_co_switch_new=$(tail -n +$((alt2_co_switch_before + 1)) "$call_log")
# 显式选途径（快捷词 go）→ providers 层优先于 agent 层，强度同序
assert_contains "$alt2_co_switch_new" '--model provider-go-codex-model'
assert_contains "$alt2_co_switch_new" 'model_provider="opencode-go"'
assert_contains "$alt2_co_switch_new" 'model_reasoning_effort="medium"'
printf 'PASS: 显式切途径（co go）时 providers 层默认模型/强度优先于 agent 层\n'

alt2_co_override_before=$(wc -l < "$call_log")
set +e
alt2_co_override_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" \
    run_launcher co "$fake_codex" --model cli-model --reasoning-effort ultra --once 2>&1)
alt2_co_override_status=$?
set -e
(( alt2_co_override_status == 0 )) || fail "agent 层 co 命令行覆盖失败：$alt2_co_override_output"
alt2_co_override_new=$(tail -n +$((alt2_co_override_before + 1)) "$call_log")
assert_contains "$alt2_co_override_new" '--model cli-model'
assert_contains "$alt2_co_override_new" 'model_reasoning_effort="ultra"'
printf 'PASS: 命令行模型/强度覆盖优先于 agent 层默认\n'

# ---- 显式选途径的两个入口一视同仁（快捷词 / *_PROVIDER 环境变量）：providers 层优先 ----
alt2_cl_env_before=$(wc -l < "$call_log")
set +e
alt2_cl_env_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" CLAUDE_PROVIDER=pay DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    run_launcher cl "$fake_claude" --once 2>&1)
alt2_cl_env_status=$?
set -e
(( alt2_cl_env_status == 0 )) || fail "环境变量选途径 cl 失败：$alt2_cl_env_output"
alt2_cl_env_new=$(tail -n +$((alt2_cl_env_before + 1)) "$call_log")
# CLAUDE_PROVIDER=pay 经别名规整为 deepseek-pay，且与 cl pay 等价地视为显式选途径
assert_contains "$alt2_cl_env_new" '--model provider-claude-model'
assert_contains "$alt2_cl_env_new" 'ANTHROPIC_MODEL=provider-claude-model'
assert_contains "$alt2_cl_env_new" 'ANTHROPIC_BASE_URL=https://api.deepseek.com/anthropic'
assert_contains "$alt2_cl_env_new" 'CLAUDE_CODE_EFFORT_LEVEL=low'
printf 'PASS: CLAUDE_PROVIDER=pay 等价于 cl pay（别名规整 + providers 层优先）\n'

alt2_op_env_before=$(wc -l < "$call_log")
set +e
alt2_op_env_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" OPENCODE_PROVIDER=pay DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    run_launcher op "$fake_opencode" --once 2>&1)
alt2_op_env_status=$?
set -e
(( alt2_op_env_status == 0 )) || fail "环境变量选途径 op 失败：$alt2_op_env_output"
alt2_op_env_new=$(tail -n +$((alt2_op_env_before + 1)) "$call_log")
assert_contains "$alt2_op_env_new" '"model":"deepseek/provider-op-model","variant":"low"'
printf 'PASS: OPENCODE_PROVIDER=pay 显式选途径时取 providers 层模型与强度\n'

# ---- 显式选途径但该途径未配置此 agent：回退 agent 层（go 只配了 codex） ----
alt2_op_go_before=$(wc -l < "$call_log")
set +e
alt2_op_go_output=$(AGENT_TEST_SCRIPT_DIR="$alt2_dir" OPENCODE_GO_API_KEY=test-go-key \
    run_launcher op "$fake_opencode" go --once 2>&1)
alt2_op_go_status=$?
set -e
(( alt2_op_go_status == 0 )) || fail "显式途径缺该 agent 默认值、回退 agent 层失败：$alt2_op_go_output"
alt2_op_go_new=$(tail -n +$((alt2_op_go_before + 1)) "$call_log")
assert_contains "$alt2_op_go_new" '"model":"opencode-go/agent-op-model","variant":"xhigh"'
printf 'PASS: 显式途径未给该 agent 配 default_models/default_strengths 时回退 agent 层\n'

# ---- 两层皆空：明确报错退出 64 ----
empty_dir="$test_root/altbin3"
mkdir -p "$empty_dir"
ln -sf "$script_dir/agent-runtime.sh" "$empty_dir/agent-runtime.sh"
ln -sf "$script_dir/agent-model-catalog.py" "$empty_dir/agent-model-catalog.py"
ln -sf "$script_dir/agent-prompt.txt" "$empty_dir/agent-prompt.txt"
cp -- "$script_dir/agent-config.json" "$empty_dir/agent-config.json"
cat > "$empty_dir/agent-custom.json" <<'EOF'
{
  "providers": {
    "deepseek-pay": {
      "default_models": { "opencode": "deepseek/provider-op-model" },
      "default_strengths": { "opencode": "low" }
    }
  },
  "agents": {
    "claude": { "provider": "deepseek-pay", "model": "", "strength": "" }
  }
}
EOF
set +e
empty_cl_output=$(AGENT_TEST_SCRIPT_DIR="$empty_dir" DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    run_launcher cl "$fake_claude" pay --once 2>&1)
empty_cl_status=$?
set -e
(( empty_cl_status == 64 )) || fail "两层皆空应返回 64，实际 ${empty_cl_status}：$empty_cl_output"
assert_contains "$empty_cl_output" "途径 'deepseek-pay' 未定义 claude 默认模型"
printf 'PASS: providers 层与 agent 层皆未配置模型时单一报错退出 64\n'

# ---- 供应商快捷词：cl go / op pay / co pay / co go ----
switch_cl_before=$(wc -l < "$call_log")
set +e
switch_cl_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" go --once 2>&1)
switch_cl_status=$?
set -e
(( switch_cl_status == 0 )) || fail "cl go 失败：$switch_cl_output"
case "$switch_cl_output" in
    *'未定义 claude 默认模型'*) fail 'opencode-go 已配置 claude 默认模型，不应告警' ;;
esac
switch_cl_new=$(tail -n +$((switch_cl_before + 1)) "$call_log")
assert_contains "$switch_cl_new" 'claude-env ANTHROPIC_BASE_URL=https://opencode.ai/zen/go'
assert_contains "$switch_cl_new" 'ANTHROPIC_MODEL=deepseek-v4.1-flash[1m]'
assert_contains "$switch_cl_new" 'ANTHROPIC_API_KEY=test-go-key'
assert_contains "$switch_cl_new" '--model deepseek-v4.1-flash[1m]'
printf 'PASS: 快捷词 cl go 切换 opencode-go 途径（默认模型 deepseek-v4.1-flash[1m]，x-api-key 认证）\n'

switch_op_pay_before=$(wc -l < "$call_log")
set +e
switch_op_pay_output=$(DEEPSEEK_PAY_API_KEY=test-deepseek-key run_launcher op "$fake_opencode" pay --once 2>&1)
switch_op_pay_status=$?
set -e
(( switch_op_pay_status == 0 )) || fail "op pay 失败：$switch_op_pay_output"
switch_op_pay_new=$(tail -n +$((switch_op_pay_before + 1)) "$call_log")
assert_contains "$switch_op_pay_new" '"model":"deepseek/deepseek-flash"'
printf 'PASS: 快捷词 op pay 切换 deepseek-pay 途径\n'

switch_co_before=$(wc -l < "$call_log")
set +e
switch_co_output=$(run_launcher co "$fake_codex" pay --once 2>&1)
switch_co_status=$?
set -e
(( switch_co_status == 0 )) || fail "co pay 失败：$switch_co_output"
switch_co_new=$(tail -n +$((switch_co_before + 1)) "$call_log")
assert_contains "$switch_co_new" '--model deepseek-flash'
assert_contains "$switch_co_new" 'model_provider="deepseek-pay"'
assert_contains "$switch_co_new" 'model_providers.deepseek-pay.base_url="https://api.deepseek.com"'
assert_contains "$switch_co_new" 'model_providers.deepseek-pay.env_key="DEEPSEEK_PAY_API_KEY"'
assert_contains "$switch_co_new" 'model_providers.deepseek-pay.wire_api="responses"'
assert_contains "$switch_co_new" 'supports_websockets=false'
printf 'PASS: 快捷词 co pay 切换 deepseek-pay 途径并使用默认模型\n'

switch_co_go_before=$(wc -l < "$call_log")
set +e
switch_co_go_output=$(OPENCODE_API_KEY=test-go-key run_launcher co "$fake_codex" go --once 2>&1)
switch_co_go_status=$?
set -e
(( switch_co_go_status == 0 )) || fail "co go 失败：$switch_co_go_output"
switch_co_go_new=$(tail -n +$((switch_co_go_before + 1)) "$call_log")
assert_contains "$switch_co_go_new" '--model deepseek-v4.1-flash'
assert_contains "$switch_co_go_new" 'model_provider="opencode-go"'
assert_contains "$switch_co_go_new" 'model_providers.opencode-go.base_url="http://127.0.0.1:'
assert_contains "$switch_co_go_output" 'bridge: Responses -> chat_completions'
assert_contains "$switch_co_go_new" 'model_providers.opencode-go.wire_api="responses"'
assert_contains "$switch_co_go_new" 'supports_websockets=false'
assert_file_contains "$call_log" 'codex-opencode-keys go=test-go-key api=test-go-key'
assert_file_contains "$call_log" 'parent-context launcher=co agent=codex provider=opencode-go model=deepseek-v4.1-flash strength=max secure=0'
printf 'PASS: 快捷词 co go 切换 opencode-go 途径（Codex 原生会话头）\n'

switch_cl_gt_before=$(wc -l < "$call_log")
set +e
switch_cl_gt_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cl "$fake_claude" gt --once 2>&1)
switch_cl_gt_status=$?
set -e
(( switch_cl_gt_status == 0 )) || fail "cl gt 失败：$switch_cl_gt_output"
switch_cl_gt_new=$(tail -n +$((switch_cl_gt_before + 1)) "$call_log")
assert_contains "$switch_cl_gt_new" 'ANTHROPIC_BASE_URL=https://api.commandcode.ai/provider'
assert_contains "$switch_cl_gt_new" 'ANTHROPIC_MODEL=claude-sonnet-4-6'
assert_contains "$switch_cl_gt_new" 'ANTHROPIC_API_KEY=test-goat-key'
printf 'PASS: 快捷词 cl gt 切换 Command Code GOAT Messages 途径\n'

switch_op_gt_before=$(wc -l < "$call_log")
set +e
switch_op_gt_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher op "$fake_opencode" gt --once 2>&1)
switch_op_gt_status=$?
set -e
(( switch_op_gt_status == 0 )) || fail "op gt 失败：$switch_op_gt_output"
switch_op_gt_new=$(tail -n +$((switch_op_gt_before + 1)) "$call_log")
assert_contains "$switch_op_gt_new" '"apiKey":"{env:COMMANDCODE_GOAT_API_KEY}"'
assert_contains "$switch_op_gt_new" '"model":"commandcode/deepseek/deepseek-v4.1-flash","variant":"max"'
printf 'PASS: 快捷词 op gt 使用 commandcode provider 与 DeepSeek 模型 ID\n'

switch_co_gt_before=$(wc -l < "$call_log")
set +e
switch_co_gt_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher co "$fake_codex" gt --once 2>&1)
switch_co_gt_status=$?
set -e
(( switch_co_gt_status == 0 )) || fail "co gt 失败：$switch_co_gt_output"
switch_co_gt_new=$(tail -n +$((switch_co_gt_before + 1)) "$call_log")
assert_contains "$switch_co_gt_new" '--model deepseek/deepseek-v4.1-flash'
assert_contains "$switch_co_gt_new" 'model_provider="commandcode-goat"'
assert_contains "$switch_co_gt_new" 'model_providers.commandcode-goat.base_url="https://api.commandcode.ai/provider/v1"'
assert_contains "$switch_co_gt_new" 'model_providers.commandcode-goat.env_key="COMMANDCODE_GOAT_API_KEY"'
assert_contains "$switch_co_gt_new" 'model_providers.commandcode-goat.wire_api="responses"'
printf 'PASS: 快捷词 co gt 使用 Command Code Provider API Responses 途径\n'

cm_before=$(wc -l < "$call_log")
set +e
cm_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" --once 2>&1)
cm_status=$?
set -e
(( cm_status == 0 )) || fail "cm 默认运行失败：$cm_output"
cm_run_id=$(printf '%s\n' "$cm_output" | sed -n 's/^  run: //p' | head -1)
cm_run="$data/runs/$cm_run_id"
assert_contains "$cm_output" 'Command Code: deepseek/deepseek-v4.1-flash（agent 默认） | effort=max'
assert_contains "$cm_output" 'provider: commandcode-goat | context=1000000'
assert_contains "$cm_output" 'permission=yolo'
assert_file_contains "$cm_run/manifest.env" 'agent=commandcode'
assert_file_contains "$cm_run/manifest.env" 'launcher=cm'
assert_file_contains "$cm_run/manifest.env" 'model=deepseek/deepseek-v4.1-flash'
assert_file_contains "$cm_run/manifest.env" 'reasoning_effort=max'
assert_file_contains "$cm_run/manifest.env" 'session_id=session-commandcode'
assert_file_contains "$cm_run/manifest.env" 'state=finished'
cm_new=$(tail -n +$((cm_before + 1)) "$call_log")
assert_contains "$cm_new" '--model deepseek/deepseek-v4.1-flash --effort max --yolo --no-auto-update --trust --skip-onboarding'
assert_contains "$cm_new" 'commandcode-env key=test-goat-key'
python3 - "$commandcode_home/.commandcode/config.json" <<'PY' || fail 'cm statusline 未按官方 schema 写入'
import json
import sys

with open(sys.argv[1], encoding='utf-8') as handle:
    config = json.load(handle)
statusline = config['statusline']
assert statusline['version'] == 1
assert statusline['enabled'] is True
ids = [item['id'] for item in statusline['items']]
assert 'model-reasoning' in ids and 'context-used' in ids and 'git-branch' in ids
PY
printf 'PASS: cm 默认模型/强度、1M 上下文、key 映射、manifest 与原生 statusline\n'

cm_tui_before=$(wc -l < "$call_log")
set +e
cm_tui_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" 2>&1)
cm_tui_status=$?
set -e
(( cm_tui_status == 0 )) || fail "cm TUI fake launcher 失败：$cm_tui_output"
cm_tui_run_id=$(printf '%s\n' "$cm_tui_output" | sed -n 's/^  run: //p' | head -1)
cm_tui_run="$data/runs/$cm_tui_run_id"
assert_file_contains "$cm_tui_run/manifest.env" 'session_id='

cm_recovery_session=session-commandcode-recovered
cm_recovery_dir="$commandcode_home/.commandcode/projects/recovery"
mkdir -p "$cm_recovery_dir"
{
    printf '{"type":"session","id":"%s","cwd":"%s","timestamp":"%s"}\n' \
        "$cm_recovery_session" "$repo/nested" "$(date "+%Y-%m-%dT%H:%M:%S%z")"
    printf '{"type":"message","message":{"role":"user","content":"run_id=%s"}}\n' "$cm_tui_run_id"
} > "$cm_recovery_dir/$cm_recovery_session.jsonl"

cm_tui_resume_before=$(wc -l < "$call_log")
printf 'cm-resume-log-sentinel\n' >> "$cm_tui_run/agent.log"
set +e
cm_tui_resume_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" --resume "$cm_tui_run_id" 2>&1)
cm_tui_resume_status=$?
set -e
(( cm_tui_resume_status == 0 )) || fail "cm TUI resume fake launcher 失败：$cm_tui_resume_output"
assert_contains "$cm_tui_resume_output" \
    "mode: TUI resume | run=$cm_tui_run_id | session=$cm_recovery_session"
cm_tui_resume_new=$(tail -n +$((cm_tui_resume_before + 1)) "$call_log")
assert_contains "$cm_tui_resume_new" "--resume $cm_recovery_session"
case "$cm_tui_resume_new" in
    *' -p '*) fail 'cm TUI resume 不应进入 headless -p 模式' ;;
esac
assert_file_contains "$cm_tui_run/manifest.env" "session_id=$cm_recovery_session"
assert_file_contains "$cm_tui_run/agent.log" 'cm-resume-log-sentinel'
printf 'PASS: cm --resume 可从旧 TUI run 反查 session 并进入原生 TUI\n'

cm_goal_before=$(wc -l < "$call_log")
set +e
cm_goal_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" --goal 'get the test suite green' --once 2>&1)
cm_goal_status=$?
set -e
(( cm_goal_status == 0 )) || fail "cm goal 失败：$cm_goal_output"
assert_contains "$cm_goal_output" 'goal: get the test suite green | native /goal | budget=1000'
cm_goal_run_id=$(printf '%s\n' "$cm_goal_output" | sed -n 's/^  run: //p' | head -1)
cm_goal_run="$data/runs/$cm_goal_run_id"
cm_goal_new=$(tail -n +$((cm_goal_before + 1)) "$call_log")
assert_contains "$cm_goal_new" '-p /goal get the test suite green --model deepseek/deepseek-v4.1-flash'
assert_contains "$cm_goal_new" '--yolo --no-auto-update --max-turns 1000 --trust --skip-onboarding'
assert_contains "$cm_goal_new" '--tools-enable todo_write'
assert_file_contains "$cm_goal_run/manifest.env" 'goal_objective=get the test suite green'
printf 'PASS: cm 原生 /goal 模式、yolo 与 goal turn budget\n'

cm_goal_resume_before=$(wc -l < "$call_log")
set +e
cm_goal_resume_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" --resume "$cm_goal_run_id" --once 2>&1)
cm_goal_resume_status=$?
set -e
(( cm_goal_resume_status == 0 )) || fail "cm goal resume 失败：$cm_goal_resume_output"
cm_goal_resume_new=$(tail -n +$((cm_goal_resume_before + 1)) "$call_log")
assert_contains "$cm_goal_resume_new" '-p /goal get the test suite green --session session-commandcode'
assert_contains "$cm_goal_resume_new" '--tools-enable todo_write'
assert_contains "$cm_goal_resume_new" '--max-turns 1000'
printf 'PASS: cm goal 写入 manifest 并在 --resume 时重新发送 /goal\n'

# 无 goal、无 -file 的 --resume --once 必须真的发出一个回合，不能空转后标记 finished。
cm_plain_once_before=$(wc -l < "$call_log")
set +e
cm_plain_once_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" --resume "$cm_tui_run_id" --once 2>&1)
cm_plain_once_status=$?
set -e
(( cm_plain_once_status == 0 )) || fail "cm --resume --once 失败：$cm_plain_once_output"
cm_plain_once_new=$(tail -n +$((cm_plain_once_before + 1)) "$call_log")
assert_contains "$cm_plain_once_new" '-p 继续 --session session-commandcode'
assert_file_contains "$cm_tui_run/manifest.env" 'state=finished'
printf 'PASS: cm --resume --once 无 goal/file 时补发「继续」而非空转假成功\n'

cm_drive_before=$(wc -l < "$call_log")
set +e
cm_drive_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key \
    run_launcher cm "$fake_commandcode" --time 1s --max-turns 1 2>&1)
cm_drive_status=$?
set -e
(( cm_drive_status == 0 )) || fail "cm 驱动模式失败：$cm_drive_output"
cm_drive_new=$(tail -n +$((cm_drive_before + 1)) "$call_log")
cm_drive_resume_line=$(printf '%s\n' "$cm_drive_new" | grep -F -- '-p 继续 --session session-commandcode' | head -1)
[[ -n "$cm_drive_resume_line" ]] || fail "cm 驱动模式未发出继续回合：$cm_drive_new"
assert_contains "$cm_drive_resume_line" '--tools-enable todo_write'
assert_contains "$cm_drive_resume_line" '--max-turns 1000'
assert_contains "$cm_drive_resume_line" '--add-dir'
assert_contains "$cm_drive_resume_line" '--skill'
printf 'PASS: cm 继续回合保留工具、add-dir/skill 与放宽回合上限\n'

cm_go_before=$(wc -l < "$call_log")
set +e
cm_go_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cm "$fake_commandcode" go --once 2>&1)
cm_go_status=$?
set -e
(( cm_go_status == 0 )) || fail "cm go 失败：$cm_go_output"
assert_contains "$cm_go_output" 'Command Code: opencode-go/deepseek-v4.1-flash（途径默认） | effort=max'
assert_contains "$cm_go_output" 'provider: opencode-go (BYOK)'
cm_go_new=$(tail -n +$((cm_go_before + 1)) "$call_log")
assert_contains "$cm_go_new" '--model opencode-go/deepseek-v4.1-flash --effort max'
python3 - "$commandcode_home/.commandcode/providers.json" <<'PY' || fail 'cm go 未写入正确的 BYOK provider'
import json
import sys

with open(sys.argv[1], encoding='utf-8') as handle:
    providers = json.load(handle)['provider']
go = providers['opencode-go']
assert go['baseURL'] == 'https://opencode.ai/zen/go/v1'
assert go['apiKey'] == '$OPENCODE_GO_API_KEY'
assert 'deepseek-v4.1-flash' in go['models']
assert go['models']['deepseek-v4.1-flash']['contextWindow'] == 1000000
assert go['models']['deepseek-v4.1-flash']['reasoningEfforts']
assert go['models']['minimax-m3']['api'] == 'anthropic-messages'
assert go['models']['minimax-m3']['baseURL'] == 'https://opencode.ai/zen/go'
pay = providers['deepseek-pay']
assert pay['baseURL'] == 'https://api.deepseek.com'
assert pay['apiKey'] == '$DEEPSEEK_PAY_API_KEY'
assert 'deepseek-v4.1-flash' in pay['models']
assert pay['models']['deepseek-v4.1-flash']['contextWindow'] == 1000000
assert 'commandcode-goat' not in providers
PY
printf 'PASS: cm go 使用 BYOK providers.json 与 opencode-go/ 模型前缀\n'

# BYOK 只替换模型通路，Command Code CLI 仍需账号凭据才会越过登录门。
cm_acct_fallback_before=$(wc -l < "$call_log")
set +e
cm_acct_fallback_output=$(COMMANDCODE_GOAT_API_KEY=test-account-key OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cm "$fake_commandcode" go --once 2>&1)
cm_acct_fallback_status=$?
set -e
(( cm_acct_fallback_status == 0 )) || fail "cm go 账号凭据兜底失败：$cm_acct_fallback_output"
assert_contains "$cm_acct_fallback_output" '已用 COMMANDCODE_GOAT_API_KEY 作为账号认证'
cm_acct_fallback_new=$(tail -n +$((cm_acct_fallback_before + 1)) "$call_log")
assert_contains "$cm_acct_fallback_new" 'commandcode-env key=test-account-key'
printf 'PASS: cm go 缺账号凭据时用 COMMANDCODE_GOAT_API_KEY 兜底\n'

cm_acct_missing_before=$(wc -l < "$call_log")
set +e
cm_acct_missing_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cm "$fake_commandcode" go --once 2>&1)
cm_acct_missing_status=$?
set -e
(( cm_acct_missing_status == 0 )) || fail "cm go 缺凭据路径失败：$cm_acct_missing_output"
assert_contains "$cm_acct_missing_output" 'CLI 会停在登录门'
printf 'PASS: cm go 完全无账号凭据时给出登录门告警\n'

mkdir -p "$commandcode_home/.commandcode"
printf '%s\n' '{"apiKey":"stored-account-key","userName":"tester"}' >"$commandcode_home/.commandcode/auth.json"
cm_acct_file_before=$(wc -l < "$call_log")
set +e
cm_acct_file_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cm "$fake_commandcode" go --once 2>&1)
cm_acct_file_status=$?
set -e
(( cm_acct_file_status == 0 )) || fail "cm go auth.json 路径失败：$cm_acct_file_output"
case "$cm_acct_file_output" in
    *'已用 COMMANDCODE_GOAT_API_KEY 作为账号认证'*) fail 'auth.json 已存在时不应再注入兜底账号凭据' ;;
    *'CLI 会停在登录门'*) fail 'auth.json 已存在时不应告警登录门' ;;
esac
cm_acct_file_new=$(tail -n +$((cm_acct_file_before + 1)) "$call_log")
assert_contains "$cm_acct_file_new" 'commandcode-env key='
rm -f "$commandcode_home/.commandcode/auth.json"
printf 'PASS: cm go 已登录（auth.json）时不注入兜底凭据\n'

# TUI 的 stderr 落在日志里；启动即退出必须把尾部错误回显到终端，否则用户只看到空屏后秒退。
set +e
cm_tui_fail_output=$(FAKE_COMMANDCODE_FAIL_TUI=1 \
    run_launcher cm "$fake_commandcode" go 2>&1)
cm_tui_fail_status=$?
set -e
(( cm_tui_fail_status == 3 )) || fail "cm TUI 失败退出码未透传：$cm_tui_fail_status"
assert_contains "$cm_tui_fail_output" 'command-code 退出码 3（运行'
assert_contains "$cm_tui_fail_output" 'Interactive mode requires a TTY terminal.'
printf 'PASS: cm TUI 非零退出时回显日志尾部错误\n'

# 退出码为 0 但启动即结束（例如交互式入口直接返回）同样要暴露日志尾部。
set +e
cm_tui_fast_output=$(FAKE_COMMANDCODE_FAIL_TUI=1 FAKE_COMMANDCODE_TUI_EXIT=0 \
    run_launcher cm "$fake_commandcode" go 2>&1)
cm_tui_fast_status=$?
set -e
(( cm_tui_fast_status == 0 )) || fail "cm TUI 秒退退出码异常：$cm_tui_fast_status"
assert_contains "$cm_tui_fast_output" 'command-code 退出码 0（运行'
assert_contains "$cm_tui_fast_output" 'Interactive mode requires a TTY terminal.'
printf 'PASS: cm TUI 退出码 0 的秒退同样回显日志尾部\n'

cm_pay_before=$(wc -l < "$call_log")
set +e
cm_pay_output=$(DEEPSEEK_PAY_API_KEY=test-pay-key \
    run_launcher cm "$fake_commandcode" pay --once 2>&1)
cm_pay_status=$?
set -e
(( cm_pay_status == 0 )) || fail "cm pay 失败：$cm_pay_output"
assert_contains "$cm_pay_output" 'provider: deepseek-pay (BYOK)'
cm_pay_new=$(tail -n +$((cm_pay_before + 1)) "$call_log")
assert_contains "$cm_pay_new" '--model deepseek-pay/deepseek-v4.1-flash --effort max'
printf 'PASS: cm pay 使用 deepseek-pay/ 模型前缀\n'

cm_suffix_before=$(wc -l < "$call_log")
set +e
cm_suffix_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cm "$fake_commandcode" go 'deepseek-v4.1-flash[1m]' --once 2>&1)
cm_suffix_status=$?
set -e
(( cm_suffix_status == 0 )) || fail "cm go 上下文后缀失败：$cm_suffix_output"
cm_suffix_new=$(tail -n +$((cm_suffix_before + 1)) "$call_log")
assert_contains "$cm_suffix_new" '--model opencode-go/deepseek-v4.1-flash --effort max'
printf 'PASS: cm BYOK 模型剥离 [1m] 上下文后缀\n'

switch_op_go_glm_before=$(wc -l < "$call_log")
set +e
switch_op_go_glm_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher op "$fake_opencode" go glm5.3-flash --once 2>&1)
switch_op_go_glm_status=$?
set -e
(( switch_op_go_glm_status == 0 )) || fail "op go GLM 失败：$switch_op_go_glm_output"
switch_op_go_glm_new=$(tail -n +$((switch_op_go_glm_before + 1)) "$call_log")
assert_contains "$switch_op_go_glm_new" '"model":"opencode-go/glm-5.3-flash"'
printf 'PASS: op go 模型 ID 使用 opencode-go/ 前缀\n'

# ---- 新快捷词别名 cgo/tgo 与 dgo(opendesign-go) 自定义 provider ----
cgo_before=$(wc -l < "$call_log")
set +e
cgo_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher op "$fake_opencode" cgo --once 2>&1)
cgo_status=$?
set -e
(( cgo_status == 0 )) || fail "op cgo 失败：$cgo_output"
cgo_new=$(tail -n +$((cgo_before + 1)) "$call_log")
assert_contains "$cgo_output" 'opencode-go/deepseek-v4.1-flash（途径默认）'
assert_contains "$cgo_new" '"model":"opencode-go/deepseek-v4.1-flash","variant":"max"'
printf 'PASS: 快捷词 cgo 等价于 go（opencode-go）\n'

tgo_before=$(wc -l < "$call_log")
set +e
tgo_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key run_launcher op "$fake_opencode" tgo --once 2>&1)
tgo_status=$?
set -e
(( tgo_status == 0 )) || fail "op tgo 失败：$tgo_output"
tgo_new=$(tail -n +$((tgo_before + 1)) "$call_log")
assert_contains "$tgo_new" '"apiKey":"{env:COMMANDCODE_GOAT_API_KEY}"'
assert_contains "$tgo_new" '"model":"commandcode/deepseek/deepseek-v4.1-flash","variant":"max"'
printf 'PASS: 快捷词 tgo 等价于 gt（commandcode-goat）\n'

dgo_op_before=$(wc -l < "$call_log")
set +e
dgo_op_output=$(OPENDESIGN_GO_API_KEY=test-dgo-key \
    run_launcher op "$fake_opencode" dgo --model dgo-test-model --once 2>&1)
dgo_op_status=$?
set -e
(( dgo_op_status == 0 )) || fail "op dgo 失败：$dgo_op_output"
dgo_op_new=$(tail -n +$((dgo_op_before + 1)) "$call_log")
assert_contains "$dgo_op_new" '"model":"opendesign-go/dgo-test-model","variant":"max"'
dgo_op_config=$(printf '%s\n' "$dgo_op_new" | sed -n 's/^opencode-config: //p' | tail -1)
printf '%s' "$dgo_op_config" | python3 -c '
import json,sys
c=json.load(sys.stdin)
p=c["provider"]["opendesign-go"]
assert p["npm"]=="@ai-sdk/openai-compatible"
assert p["name"]=="OpenDesign Go"
assert p["options"]["baseURL"]=="https://amr-link.open-design.ai/v1"
assert p["options"]["apiKey"]=="{env:OPENDESIGN_GO_API_KEY}"
' || fail "op dgo 自定义 provider 配置不正确：$dgo_op_config"
printf 'PASS: op dgo 注入 OpenAI 兼容 npm/baseURL 与 OPENDESIGN_GO_API_KEY\n'

dgo_cl_before=$(wc -l < "$call_log")
set +e
dgo_cl_output=$(OPENDESIGN_GO_API_KEY=test-dgo-key \
    run_launcher cl "$fake_claude" dgo --model dgo-test-model --once 2>&1)
dgo_cl_status=$?
set -e
(( dgo_cl_status == 0 )) || fail "cl dgo 失败：$dgo_cl_output"
dgo_cl_new=$(tail -n +$((dgo_cl_before + 1)) "$call_log")
case "$dgo_cl_output" in
    *'bridge:'*) fail 'cl dgo 应直连 Anthropic 兼容根端点，不应启动协议桥' ;;
esac
assert_contains "$dgo_cl_new" 'ANTHROPIC_BASE_URL=https://amr-link.open-design.ai'
assert_contains "$dgo_cl_new" 'ANTHROPIC_MODEL=dgo-test-model'
assert_contains "$dgo_cl_new" 'ANTHROPIC_API_KEY=test-dgo-key'
assert_contains "$dgo_cl_new" 'CLAUDE_CODE_EFFORT_LEVEL=max'
assert_contains "$dgo_cl_new" 'printenv OPENDESIGN_GO_API_KEY'
dgo_cl_settings=$(printf '%s\n' "$dgo_cl_new" | sed -n 's/^claude-settings: //p' | tail -1)
assert_contains "$dgo_cl_settings" '"ANTHROPIC_BASE_URL":"https://amr-link.open-design.ai"'
assert_contains "$dgo_cl_settings" '"CLAUDE_CODE_EFFORT_LEVEL":"max"'
printf 'PASS: cl dgo 直连 Anthropic 兼容根端点（无 /v1）与 OPENDESIGN_GO_API_KEY\n'

dgo_co_before=$(wc -l < "$call_log")
set +e
dgo_co_output=$(OPENDESIGN_GO_API_KEY=test-dgo-key \
    run_launcher co "$fake_codex" dgo --model dgo-test-model --once 2>&1)
dgo_co_status=$?
set -e
(( dgo_co_status == 0 )) || fail "co dgo 失败：$dgo_co_output"
dgo_co_new=$(tail -n +$((dgo_co_before + 1)) "$call_log")
assert_contains "$dgo_co_output" 'bridge: Responses -> chat_completions'
assert_contains "$dgo_co_output" 'provider: opendesign-go | tier=standard'
assert_contains "$dgo_co_new" '--model dgo-test-model'
assert_contains "$dgo_co_new" 'model_provider="opendesign-go"'
assert_contains "$dgo_co_new" 'model_providers.opendesign-go.base_url="http://127.0.0.1:'
assert_contains "$dgo_co_new" 'model_providers.opendesign-go.env_key="OPENDESIGN_GO_API_KEY"'
assert_contains "$dgo_co_new" 'model_providers.opendesign-go.wire_api="responses"'
assert_contains "$dgo_co_new" 'model_reasoning_effort="max"'
printf 'PASS: co dgo 通过本地 Responses -> chat_completions 协议桥\n'

dgo_co_run_id=$(printf '%s\n' "$dgo_co_output" | sed -n 's/^  run: //p' | head -1)
dgo_co_resume_before=$(wc -l < "$call_log")
set +e
dgo_co_resume_output=$(AGENT_CODEX_APP_SERVER=0 OPENDESIGN_GO_API_KEY=test-dgo-key \
    run_launcher co "$fake_codex" dgo --resume "$dgo_co_run_id" 2>&1)
dgo_co_resume_status=$?
set -e
(( dgo_co_resume_status == 0 )) ||
    fail "co dgo --resume TUI 失败：$dgo_co_resume_output"
assert_contains "$dgo_co_resume_output" \
    "mode: TUI resume | run=$dgo_co_run_id | thread=thread-fake"
dgo_co_resume_new=$(tail -n +$((dgo_co_resume_before + 1)) "$call_log")
assert_contains "$dgo_co_resume_new" 'resume --model dgo-test-model'
assert_contains "$dgo_co_resume_new" 'model_provider="opendesign-go"'
case "$dgo_co_resume_new" in
    *' exec resume '*) fail 'co dgo --resume 不应进入 headless exec resume' ;;
esac
printf 'PASS: co dgo --resume RUN_ID 语法进入原生 TUI 恢复\n'

dgo_cache="$data/cache/provider-models/opendesign-go.json"
mkdir -p "$(dirname -- "$dgo_cache")"
cat > "$dgo_cache" <<'JSON'
{
  "schema": "agent-model-catalog/v1",
  "provider": "opendesign-go",
  "updated_at": 0,
  "sources": ["test"],
  "models": {
    "dgo-test-model": {
      "id": "dgo-test-model",
      "supported_strengths": ["high", "max"]
    }
  }
}
JSON
dgo_cm_before=$(wc -l < "$call_log")
set +e
dgo_cm_output=$(OPENDESIGN_GO_API_KEY=test-dgo-key \
    run_launcher cm "$fake_commandcode" dgo --model dgo-test-model --once 2>&1)
dgo_cm_status=$?
set -e
(( dgo_cm_status == 0 )) || fail "cm dgo 失败：$dgo_cm_output"
dgo_cm_new=$(tail -n +$((dgo_cm_before + 1)) "$call_log")
assert_contains "$dgo_cm_output" 'Command Code: opendesign-go/dgo-test-model'
assert_contains "$dgo_cm_output" 'provider: opendesign-go (BYOK)'
assert_contains "$dgo_cm_new" '--model opendesign-go/dgo-test-model --effort max'
python3 - "$commandcode_home/.commandcode/providers.json" <<'PY' || fail 'cm dgo 未写入正确的 BYOK provider'
import json
import sys

with open(sys.argv[1], encoding='utf-8') as handle:
    providers = json.load(handle)['provider']
dgo = providers['opendesign-go']
assert dgo['baseURL'] == 'https://amr-link.open-design.ai/v1', dgo
assert dgo['apiKey'] == '$OPENDESIGN_GO_API_KEY', dgo
assert 'dgo-test-model' in dgo['models'], dgo
assert dgo['models']['dgo-test-model']['contextWindow'] == 1000000, dgo
assert dgo['models']['dgo-test-model']['reasoningEfforts'] == ['high', 'max'], dgo
PY
rm -f -- "$dgo_cache"
printf 'PASS: cm dgo 使用缓存模型写入 BYOK providers.json 与 opendesign-go/ 前缀\n'

# manifest 记录 provider 后，不带快捷词的 --resume 仍应落在同一途径，
# 且旧 run 的模型（opendesign-go/ 前缀）不会被默认途径误用。
dgo_cm_run_id=$(printf '%s\n' "$dgo_cm_output" | sed -n 's/^  run: //p' | head -1)
[[ -n "$dgo_cm_run_id" ]] || fail 'cm dgo 未输出 run id'
assert_file_contains "$data/runs/$dgo_cm_run_id/manifest.env" 'provider=opendesign-go'
dgo_cm_resume_before=$(wc -l < "$call_log")
set +e
dgo_cm_resume_output=$(COMMANDCODE_GOAT_API_KEY=test-goat-key OPENDESIGN_GO_API_KEY=test-dgo-key \
    run_launcher cm "$fake_commandcode" --resume "$dgo_cm_run_id" --once 2>&1)
dgo_cm_resume_status=$?
set -e
(( dgo_cm_resume_status == 0 )) || fail "cm dgo --resume 失败：$dgo_cm_resume_output"
assert_contains "$dgo_cm_resume_output" 'provider: opendesign-go (BYOK)'
dgo_cm_resume_new=$(tail -n +$((dgo_cm_resume_before + 1)) "$call_log")
assert_contains "$dgo_cm_resume_new" '--model opendesign-go/dgo-test-model'
printf 'PASS: cm --resume 从 manifest 继承 provider，不再回落默认途径\n'

# ---- cpa（CLIProxyAPI）完整名途径与四系入口 ----
cpa_op_before=$(wc -l < "$call_log")
set +e
cpa_op_output=$(CLI_PROXY_API_KEY=test-cpa-key run_launcher op "$fake_opencode" cpa --once 2>&1)
cpa_op_status=$?
set -e
(( cpa_op_status == 0 )) || fail "op cpa 失败：$cpa_op_output"
cpa_op_new=$(tail -n +$((cpa_op_before + 1)) "$call_log")
assert_contains "$cpa_op_output" 'cli-proxy-api/deepseek-v4.1-flash（途径默认）'
assert_contains "$cpa_op_new" '"model":"cli-proxy-api/deepseek-v4.1-flash","variant":"max"'
cpa_op_config=$(printf '%s\n' "$cpa_op_new" | sed -n 's/^opencode-config: //p' | tail -1)
printf '%s' "$cpa_op_config" | python3 -c '
import json,sys
c=json.load(sys.stdin)
p=c["provider"]["cli-proxy-api"]
assert p["npm"]=="@ai-sdk/openai-compatible"
assert p["name"]=="CLIProxyAPI"
assert p["options"]["baseURL"]=="https://nat200.natappvip.cc/v1"
assert p["options"]["apiKey"]=="{env:CLI_PROXY_API_KEY}"
' || fail "op cpa 自定义 provider 配置不正确：$cpa_op_config"
printf 'PASS: op cpa 注入 OpenAI 兼容 provider 与 CLI_PROXY_API_KEY\n'

cpa_cl_before=$(wc -l < "$call_log")
set +e
cpa_cl_output=$(CLI_PROXY_API_KEY=test-cpa-key run_launcher cl "$fake_claude" cli-proxy-api --once 2>&1)
cpa_cl_status=$?
set -e
(( cpa_cl_status == 0 )) || fail "cl cpa 失败：$cpa_cl_output"
cpa_cl_new=$(tail -n +$((cpa_cl_before + 1)) "$call_log")
case "$cpa_cl_output" in
    *'bridge:'*) fail 'cl cpa 应直连 CLIProxyAPI /v1/messages，不应启动协议桥' ;;
esac
assert_contains "$cpa_cl_new" 'ANTHROPIC_BASE_URL=https://nat200.natappvip.cc'
assert_contains "$cpa_cl_new" 'ANTHROPIC_MODEL=deepseek-v4.1-flash[1m]'
assert_contains "$cpa_cl_new" 'ANTHROPIC_AUTH_TOKEN=test-cpa-key'
assert_contains "$cpa_cl_new" 'CLAUDE_CODE_EFFORT_LEVEL=max'
cpa_cl_settings=$(printf '%s\n' "$cpa_cl_new" | sed -n 's/^claude-settings: //p' | tail -1)
assert_contains "$cpa_cl_settings" '"ANTHROPIC_BASE_URL":"https://nat200.natappvip.cc"'
assert_contains "$cpa_cl_settings" '"ANTHROPIC_AUTH_TOKEN":"test-cpa-key"'
printf 'PASS: cl cpa 直连 CLIProxyAPI Anthropic 根与 CLI_PROXY_API_KEY\n'

cpa_co_before=$(wc -l < "$call_log")
set +e
cpa_co_output=$(CLI_PROXY_API_KEY=test-cpa-key run_launcher co "$fake_codex" cpa --once 2>&1)
cpa_co_status=$?
set -e
(( cpa_co_status == 0 )) || fail "co cpa 失败：$cpa_co_output"
cpa_co_new=$(tail -n +$((cpa_co_before + 1)) "$call_log")
case "$cpa_co_output" in
    *'bridge:'*) fail 'co cpa 应直连 CLIProxyAPI /v1/responses，不应启动协议桥' ;;
esac
assert_contains "$cpa_co_output" 'provider: cli-proxy-api | tier=standard'
assert_contains "$cpa_co_new" 'model_provider="cli-proxy-api"'
assert_contains "$cpa_co_new" 'model_providers.cli-proxy-api.base_url="https://nat200.natappvip.cc/v1"'
assert_contains "$cpa_co_new" 'model_providers.cli-proxy-api.env_key="CLI_PROXY_API_KEY"'
assert_contains "$cpa_co_new" 'model_providers.cli-proxy-api.wire_api="responses"'
assert_contains "$cpa_co_new" 'model_reasoning_effort="max"'
printf 'PASS: co cpa 直连 CLIProxyAPI Responses 端点与 CLI_PROXY_API_KEY\n'

cpa_cache="$data/cache/provider-models/cli-proxy-api.json"
mkdir -p "$(dirname -- "$cpa_cache")"
cat > "$cpa_cache" <<'JSON'
{
  "schema": "agent-model-catalog/v1",
  "provider": "cli-proxy-api",
  "updated_at": 0,
  "sources": ["test"],
  "models": {
    "deepseek-v4.1-flash": {
      "id": "deepseek-v4.1-flash",
      "context_window": 1000000,
      "supported_strengths": ["high", "max"]
    }
  }
}
JSON
cpa_cm_before=$(wc -l < "$call_log")
set +e
cpa_cm_output=$(CLI_PROXY_API_KEY=test-cpa-key \
    run_launcher cm "$fake_commandcode" cpa --model deepseek-v4.1-flash --once 2>&1)
cpa_cm_status=$?
set -e
(( cpa_cm_status == 0 )) || fail "cm cpa 失败：$cpa_cm_output"
cpa_cm_new=$(tail -n +$((cpa_cm_before + 1)) "$call_log")
assert_contains "$cpa_cm_output" 'Command Code: cli-proxy-api/deepseek-v4.1-flash'
assert_contains "$cpa_cm_output" 'provider: cli-proxy-api (BYOK)'
assert_contains "$cpa_cm_new" '--model cli-proxy-api/deepseek-v4.1-flash --effort max'
python3 - "$commandcode_home/.commandcode/providers.json" <<'PY' || fail 'cm cpa 未写入正确的 BYOK provider'
import json
import sys

with open(sys.argv[1], encoding='utf-8') as handle:
    providers = json.load(handle)['provider']
cpa = providers['cli-proxy-api']
assert cpa['baseURL'] == 'https://nat200.natappvip.cc/v1', cpa
assert cpa['apiKey'] == '$CLI_PROXY_API_KEY', cpa
assert 'deepseek-v4.1-flash' in cpa['models'], cpa
assert cpa['models']['deepseek-v4.1-flash']['contextWindow'] == 1000000, cpa
assert cpa['models']['deepseek-v4.1-flash']['reasoningEfforts'] == ['high', 'max'], cpa
PY
rm -f -- "$cpa_cache"
printf 'PASS: cm cpa 使用缓存模型写入 BYOK providers.json 与 cli-proxy-api/ 前缀\n'

cpa_free_before=$(wc -l < "$call_log")
set +e
cpa_free_output=$(CLI_PROXY_API_KEY=test-cpa-key \
    run_launcher cl "$fake_claude" cpa deepseek-v4.1-flash-free --once 2>&1)
cpa_free_status=$?
set -e
(( cpa_free_status == 0 )) || fail "cl cpa deepseek-v4.1-flash-free 失败：$cpa_free_output"
cpa_free_new=$(tail -n +$((cpa_free_before + 1)) "$call_log")
case "$cpa_free_output" in
    *'未精确匹配'*) fail 'cl cpa deepseek-v4.1-flash-free 不应走模糊回退' ;;
esac
assert_contains "$cpa_free_new" 'ANTHROPIC_MODEL=deepseek-v4.1-flash-free'
printf 'PASS: cl cpa 精确匹配 OpenCode Zen 免费模型 deepseek-v4.1-flash-free\n'

# ---- zen（opencode-zen）：key 缺失回退到 cgo 的 OPENCODE_GO_API_KEY ----
zen_op_before=$(wc -l < "$call_log")
set +e
zen_op_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher op "$fake_opencode" zen --once 2>&1)
zen_op_status=$?
set -e
(( zen_op_status == 0 )) || fail "op zen 失败：$zen_op_output"
zen_op_new=$(tail -n +$((zen_op_before + 1)) "$call_log")
assert_contains "$zen_op_output" 'opencode/deepseek-v4.1-flash-free（途径默认）'
assert_contains "$zen_op_new" '"model":"opencode/deepseek-v4.1-flash-free","variant":"max"'
zen_op_config=$(printf '%s\n' "$zen_op_new" | sed -n 's/^opencode-config: //p' | tail -1)
printf '%s' "$zen_op_config" | python3 -c '
import json,sys
c=json.load(sys.stdin)
p=c["provider"]["opencode"]
assert p["options"]["apiKey"]=="{env:OPENCODE_ZEN_API_KEY}"
' || fail "op zen 未通过回退 key 注入 opencode provider：$zen_op_config"
printf 'PASS: op zen 注入 opencode provider 并用回退 key\n'

zen_cl_before=$(wc -l < "$call_log")
set +e
zen_cl_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" zen --once 2>&1)
zen_cl_status=$?
set -e
(( zen_cl_status == 0 )) || fail "cl zen 失败：$zen_cl_output"
zen_cl_new=$(tail -n +$((zen_cl_before + 1)) "$call_log")
case "$zen_cl_output" in
    *'bridge:'*) fail 'cl zen 应直连 Zen /v1/messages，不应启动协议桥' ;;
esac
assert_contains "$zen_cl_new" 'ANTHROPIC_BASE_URL=https://opencode.ai/zen'
assert_contains "$zen_cl_new" 'ANTHROPIC_MODEL=deepseek-v4.1-flash-free'
assert_contains "$zen_cl_new" 'ANTHROPIC_API_KEY=test-go-key'
assert_contains "$zen_cl_new" 'printenv OPENCODE_ZEN_API_KEY'
printf 'PASS: cl zen 直连 Anthropic 根并回退 cgo key\n'

zen_cl2_before=$(wc -l < "$call_log")
set +e
zen_cl2_output=$(OPENCODE_GO_API_KEY=go-key OPENCODE_ZEN_API_KEY=zen-key \
    run_launcher cl "$fake_claude" zen --once 2>&1)
zen_cl2_status=$?
set -e
(( zen_cl2_status == 0 )) || fail "cl zen 独立 key 失败：$zen_cl2_output"
zen_cl2_new=$(tail -n +$((zen_cl2_before + 1)) "$call_log")
assert_contains "$zen_cl2_new" 'ANTHROPIC_API_KEY=zen-key'
printf 'PASS: cl zen 优先使用独立的 OPENCODE_ZEN_API_KEY\n'

zen_co_before=$(wc -l < "$call_log")
set +e
zen_co_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" zen --once 2>&1)
zen_co_status=$?
set -e
(( zen_co_status == 0 )) || fail "co zen 失败：$zen_co_output"
zen_co_new=$(tail -n +$((zen_co_before + 1)) "$call_log")
case "$zen_co_output" in
    *'bridge:'*) fail 'co zen 应直连 Zen /v1/responses，不应启动协议桥' ;;
esac
assert_contains "$zen_co_output" 'provider: opencode-zen | tier=standard'
assert_contains "$zen_co_new" 'model_provider="opencode-zen"'
assert_contains "$zen_co_new" 'model_providers.opencode-zen.base_url="https://opencode.ai/zen/v1"'
assert_contains "$zen_co_new" 'model_providers.opencode-zen.env_key="OPENCODE_ZEN_API_KEY"'
assert_contains "$zen_co_new" 'model_providers.opencode-zen.wire_api="responses"'
assert_contains "$zen_co_new" 'codex-zen-key=test-go-key'
assert_contains "$zen_co_new" 'model_reasoning_effort="max"'
printf 'PASS: co zen 直连 Responses 并回退 cgo key\n'

zen_cache="$data/cache/provider-models/opencode-zen.json"
mkdir -p "$(dirname -- "$zen_cache")"
cat > "$zen_cache" <<'JSON'
{
  "schema": "agent-model-catalog/v1",
  "provider": "opencode-zen",
  "updated_at": 0,
  "sources": ["test"],
  "models": {
    "deepseek-v4.1-flash-free": {
      "id": "deepseek-v4.1-flash-free",
      "context_window": 200000,
      "supported_strengths": ["low", "high", "max"]
    }
  }
}
JSON
zen_cm_before=$(wc -l < "$call_log")
set +e
zen_cm_output=$(OPENCODE_GO_API_KEY=test-go-key \
    run_launcher cm "$fake_commandcode" zen --once 2>&1)
zen_cm_status=$?
set -e
(( zen_cm_status == 0 )) || fail "cm zen 失败：$zen_cm_output"
zen_cm_new=$(tail -n +$((zen_cm_before + 1)) "$call_log")
assert_contains "$zen_cm_output" 'Command Code: opencode-zen/deepseek-v4.1-flash-free'
assert_contains "$zen_cm_output" 'provider: opencode-zen (BYOK)'
assert_contains "$zen_cm_new" '--model opencode-zen/deepseek-v4.1-flash-free --effort max'
python3 - "$commandcode_home/.commandcode/providers.json" <<'PY' || fail 'cm zen 未写入正确的 BYOK provider'
import json
import sys

with open(sys.argv[1], encoding='utf-8') as handle:
    providers = json.load(handle)['provider']
zen = providers['opencode-zen']
assert zen['baseURL'] == 'https://opencode.ai/zen/v1', zen
assert zen['apiKey'] == '$OPENCODE_ZEN_API_KEY', zen
assert 'deepseek-v4.1-flash-free' in zen['models'], zen
assert zen['models']['deepseek-v4.1-flash-free']['contextWindow'] == 200000, zen
assert zen['models']['deepseek-v4.1-flash-free']['reasoningEfforts'] == ['low', 'high', 'max'], zen
PY
rm -f -- "$zen_cache"
printf 'PASS: cm zen 使用缓存模型写入 BYOK providers.json 与 opencode-zen/ 前缀\n'

go_key_precedence_output=$(OPENCODE_GO_API_KEY=go-first OPENCODE_API_KEY=api-third \
    run_launcher co "$fake_codex" go --once 2>&1)
assert_contains "$go_key_precedence_output" '值不一致，已按 GO>API 统一'
assert_file_contains "$call_log" 'codex-opencode-keys go=go-first api=go-first'
printf 'PASS: OPENCODE_GO_API_KEY 优先于兼容别名 OPENCODE_API_KEY\n'

bridge_co_before=$(call_count)
set +e
co_bridge_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" go deepseek-v4.1-flash --once 2>&1)
co_bridge_status=$?
set -e
(( co_bridge_status == 0 )) || fail "co go 协议桥失败：${co_bridge_output}"
assert_contains "$co_bridge_output" 'bridge: Responses -> chat_completions'
(( $(call_count) == bridge_co_before + 1 )) || fail 'co go 应调用一次 Codex 可执行文件'

# go 的 Claude 侧现无桥接模型：deepseek 走原生 /messages，不应启动协议桥
bridge_cl_before=$(call_count)
set +e
cl_bridge_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher cl "$fake_claude" go --once 2>&1)
cl_bridge_status=$?
set -e
(( cl_bridge_status == 0 )) || fail "cl go 失败：${cl_bridge_output}"
case "$cl_bridge_output" in
    *'bridge:'*) fail 'cl go 不应启动协议桥（deepseek 走原生 /messages）' ;;
esac
(( $(call_count) == bridge_cl_before + 1 )) || fail 'cl go 应调用一次 Claude 可执行文件'

printf 'PASS: co go 自动启用协议桥，cl go 保持原生直连\n'

# ---- Codex 模型元数据目录：内置目录之外的模型自动补齐（消除 metadata 告警） ----
catalog_path=$(printf '%s\n' "$switch_co_go_new" | sed -n 's/.*model_catalog_json="\([^"]*\)".*/\1/p' | head -1)
[[ -n "$catalog_path" ]] || fail "co go 应注入 model_catalog_json：$switch_co_go_new"
case "$catalog_path" in
    "$data/cache/"*) ;;
    *) fail "模型目录应缓存于 data/cache：$catalog_path" ;;
esac
[[ -f "$catalog_path" ]] || fail "模型目录文件不存在：$catalog_path"
python3 - "$catalog_path" <<'PY' || fail 'co go 注入的模型目录内容不正确'
import json
import sys

with open(sys.argv[1], encoding='utf-8') as handle:
    catalog = json.load(handle)
slugs = {m['slug']: m for m in catalog['models']}
assert 'gpt-6-astra' in slugs and 'gpt-5.4-mini' in slugs, '内置条目应保留'
entry = slugs['deepseek-v4.1-flash']
assert entry['display_name'] == 'DeepSeek V4.1 Flash', entry['display_name']
assert entry['context_window'] == 1000000, entry['context_window']
assert entry['auto_compact_token_limit'] == 900000, entry.get('auto_compact_token_limit')
assert {l['effort'] for l in entry['supported_reasoning_levels']} >= {'low', 'max', 'ultra'}, entry['supported_reasoning_levels']
PY
printf 'PASS: co 为内置目录外模型注入模型元数据目录（保留内置条目）\n'

builtin_before=$(wc -l < "$call_log")
set +e
builtin_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" go --model gpt-5.4-mini --once 2>&1)
builtin_status=$?
set -e
(( builtin_status == 0 )) || fail "co go 内置模型失败：$builtin_output"
builtin_new=$(tail -n +$((builtin_before + 1)) "$call_log")
case "$builtin_new" in
    *model_catalog_json*) fail '内置目录中的模型不应注入 model_catalog_json' ;;
esac
printf 'PASS: co go 内置模型（gpt-5.4-mini）不注入模型目录\n'

cache_files_before=$(find "$data/cache" -type f | wc -l)
go_reuse_before=$(wc -l < "$call_log")
set +e
go_reuse_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" go --once 2>&1)
go_reuse_status=$?
set -e
(( go_reuse_status == 0 )) || fail "co go 复用失败：$go_reuse_output"
go_reuse_new=$(tail -n +$((go_reuse_before + 1)) "$call_log")
assert_contains "$go_reuse_new" "model_catalog_json=\"$catalog_path\""
cache_files_after=$(find "$data/cache" -type f | wc -l)
(( cache_files_before == cache_files_after )) || fail "模型目录应复用缓存（${cache_files_before} -> ${cache_files_after}）"
printf 'PASS: co 模型目录按 codex 版本缓存复用\n'

badcat_before=$(wc -l < "$call_log")
set +e
badcat_output=$(FAKE_MODELS_BAD=1 FAKE_CODEX_VERSION_SUFFIX=-bad OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" go --once 2>&1)
badcat_status=$?
set -e
(( badcat_status == 0 )) || fail "模型目录生成失败时不应阻塞启动：$badcat_output"
assert_contains "$badcat_output" 'Codex 模型目录生成失败'
badcat_new=$(tail -n +$((badcat_before + 1)) "$call_log")
case "$badcat_new" in
    *model_catalog_json*) fail '目录生成失败时不应注入 model_catalog_json' ;;
esac
printf 'PASS: 模型目录生成失败时告警且不阻塞（保留 fallback 元数据）\n'

override_before=$(wc -l < "$call_log")
set +e
override_output=$(CODEX_MODEL_CATALOG=/tmp/custom-catalog.json OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" go --once 2>&1)
override_status=$?
set -e
(( override_status == 0 )) || fail "CODEX_MODEL_CATALOG 覆盖失败：$override_output"
override_new=$(tail -n +$((override_before + 1)) "$call_log")
assert_contains "$override_new" 'model_catalog_json="/tmp/custom-catalog.json"'
printf 'PASS: CODEX_MODEL_CATALOG 显式覆盖生效\n'

reject_before=$(wc -l < "$call_log")
set +e
reject_output=$(FAKE_MODELS_REJECT=1 OPENCODE_GO_API_KEY=test-go-key run_launcher co "$fake_codex" go --model deepseek-v4-pro --once 2>&1)
reject_status=$?
set -e
(( reject_status == 0 )) || fail "模型目录自检拒绝时不应阻塞启动：$reject_output"
assert_contains "$reject_output" 'Codex 无法加载模型目录'
reject_new=$(tail -n +$((reject_before + 1)) "$call_log")
case "$reject_new" in
    *model_catalog_json*) fail '自检拒绝时不应注入 model_catalog_json' ;;
esac
printf 'PASS: 模型目录自检拒绝时告警且不注入（保留 fallback 元数据）\n'

switch_explicit_before=$(wc -l < "$call_log")
set +e
switch_explicit_output=$(OPENCODE_GO_API_KEY=test-go-key run_launcher op "$fake_opencode" go --model opencode-go/glm-5.3-flash --once 2>&1)
switch_explicit_status=$?
set -e
(( switch_explicit_status == 0 )) || fail "op go --model 失败：$switch_explicit_output"
switch_explicit_new=$(tail -n +$((switch_explicit_before + 1)) "$call_log")
assert_contains "$switch_explicit_new" '"model":"opencode-go/glm-5.3-flash"'
printf 'PASS: 快捷词与 --model 共存时显式模型优先\n'

# ---- 在线/本地模型目录：不完整模型名、模型强度顺延、[1m] 后缀与失败回退 ----
modelbin="$test_root/modelbin"
mkdir -p "$modelbin"
ln -sf "$script_dir/agent-runtime.sh" "$modelbin/agent-runtime.sh"
ln -sf "$script_dir/agent-model-catalog.py" "$modelbin/agent-model-catalog.py"
ln -sf "$script_dir/agent-protocol-bridge.py" "$modelbin/agent-protocol-bridge.py"
ln -sf "$script_dir/agent-prompt.txt" "$modelbin/agent-prompt.txt"
cp -- "$script_dir/agent-config.json" "$modelbin/agent-config.json"
model_list_file="$test_root/models.json"
model_metadata_file="$test_root/metadata.json"
printf '%s\n' '{"data":[{"id":"deepseek-v4-pro"},{"id":"glm-5.3-flash"},{"id":"dynamic-gpt"}]}' > "$model_list_file"
printf '%s\n' '{"opencode-go":{"models":{"deepseek-v4-pro":{"reasoning_options":[{"type":"effort","values":["high","max"]}]},"glm-5.3-flash":{"reasoning_options":[{"type":"effort","values":["low","high","max"]}]}}},"deepseek":{"models":{"deepseek-v4-pro":{"reasoning_options":[{"type":"effort","values":["high","max"]}]}}}}' > "$model_metadata_file"
cat > "$modelbin/agent-custom.json" <<EOF
{
  "model_discovery": {
    "enabled": true,
    "cache_ttl_seconds": 21600,
    "metadata_url": "file://$model_metadata_file"
  },
  "providers": {
    "opencode-go": {
      "models_url": "file://$model_list_file",
      "models_auth": "none",
      "models_metadata_provider": "opencode-go",
      "default_models": { "codex": "deepseek-v4-pro", "opencode": "opencode-go/deepseek-v4-pro" },
      "default_strengths": { "codex": "max", "opencode": "max" }
    },
    "deepseek-pay": {
      "models_url": "file://$test_root/missing-models.json",
      "models_auth": "none",
      "models_metadata_provider": "deepseek",
      "default_models": { "claude": "deepseek-pro[1m]" },
      "default_strengths": { "claude": "max" }
    }
  },
  "agents": {
    "claude": { "provider": "opencode-go", "model": "deepseek-v4-pro", "strength": "max" },
    "opencode": { "provider": "opencode-go", "model": "opencode-go/deepseek-v4-pro", "strength": "max" },
    "codex": { "provider": "opencode-go", "model": "deepseek-v4-pro", "strength": "max" }
  }
}
EOF

discovery_data="$test_root/discovery-data"
set +e
discovery_co_output=$(AGENT_TEST_SCRIPT_DIR="$modelbin" AGENT_TEST_DATA_DIR="$discovery_data" \
    AGENT_MODEL_DISCOVERY=1 run_launcher co "$fake_codex" go deepseek-pro ultra --once 2>&1)
discovery_co_status=$?
set -e
(( discovery_co_status == 0 )) || fail "在线模型目录 co 切换失败：$discovery_co_output"
assert_contains "$discovery_co_output" "模型 'deepseek-pro' 未精确匹配"
assert_contains "$discovery_co_output" "不支持强度 'ultra'，已顺延为 'max'"
assert_contains "$discovery_co_output" 'Codex: deepseek-v4-pro（override）（模型匹配） | reasoning=max'
[[ -s "$discovery_data/cache/provider-models/opencode-go.json" ]] || fail 'opencode-go 模型目录缓存未生成'

set +e
discovery_bridge_output=$(AGENT_TEST_SCRIPT_DIR="$modelbin" AGENT_TEST_DATA_DIR="$discovery_data" \
    AGENT_MODEL_DISCOVERY=1 run_launcher co "$fake_codex" go deepseek-v4-pro max --once 2>&1)
discovery_bridge_status=$?
set -e
(( discovery_bridge_status == 0 )) || fail "co go 协议桥失败：$discovery_bridge_output"
assert_contains "$discovery_bridge_output" 'Codex: deepseek-v4-pro（override） | reasoning=max'
assert_contains "$discovery_bridge_output" 'bridge: Responses -> chat_completions'

discovery_cl_before=$(wc -l < "$call_log")
set +e
discovery_cl_output=$(AGENT_TEST_SCRIPT_DIR="$modelbin" AGENT_TEST_DATA_DIR="$discovery_data" \
    AGENT_MODEL_DISCOVERY=1 run_launcher cl "$fake_claude" pay 'deepseek-pro[1m]' --once 2>&1)
discovery_cl_status=$?
set -e
(( discovery_cl_status == 0 )) || fail "模型目录回退与 [1m] 后缀失败：$discovery_cl_output"
assert_contains "$discovery_cl_output" 'Claude Code: deepseek-v4-pro[1m]（override）（模型匹配）'
discovery_cl_new=$(tail -n +$((discovery_cl_before + 1)) "$call_log")
assert_contains "$discovery_cl_new" 'CLAUDE_CODE_EFFORT_LEVEL=max'

set +e
discovery_op_output=$(AGENT_TEST_SCRIPT_DIR="$modelbin" AGENT_TEST_DATA_DIR="$discovery_data" \
    AGENT_MODEL_DISCOVERY=1 OPENCODE_GO_API_KEY=test-go-key run_launcher op "$fake_opencode" go dynamic-gpt --once 2>&1)
discovery_op_status=$?
set -e
(( discovery_op_status == 0 )) || fail "动态 go 模型注入失败：$discovery_op_output"
assert_file_contains "$call_log" '"model":"opencode-go/dynamic-gpt"'
assert_file_contains "$call_log" '"dynamic-gpt":{}'
printf 'PASS: 模型目录在线刷新、元数据回退、不完整模型名、[1m] 后缀与强度顺延\n'

# ---- 状态栏渲染：agent-statusline.sh 按通用 segments 渲染官方字段 ----
statusline_output=$(printf '%s' '{"model":{"display_name":"Test Model"},"effort":{"level":"max"},"workspace":{"current_dir":"/tmp"},"session_id":"abcdef1234567890","cost":{"total_cost_usd":0.5},"context_window":{"total_input_tokens":150000,"context_window_size":1000000,"used_percentage":15},"fast_mode":true,"rate_limits":{"seven_day":{"used_percentage":42.5}}}' | \
    AGENT_STATUSLINE_SEGMENTS='["model-with-reasoning","current-dir","thread-id","estimated-thread-cost","context-used","context-window-size","weekly-limit","fast-mode","task-progress"]' \
    AGENT_STATUSLINE_USE_COLORS=false AGENT_PERMISSION_MODE=auto bash "$script_dir/agent-statusline.sh")
assert_contains "$statusline_output" 'Test Model (max)'
assert_contains "$statusline_output" '/tmp'
assert_contains "$statusline_output" 'ctx 15% 150k/1000k'
# 上下文窗口容量独立成段：1M 窗口渲染为 1M 而非 1000k
assert_contains "$statusline_output" 'ctx-max 1M'
assert_contains "$statusline_output" '7d 42%'
assert_contains "$statusline_output" 'fast'
assert_contains "$statusline_output" '$0.5'
assert_contains "$statusline_output" 'abcdef12'
case "$statusline_output" in
    *'task-progress'*) fail '无数据段不应渲染' ;;
    *$'\033'*) fail 'use_colors=false 时不应输出 ANSI 转义' ;;
esac
printf 'PASS: agent-statusline.sh 按通用 segments 渲染官方字段且无数据段自动省略\n'

# ---- 旧 key 环境变量名回退 ----
legacy_before=$(wc -l < "$call_log")
set +e
legacy_output=$(cd "$repo/nested" && env -u DEEPSEEK_PAY_API_KEY \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    CLAUDE_BIN="$fake_claude" DEEPSEEK_API_KEY=legacy-key-xyz \
    "$test_root/cl" pay --once 2>&1)
legacy_status=$?
set -e
(( legacy_status == 0 )) || fail "旧 key 回退 cl 失败：$legacy_output"
assert_contains "$legacy_output" '回退使用旧变量 DEEPSEEK_API_KEY'
legacy_new=$(tail -n +$((legacy_before + 1)) "$call_log")
assert_contains "$legacy_new" 'ANTHROPIC_AUTH_TOKEN=legacy-key-xyz'
printf 'PASS: 旧 key 环境变量名自动回退（cl pay 显式走 deepseek-pay）\n'

# ---- 缺 key 时横幅提示与空 token 覆盖（避免用户级 settings 旧 token 混淆 401） ----
missing_cl_before=$(wc -l < "$call_log")
set +e
missing_cl_output=$(cd "$repo/nested" && env -u OPENCODE_GO_API_KEY -u DEEPSEEK_PAY_API_KEY \
    -u DEEPSEEK_API_KEY \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    CLAUDE_BIN="$fake_claude" "$test_root/cl" go --once 2>&1)
missing_cl_status=$?
set -e
(( missing_cl_status == 0 )) || fail "缺 key cl go 失败：$missing_cl_output"
assert_contains "$missing_cl_output" 'auth: OPENCODE_GO_API_KEY 未设置'
missing_cl_new=$(tail -n +$((missing_cl_before + 1)) "$call_log")
assert_contains "$missing_cl_new" '"ANTHROPIC_AUTH_TOKEN":""'
printf 'PASS: 缺 key 时横幅提示且 settings 显式空 token\n'

missing_co_before=$(wc -l < "$call_log")
set +e
missing_co_output=$(cd "$repo/nested" && env -u OPENCODE_GO_API_KEY -u OPENCODE_API_KEY \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    CODEX_BIN="$fake_codex" "$test_root/co" go --once 2>&1)
missing_co_status=$?
set -e
(( missing_co_status == 0 )) || fail "缺 key co 失败：$missing_co_output"
assert_contains "$missing_co_output" 'auth: OPENCODE_GO_API_KEY 未设置'
printf 'PASS: co 缺 key 横幅提示\n'

bad_dir="$test_root/badbin"
mkdir -p "$bad_dir"
printf '{ not json\n' > "$bad_dir/agent-config.json"
printf '{}\n' > "$bad_dir/agent-custom.json"
ln -sf "$script_dir/agent-runtime.sh" "$bad_dir/agent-runtime.sh"
ln -sf "$script_dir/agent-model-catalog.py" "$bad_dir/agent-model-catalog.py"
ln -sf "$script_dir/agent-prompt.txt" "$bad_dir/agent-prompt.txt"
set +e
bad_output=$(AGENT_TEST_SCRIPT_DIR="$bad_dir" run_launcher cl "$fake_claude" --once 2>&1)
bad_status=$?
set -e
(( bad_status != 0 )) || fail '损坏的 agent-config.json 应报错退出'
assert_contains "$bad_output" '解析配置失败'
printf 'PASS: 损坏配置明确报错\n'

# ---- secure 变体（cls/ops/cos）：secure_binary 缺失时从 PATH 完整复制 ----
secure_home="$test_root/secure-home"
secure_src_dir="$test_root/secure-src"
mkdir -p "$secure_home" "$secure_src_dir"
# 与 agent-custom.json.refer 的 agents.{claude,opencode,codex}.secure_binary 默认值保持一致
# （升级 vscode-server 导致默认路径变化时需同步更新，同时防止模板被误改）
secure_rel=".vscode-server./cli/servers/Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713/server/node/Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713/server/out/debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713/result_debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713"
secure_cos="$secure_home/$secure_rel/output_result_debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d711"
secure_cls="$secure_home/$secure_rel/output_result_debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d712"
secure_ops="$secure_home/$secure_rel/output_result_debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713"

# PATH 中的可执行源（名字与 command -v 查找名一致，调用后转发给对应 fake）
for pair in "codex:$fake_codex" "claude:$fake_claude" "opencode:$fake_opencode"; do
    secure_name="${pair%%:*}"
    secure_fake="${pair##*:}"
    cat > "$secure_src_dir/$secure_name" <<EOF
#!/usr/bin/env bash
printf '%s\t%s\n' "\$0" "\$*" >> "\$FAKE_CALL_LOG"
exec "$secure_fake" "\$@"
EOF
    chmod 0755 "$secure_src_dir/$secure_name"
done

ln -sf "$launcher" "$test_root/cos"
cos_secure_before=$(wc -l < "$call_log")
set +e
cos_secure_output=$(cd "$repo/nested" && env -u CODEX_BIN \
    HOME="$secure_home" PATH="$secure_src_dir:$PATH" \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    OPENCODE_GO_API_KEY=test-go-key \
    "$test_root/cos" --once 2>&1)
cos_secure_status=$?
set -e
(( cos_secure_status == 0 )) || fail "cos secure_binary 用例失败：$cos_secure_output"
assert_contains "$cos_secure_output" '完整复制'
[[ -f "$secure_cos" && -x "$secure_cos" && ! -L "$secure_cos" ]] || fail "cos secure_binary 未生成或不是普通文件：$secure_cos"
cmp -s "$secure_src_dir/codex" "$secure_cos" || fail 'cos secure_binary 复制内容与源不一致'
cos_secure_exec=$(sed -n "$((cos_secure_before + 1))p" "$call_log")
assert_contains "$cos_secure_exec" "$secure_cos"

set +e
cos_secure_again=$(cd "$repo/nested" && env -u CODEX_BIN \
    HOME="$secure_home" PATH="$secure_src_dir:$PATH" \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    OPENCODE_GO_API_KEY=test-go-key \
    "$test_root/cos" --once 2>&1)
cos_secure_again_status=$?
set -e
(( cos_secure_again_status == 0 )) || fail "cos 二次运行失败：$cos_secure_again"
case "$cos_secure_again" in
    *'完整复制'*) fail 'secure_binary 已存在时不应重复复制' ;;
esac

ln -sf "$launcher" "$test_root/cls"
cls_secure_before=$(wc -l < "$call_log")
set +e
cls_secure_output=$(cd "$repo/nested" && env -u CLAUDE_BIN \
    HOME="$secure_home" PATH="$secure_src_dir:$PATH" \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    "$test_root/cls" --once 2>&1)
cls_secure_status=$?
set -e
(( cls_secure_status == 0 )) || fail "cls secure_binary 用例失败：$cls_secure_output"
assert_contains "$cls_secure_output" '完整复制'
[[ -f "$secure_cls" && -x "$secure_cls" && ! -L "$secure_cls" ]] || fail "cls secure_binary 未生成或不是普通文件：$secure_cls"
cmp -s "$secure_src_dir/claude" "$secure_cls" || fail 'cls secure_binary 复制内容与源不一致'
cls_secure_exec=$(sed -n "$((cls_secure_before + 1))p" "$call_log")
assert_contains "$cls_secure_exec" "$secure_cls"

ln -sf "$launcher" "$test_root/ops"
ops_secure_before=$(wc -l < "$call_log")
set +e
ops_secure_output=$(cd "$repo/nested" && env -u OPENCODE_BIN \
    HOME="$secure_home" PATH="$secure_src_dir:$PATH" \
    AGENT_DATA_DIR="$data" AGENT_SCRIPT_DIR="$script_dir" FAKE_CALL_LOG="$call_log" \
    DEEPSEEK_PAY_API_KEY=test-deepseek-key \
    "$test_root/ops" --once 2>&1)
ops_secure_status=$?
set -e
(( ops_secure_status == 0 )) || fail "ops secure_binary 用例失败：$ops_secure_output"
assert_contains "$ops_secure_output" '完整复制'
[[ -f "$secure_ops" && -x "$secure_ops" && ! -L "$secure_ops" ]] || fail "ops secure_binary 未生成或不是普通文件：$secure_ops"
cmp -s "$secure_src_dir/opencode" "$secure_ops" || fail 'ops secure_binary 复制内容与源不一致'
ops_secure_exec=$(sed -n "$((ops_secure_before + 1))p" "$call_log")
assert_contains "$ops_secure_exec" "$secure_ops"
printf 'PASS: secure 变体（cls/ops/cos）缺失时从 PATH 完整复制 secure_binary\n'

# =====================================================================
# 多场景部署：仓库部署在 ${HOME}/configure 之外
# （服务器共享部署、多用户共用、容器/CI 内 HOME 不可写或未设置）
# =====================================================================
deploy_home="$test_root/deploy-home"
deploy_root="$test_root/deploy/configure"
mkdir -p "$deploy_home" "$deploy_root/skills"
cp -a "$script_dir/." "$deploy_root/bin/"
deploy_call_log="$test_root/deploy-calls.log"
: > "$deploy_call_log"

run_deploy() { # launcher 名 + 额外 env 赋值（HOME 由调用方给）
    local name="$1"
    shift
    (cd "$repo/nested" && env -u AGENT_DATA_DIR -u CONFIGURE_AGENT_DATA_DIR \
        -u AGENT_SCRIPT_DIR -u AGENT_CONFIGURE_ROOT "$@" \
        FAKE_CALL_LOG="$deploy_call_log" CODEX_BIN="$fake_codex" \
        DEEPSEEK_API_KEY= \
        "$deploy_root/bin/$name" --once 2>&1)
}

latest_manifest() { # 数据根下是否存在 run manifest
    find "$1/runs" -mindepth 2 -maxdepth 2 -name manifest.env -print -quit 2>/dev/null
}

# --- 部署自洽：配置根与数据根都跟随部署位置，不写回 ${HOME}/configure ---
set +e
deploy_out=$(run_deploy co HOME="$deploy_home")
deploy_rc=$?
set -e
(( deploy_rc == 0 )) || fail "部署在 \${HOME}/configure 之外时启动失败（rc=$deploy_rc）：$deploy_out"
assert_contains "$deploy_out" "agent config: ${deploy_root}/{skills,tools,hooks,plugins}"
assert_file_contains "$deploy_call_log" "${deploy_root}/skills"
if { command -v rg >/dev/null 2>&1 && rg -Fq '${CONFIGURE_ROOT}' "$deploy_call_log"; } ||
   { ! command -v rg >/dev/null 2>&1 && grep -Fq '${CONFIGURE_ROOT}' "$deploy_call_log"; }; then
    fail 'prompt 中 ${CONFIGURE_ROOT} 占位符未被替换'
fi
[[ -n "$(latest_manifest "$deploy_root/data")" ]] \
    || fail "数据未写入部署内 data 目录：$deploy_root/data"
[[ ! -d "$deploy_home/configure/data" ]] \
    || fail "数据不应写回 \${HOME}/configure/data：$deploy_home/configure/data"
printf 'PASS: 部署在 ${HOME}/configure 之外时配置根与数据根跟随部署位置\n'

# --- 跨目录软链接调用：cl 链到 PATH 中其他目录，仍解析到真实部署 ---
mkdir -p "$test_root/pathtools"
ln -sf "$deploy_root/bin/agent.sh" "$test_root/pathtools/cl"
set +e
shim_out=$(cd "$repo/nested" && env -u AGENT_DATA_DIR -u AGENT_SCRIPT_DIR -u AGENT_CONFIGURE_ROOT \
    HOME="$deploy_home" FAKE_CALL_LOG="$deploy_call_log" CLAUDE_BIN="$fake_claude" \
    DEEPSEEK_PAY_API_KEY=test-deepseek-key DEEPSEEK_API_KEY= \
    "$test_root/pathtools/cl" --once 2>&1)
shim_rc=$?
set -e
(( shim_rc == 0 )) || fail "跨目录软链接调用失败（rc=$shim_rc）：$shim_out"
# --settings 里的 statusLine 路径由 _PATH 拼出：指向真实部署即证明软链接已解析到 agent.sh 所在目录
assert_file_contains "$deploy_call_log" "${deploy_root}/bin/agent-statusline.sh"
printf 'PASS: 跨目录软链接调用解析到真实部署（agent-runtime/config/prompt 可寻）\n'

# --- HOME 未设置：按部署位置解析，不产生 /configure 之类的根路径 ---
set +e
nohome_out=$(cd "$repo/nested" && env -u HOME -u AGENT_DATA_DIR -u AGENT_SCRIPT_DIR \
    -u AGENT_CONFIGURE_ROOT FAKE_CALL_LOG="$deploy_call_log" CODEX_BIN="$fake_codex" \
    DEEPSEEK_API_KEY= \
    "$deploy_root/bin/co" --once 2>&1)
nohome_rc=$?
set -e
(( nohome_rc == 0 )) || fail "HOME 未设置时启动失败（rc=$nohome_rc）：$nohome_out"
assert_contains "$nohome_out" "agent config: ${deploy_root}/{skills,tools,hooks,plugins}"
printf 'PASS: HOME 未设置（cron/容器/服务账号）时按部署位置解析\n'

# --- AGENT_CONFIGURE_ROOT 显式覆盖：配置根与数据根一并跟随 ---
custom_root="$test_root/custom-root"
mkdir -p "$custom_root/skills"
set +e
override_out=$(run_deploy co HOME="$deploy_home" AGENT_CONFIGURE_ROOT="$custom_root")
override_rc=$?
set -e
(( override_rc == 0 )) || fail "AGENT_CONFIGURE_ROOT 覆盖失败（rc=$override_rc）：$override_out"
assert_contains "$override_out" "agent config: ${custom_root}/{skills,tools,hooks,plugins}"
[[ -n "$(latest_manifest "$custom_root/data")" ]] \
    || fail "数据根应随配置根走：$custom_root/data"
printf 'PASS: AGENT_CONFIGURE_ROOT 显式覆盖配置根与数据根\n'

# --- CONFIGURE_AGENT_DATA_DIR 旧变量名仍生效（向后兼容） ---
legacy_data="$test_root/legacy-data"
set +e
legacy_out=$(run_deploy co HOME="$deploy_home" CONFIGURE_AGENT_DATA_DIR="$legacy_data")
legacy_rc=$?
set -e
(( legacy_rc == 0 )) || fail "CONFIGURE_AGENT_DATA_DIR 兼容失败（rc=$legacy_rc）：$legacy_out"
[[ -n "$(latest_manifest "$legacy_data")" ]] \
    || fail "CONFIGURE_AGENT_DATA_DIR 应被采用：$legacy_data"
printf 'PASS: CONFIGURE_AGENT_DATA_DIR 旧变量名仍生效\n'

# --- agent-status.sh 与 agent.sh 用同一数据根（否则查不到刚产生的 run） ---
set +e
status_out=$(env -u AGENT_DATA_DIR -u AGENT_SCRIPT_DIR -u AGENT_CONFIGURE_ROOT \
    HOME="$deploy_home" "$deploy_root/bin/agent-status.sh" --all 2>&1)
status_rc=$?
set -e
(( status_rc == 0 )) || fail "agent-status.sh 在部署场景下失败：$status_out"
assert_contains "$status_out" 'run='
assert_contains "$status_out" "$deploy_root/data"
[[ "$status_out" != *'未找到运行记录'* ]] || fail "agent-status.sh 未找到部署内的 run：$status_out"
printf 'PASS: agent-status.sh 与 agent.sh 数据根一致（只读查询不建目录）\n'

# --- 部署内 data 不可用时回退 ${HOME}/configure/data（共享只读部署） ---
# 用独立部署副本，避免触碰上一段已建立的数据目录
deploy2_root="$test_root/deploy2/configure"
mkdir -p "$deploy2_root/skills"
cp -a "$script_dir/." "$deploy2_root/bin/"
: > "$deploy2_root/data"         # 普通文件占位，等价于该位置不可写/被占用
mkdir -p "$deploy_home/configure/data"
set +e
fallback_out=$(cd "$repo/nested" && env -u AGENT_DATA_DIR -u AGENT_SCRIPT_DIR \
    -u AGENT_CONFIGURE_ROOT HOME="$deploy_home" FAKE_CALL_LOG="$deploy_call_log" \
    CODEX_BIN="$fake_codex" DEEPSEEK_API_KEY= \
    "$deploy2_root/bin/co" --once 2>&1)
fallback_rc=$?
set -e
(( fallback_rc == 0 )) || fail "数据根回退失败（rc=$fallback_rc）：$fallback_out"
[[ -n "$(latest_manifest "$deploy_home/configure/data")" ]] \
    || fail "部署内 data 不可用时应回退 \${HOME}/configure/data"
[[ -f "$deploy2_root/data" ]] || fail "占位文件被误删：$deploy2_root/data"
printf 'PASS: 部署内 data 不可用时回退 ${HOME}/configure/data（占位文件未被破坏）\n'

# =====================================================================
# 环境里没有 agent 可执行文件时自动安装
# （新机器、非 root 服务器、只读共享部署首次使用）
# =====================================================================
# 受限 PATH：真实 PATH 去掉所有含 agent 可执行文件的目录。本机已装各系
# （~/.local/bin），不去掉就构造不出「环境里没有对应 agent 可执行文件」这个前置条件；
# 保留其余目录，使启动器所需的 python3/wc/tee 等工具仍可用。
make_min_path() {
    local out="" entry bin keep
    while IFS= read -r entry; do
        [[ -n "$entry" && -d "$entry" ]] || continue
        keep=1
        for bin in codex claude opencode; do
            if [[ -e "$entry/$bin" ]]; then
                keep=0
            fi
        done
        (( keep )) || continue
        out="${out:+${out}:}${entry}"
    done <<< "$(printf '%s' "$PATH" | tr ':' '\n')"
    printf '%s\n' "$out"
}

min_path="$(make_min_path)"
for missing in codex claude opencode; do
    if PATH="$min_path" command -v "$missing" >/dev/null 2>&1; then
        fail "受限 PATH 中不应存在 $missing（测试前置条件不成立）：$min_path"
    fi
done

# 安装脚本要装入的「名为 <agent>、转发到对应 fake」的可执行文件
ai_src_dir="$test_root/autinstall-src"
mkdir -p "$ai_src_dir"
for pair in "codex:$fake_codex" "claude:$fake_claude" "opencode:$fake_opencode"; do
    ai_name="${pair%%:*}"
    ai_fake="${pair##*:}"
    cat > "$ai_src_dir/$ai_name" <<EOF
#!/usr/bin/env bash
printf '%s\t%s\n' "\$0" "\$*" >> "\$FAKE_CALL_LOG"
exec "$ai_fake" "\$@"
EOF
    chmod 0755 "$ai_src_dir/$ai_name"
done

# 在部署内伪造 lib/_<组件>/install.sh：默认把二进制装入 \${HOME}/.local/bin
# （与各 agent 真实安装脚本的默认位置一致），并记录每次调用
make_install_sh() { # 部署根 agent 名 [退出码]
    local root="$1" agent="$2" rc="${3:-0}" sub=""
    case "$agent" in
        claude) sub="_claude-code";;
        opencode) sub="_open-code";;
        codex) sub="_codex";;
    esac
    mkdir -p "$root/lib/$sub"
    cat > "$root/lib/$sub/install.sh" <<EOF
#!/usr/bin/env bash
printf 'install:%s reentry=%s\n' "$agent" "\${AGENT_AUTO_INSTALL_DONE:-none}" >> "\${FAKE_INSTALL_LOG:-/dev/null}"
if (( $rc != 0 )); then
    printf 'simulated install failure\n' >&2
    exit $rc
fi
mkdir -p "\${HOME}/.local/bin"
cp -f "$ai_src_dir/$agent" "\${HOME}/.local/bin/$agent"
chmod 0755 "\${HOME}/.local/bin/$agent"
# 故意写 stdout：真实 install.sh 也把下载进度写 stdout，此处的输出若混入
# _prepare_secure_binary 的命令替换会污染 secure_binary 路径，需被用例覆盖
printf 'installed %s\n' "$agent"
EOF
    chmod 0755 "$root/lib/$sub/install.sh"
}

ai_home="$test_root/autinstall-home"
ai_root="$test_root/autinstall/configure"
mkdir -p "$ai_home" "$ai_root/skills"
cp -a "$script_dir/." "$ai_root/bin/"
ai_call_log="$test_root/autinstall-calls.log"
ai_install_log="$test_root/autinstall-install.log"

run_ai() { # 启动器名 + 额外 env 赋值
    local name="$1"
    shift
    : > "$ai_call_log"
    : > "$ai_install_log"
    (cd "$repo/nested" && env -i PATH="$min_path" HOME="$ai_home" \
        FAKE_CALL_LOG="$ai_call_log" FAKE_INSTALL_LOG="$ai_install_log" \
        DEEPSEEK_API_KEY= DEEPSEEK_PAY_API_KEY= OPENCODE_GO_API_KEY= OPENCODE_API_KEY= \
        "$@" "$ai_root/bin/$name" --once 2>&1)
}

install_calls() { # 安装脚本被调用次数
    local n=""
    n="$(grep -c '^install:' "$ai_install_log" 2>/dev/null || true)"
    printf '%s\n' "${n:-0}"
}

# --- 缺失 codex：自动运行部署内安装脚本后照常启动 ---
make_install_sh "$ai_root" codex
set +e
ai_out=$(run_ai co)
ai_rc=$?
set -e
(( ai_rc == 0 )) || fail "缺 codex 时自动安装后仍启动失败（rc=$ai_rc）：$ai_out"
assert_contains "$ai_out" "未找到 codex，自动运行安装脚本：${ai_root}/lib/_codex/install.sh"
assert_contains "$ai_out" 'codex 安装完成'
[[ -x "$ai_home/.local/bin/codex" ]] || fail "安装脚本未装入 \${HOME}/.local/bin/codex"
[[ "$(install_calls)" == 1 ]] || fail "安装脚本应恰好被调用一次，实际：$(install_calls)"
# 防重入标记已传给安装脚本（安装脚本自身再触发 agent 系列时不再递归安装）
assert_file_contains "$ai_install_log" 'reentry=1'
# 安装后的二进制确实被用于本次运行
grep -q -- "^${ai_home}/.local/bin/codex" "$ai_call_log" \
    || fail "自动安装的 codex 未被实际执行：$(cat "$ai_call_log")"
printf 'PASS: 缺 codex 时自动运行 lib/_codex/install.sh 并继续启动\n'

# --- 已装在 ${HOME}/.local/bin 但不在 PATH：直接前置 PATH，不重复安装 ---
: > "$ai_install_log"
set +e
ai_path_out=$(run_ai co)
ai_path_rc=$?
set -e
(( ai_path_rc == 0 )) || fail "已安装但不在 PATH 时启动失败（rc=$ai_path_rc）：$ai_path_out"
[[ "$(install_calls)" == 0 ]] || fail "已存在于 \${HOME}/.local/bin 时不应再装"
case "$ai_path_out" in
    *'自动运行安装脚本'*) fail "已安装却仍触发了安装：$ai_path_out" ;;
esac
printf 'PASS: 已装在 ${HOME}/.local/bin 但不在 PATH 时直接前置 PATH\n'

# --- 安装脚本失败：明确报错、只尝试一次、不静默回退 ---
rm -f "$ai_home/.local/bin/codex"
make_install_sh "$ai_root" codex 7
set +e
ai_fail_out=$(run_ai co)
ai_fail_rc=$?
set -e
(( ai_fail_rc == 127 )) || fail "安装失败后应沿用原有 127 报错，实际 rc=$ai_fail_rc：$ai_fail_out"
assert_contains "$ai_fail_out" 'ERROR: 自动安装失败（退出码 7）'
assert_contains "$ai_fail_out" '未找到 codex'
[[ "$(install_calls)" == 1 ]] || fail "安装失败不应重试，实际调用：$(install_calls)"
# 安装脚本自身的报错应原样透出给用户（而非被吞掉）
assert_contains "$ai_fail_out" 'simulated install failure'
printf 'PASS: 安装脚本失败时明确报错且只尝试一次\n'

# --- AGENT_AUTO_INSTALL=0：关闭自动安装，保持原有报错 ---
make_install_sh "$ai_root" codex
set +e
ai_off_out=$(run_ai co AGENT_AUTO_INSTALL=0)
ai_off_rc=$?
set -e
(( ai_off_rc == 127 )) || fail "关闭自动安装后应 rc=127，实际 rc=$ai_off_rc：$ai_off_out"
assert_contains "$ai_off_out" '已按 AGENT_AUTO_INSTALL=0 跳过自动安装'
[[ "$(install_calls)" == 0 ]] || fail "AGENT_AUTO_INSTALL=0 时不应运行安装脚本"
printf 'PASS: AGENT_AUTO_INSTALL=0 关闭自动安装\n'

# --- 部署内没有安装脚本：给出明确提示，不静默失败 ---
rm -rf "$ai_root/lib"
set +e
ai_noscript_out=$(run_ai co)
ai_noscript_rc=$?
set -e
(( ai_noscript_rc == 127 )) || fail "无安装脚本时应 rc=127，实际 rc=$ai_noscript_rc：$ai_noscript_out"
assert_contains "$ai_noscript_out" '部署内也没有安装脚本'
assert_contains "$ai_noscript_out" '未找到 codex'
printf 'PASS: 部署内无安装脚本时给出明确提示\n'

# --- 用户给的场景：cos 缺 secure_binary 且环境无 codex → 安装 → 生成 secure_binary → 启动 ---
make_install_sh "$ai_root" codex
ai_secure_home="$test_root/autinstall-secure-home"
rm -rf "$ai_secure_home"
mkdir -p "$ai_secure_home"
ai_secure_rel=".vscode-server./cli/servers/Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713/server/node/Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713/server/out/debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713/result_debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d713"
ai_secure_cos="$ai_secure_home/$ai_secure_rel/output_result_debug_Stable-4fe60c8b1cdac1c4c174f2fb180d0d758272d711"
: > "$ai_call_log"
: > "$ai_install_log"
set +e
ai_secure_out=$(cd "$repo/nested" && env -i PATH="$min_path" HOME="$ai_secure_home" \
    FAKE_CALL_LOG="$ai_call_log" FAKE_INSTALL_LOG="$ai_install_log" \
    DEEPSEEK_API_KEY= OPENCODE_GO_API_KEY=test-go-key \
    "$ai_root/bin/cos" --once 2>&1)
ai_secure_rc=$?
set -e
(( ai_secure_rc == 0 )) || fail "cos 自动安装后启动失败（rc=$ai_secure_rc）：$ai_secure_out"
assert_contains "$ai_secure_out" '未找到 codex，自动运行安装脚本'
assert_contains "$ai_secure_out" 'secure_binary 缺失，已从'
[[ -f "$ai_secure_cos" && -x "$ai_secure_cos" && ! -L "$ai_secure_cos" ]] \
    || fail "自动安装后未按 agent 系列要求生成 secure_binary：$ai_secure_cos"
assert_contains "$(head -1 "$ai_call_log")" "$ai_secure_cos"
printf 'PASS: cos 缺 secure_binary 且环境无 codex 时自动安装并生成 secure_binary\n'

# --- 模型别名：显式别名优先于模糊匹配，消除 deepseek-flash 歧义 ---
alias_cache="$test_root/alias-cache.json"
alias_resolve() {
    AGENT_MODEL_DISCOVERY=0 python3 "$script_dir/agent-model-catalog.py" \
        --config "$script_dir/agent-config.json" \
        --custom-config "$script_dir/agent-custom.json.refer" \
        --cache "$alias_cache" resolve \
        --provider "$1" --agent "$2" --model "$3" --strength max 2>/dev/null |
        sed -n 's/^RESOLVED_MODEL=//p' | tr -d "'" | head -1
}
# opencode-go 没有 deepseek-flash，别名必须落到 v4.1-flash 而不是模糊匹配的 v4-flash
alias_out=$(alias_resolve opencode-go opencode deepseek-flash)
[[ "$alias_out" == 'opencode-go/deepseek-v4.1-flash' ]] \
    || fail "opencode-go 的 deepseek-flash 别名未生效：$alias_out"
# 上下文后缀不影响别名命中
alias_out=$(alias_resolve opencode-go opencode 'deepseek-flash[1m]')
[[ "$alias_out" == 'opencode-go/deepseek-v4.1-flash[1m]' ]] \
    || fail "带 [1m] 后缀的别名未命中：$alias_out"
# commandcode-goat 的别名目标自带模型厂商前缀，不得被重复加 provider 前缀
alias_out=$(alias_resolve commandcode-goat opencode deepseek-flash)
[[ "$alias_out" == 'deepseek/deepseek-v4.1-flash' ]] \
    || fail "commandcode-goat 别名前缀被重复拼接：$alias_out"
# deepseek-pay 的 deepseek-flash 是官方真实模型名，必须保持不变
alias_out=$(alias_resolve deepseek-pay opencode deepseek-flash)
[[ "$alias_out" == 'deepseek/deepseek-flash' ]] \
    || fail "deepseek-pay 的真实模型名被误当作别名：$alias_out"
printf 'PASS: 模型别名优先于模糊匹配且跨途径语义正确\n'
