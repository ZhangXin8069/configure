#!/usr/bin/env bash
# 统一 agent 启动器：cl/cls/op/co/cm/ops/cos/cms 软链接分发（cpupower.sh 模式，按 $_NAME 区分）
#   cl  → Claude Code（默认 deepseek-pay 途径的 Anthropic 兼容端点；TUI 权限模式见配置；驱动：claude -p → --resume 链）
#   cls → Claude Code HPC/secure 入口（agents.claude.secure_binary 部署路径，缺失时自动完整复制）
#   op  → OpenCode（默认 build agent：TUI；驱动：run -s 链）
#   co  → Codex（TUI；驱动：exec → exec resume 链）
#   cm  → Command Code（TUI；驱动：--print NDJSON → --session 续链）
#         途径 gt|tgo=commandcode-goat（原生 Provider API）；pay/go|cgo/dgo 走 BYOK：
#         自动合并 ~/.commandcode/providers.json，模型以 <途径>/<模型> 传给 --model
#   cms → Command Code HPC/secure 入口（agents.commandcode.secure_binary）
#   ops → OpenCode HPC/secure 入口（agents.opencode.secure_binary 部署路径，缺失时自动完整复制）
#   cos → Codex HPC/secure 入口（agents.codex.secure_binary 部署路径，缺失时自动完整复制）
# prompt 单一来源：同目录 agent-prompt.txt（模板含 ${HOME}/${_PWD} 占位符；op 另支持 ${LIST_FILE}）
# 配置来源：同目录 agent-config.json（通用）+ agent-custom.json 或 agent-custom.json.refer（个性化，
#   存在 agent-custom.json 时替代后者）深度合并；模型途径、各途径/各 agent 默认模型与强度、共用参数均取自这两份配置
# 模型目录：按 provider.models_url 自动刷新并缓存，models.dev 补齐推理强度；支持模糊模型匹配、
#   上下文后缀保留与过高强度顺延（详见 agent-model-catalog.py）
# 模型元数据：co 对内置目录之外的模型（deepseek 等）自动生成 model_catalog_json 注入（见 _codex_model_catalog），
#   消除 Codex ≥0.154 的「Model metadata ... not found」告警；缓存于 data/cache，可用 CODEX_MODEL_CATALOG 覆盖

# ---- 脚本定位：AGENT_SCRIPT_DIR 可在 /dev/fd/3 等场景注入真实目录；缺失时回退 BASH_SOURCE ----
# 软链接调用（把 cl/op/co/cm 链到 PATH 中其他目录）时解析出脚本真实位置，否则同目录的
# agent-runtime.sh / agent-config.json / agent-prompt.txt 都找不到；_NAME 仍取调用名，
# 身份（cl/op/co/cm）不受解析影响。readlink 不带 -f，兼容 macOS/HPC 老环境。
_SRC=${BASH_SOURCE[0]:-${0}}
_SRC_REAL="${_SRC}"
case "${_SRC}" in
    */*)
        _HOPS=0
        while [[ -L "${_SRC_REAL}" && ${_HOPS} -lt 40 ]]; do
            _LINK_DIR="${_SRC_REAL%/*}"
            [ -z "${_LINK_DIR}" ] && _LINK_DIR="/"
            _LINK_DIR="$(cd -- "${_LINK_DIR}" 2>/dev/null && pwd)" || break
            _LINK_TARGET="$(readlink "${_SRC_REAL}" 2>/dev/null)" || break
            [[ "${_LINK_TARGET}" == /* ]] || _LINK_TARGET="${_LINK_DIR}/${_LINK_TARGET}"
            _SRC_REAL="${_LINK_TARGET}"
            _HOPS=$((_HOPS + 1))
        done
        ;;
esac
case "${_SRC_REAL}" in */*) _DIR=${_SRC_REAL%/*}; [ -z "${_DIR}" ] && _DIR="/";; *) _DIR=.;; esac
if [[ -n "${AGENT_SCRIPT_DIR:-}" ]]; then
    _PATH="${AGENT_SCRIPT_DIR}"
else
    if [[ "${_DIR}" == /* ]]; then _PATH="${_DIR}"; else _PATH=$(cd "${_DIR}" && pwd); fi
fi
_NAME=${AGENT_LAUNCHER_NAME:-${_SRC##*/}}
case "${_NAME}" in
    cl)   _AGENT=claude;   _SECURE=0;;
    cls)  _AGENT=claude;   _SECURE=1;;
    op)   _AGENT=opencode; _SECURE=0;;
    co)   _AGENT=codex;    _SECURE=0;;
    cm)   _AGENT=commandcode; _SECURE=0;;
    ops)  _AGENT=opencode; _SECURE=1;;
    cos)  _AGENT=codex;    _SECURE=1;;
    cms)  _AGENT=commandcode; _SECURE=1;;
    *)
        echo "Usage: ln -s agent.sh {cl|cls|op|co|cm|ops|cos|cms}"
        exit 1;;
esac
echo "###${_NAME} in ${_PATH} is running...:$(date "+%Y-%m-%d-%H-%M-%S")###"

# 增强鲁棒性：cwd 失效（如所在目录已被删除）时回退到脚本目录，
# 避免后续 pwd 与相对路径文件（日志/清单/重定向）创建失败
if ! _PWD="$(pwd 2>/dev/null)"; then
    echo "###${_NAME}: warning: 当前目录不可用（getcwd 失败），回退到 ${_PATH}###" >&2
    cd "${_PATH}" || exit 1
_PWD="$(pwd)"
fi

if [[ ! -r "${_PATH}/agent-runtime.sh" ]]; then
    echo "###${_NAME}: ERROR: ${_PATH}/agent-runtime.sh 不存在或不可读（共享 runtime 缺失）###" >&2
    exit 1
fi
# shellcheck source=/dev/null
source "${_PATH}/agent-runtime.sh"
_agent_runtime_init "${_PWD}" "${_PATH}" || exit $?

# ---- 公共工具 ----
# 时长解析："30"→30 秒；支持 s/m/h 后缀（30s/5m/2h）
_parse_interval() {
    local v="$1" u n
    u="${v: -1}"
    case "$u" in
        [0-9]) n="$v"; u="s";;
        [smh]) n="${v%?}";;
        *) return 1;;
    esac
    [[ "$n" =~ ^[0-9]+$ ]] || return 1
    (( n > 0 )) || return 1
    case "$u" in
        s) printf '%s\n' "$n";;
        m) printf '%s\n' "$((n * 60))";;
        h) printf '%s\n' "$((n * 3600))";;
    esac
}

_parse_nonnegative_integer() {
    local value="${1:-}"
    [[ "$value" =~ ^[0-9]+$ ]] || return 1
    printf '%s\n' "$value"
}

_parse_runtime_limit() {
    local value="${1:-}"
    [[ "$value" == 0 ]] && {
        printf '0\n'
        return 0
    }
    _parse_interval "$value"
}

# secure 变体（cls/ops/cos）二进制准备：入参为 agents.<agent>.secure_binary 配置值
# （支持 ${HOME} / ~ 占位符）。目标存在且可执行时直接使用；否则视为待部署路径，
# 从 PATH 中同名的可执行文件完整复制（非符号链接）过去，供 vscode-server 升级后自愈。
# stdout 输出最终可用路径；无法准备时明确报错并退出，不做静默回退。
_prepare_secure_binary() {
    local _agent_name="$1" _target="$2" _env_var="$3"
    _target="${_target//\$\{HOME\}/${HOME:-}}"
    _target="${_target/#\~/${HOME:-}}"
    if [[ -f "${_target}" && -x "${_target}" ]]; then
        printf '%s\n' "${_target}"
        return 0
    fi
    local _source=""
    _source="$(_agent_runtime_locate_binary "${_agent_name}")" || _source=""
    if [[ -z "${_source}" ]]; then
        # 源二进制尚未安装：先按 agent 系列约定自动安装，再重新探测（安装目录已前置到 PATH）
        _agent_runtime_ensure_agent "${_agent_name}" || true
        _source="$(_agent_runtime_locate_binary "${_agent_name}")" || _source=""
    fi
    if [[ -z "${_source}" ]]; then
        echo "###${_NAME}: ERROR: secure_binary 不存在且 PATH 中未找到 ${_agent_name}，请安装或设置 ${_env_var}###" >&2
        return 127
    fi
    local _target_dir
    _target_dir="$(dirname -- "${_target}")"
    if ! mkdir -p -- "${_target_dir}"; then
        echo "###${_NAME}: ERROR: 无法创建 secure_binary 目录：${_target_dir}###" >&2
        return 1
    fi
    if [[ -e "${_source}" && "${_source}" -ef "${_target}" ]]; then
        printf '%s\n' "${_target}"
        return 0
    fi
    if [[ -d "${_target}" && ! -L "${_target}" ]]; then
        echo "###${_NAME}: ERROR: secure_binary 路径被目录占用：${_target}###" >&2
        return 1
    fi
    local _tmp="${_target}.tmp.$$"
    rm -f -- "${_tmp}" 2>/dev/null || true
    # macOS/BSD 的 chmod 不支持 GNU 风格 -- 选项终止符（_tmp 恒为绝对路径，无需它）
    if ! cp -f -- "${_source}" "${_tmp}" || ! chmod +x "${_tmp}" \
        || ! rm -f -- "${_target}" || ! mv -f -- "${_tmp}" "${_target}"; then
        rm -f -- "${_tmp}" 2>/dev/null || true
        echo "###${_NAME}: ERROR: 无法将 ${_source} 复制到 secure_binary：${_target}###" >&2
        return 1
    fi
    echo "###${_NAME}: secure_binary 缺失，已从 ${_source} 完整复制到 ${_target}###" >&2
    printf '%s\n' "${_target}"
}

# prompt 基础读取：agent-prompt.txt 单一来源，替换 ${HOME}/${_PWD} 占位符；
# 文件缺失时给出明确报错并退出（防静默用空 prompt）。成功后 PROMPT 就绪。
_load_prompt() {
    if [[ "${AGENT_DISPATCH_MINIMAL:-0}" == 1 && -n "${AGENT_DISPATCH_TASK:-}" ]]; then
        PROMPT=$'你是 configure agent 系列的子 agent。只处理下面给出的任务，不扩大范围；先理解再行动，采用最小可靠改动，执行可用的验证，最终简洁返回结果、证据与阻塞。除非任务明确要求，不要继续派发子 agent；确需派发但失败时，复用启动本 agent 的同一 provider/model/auth/settings 链重试，仍失败则自行串行完成。\n\n【派发任务】\n'"${AGENT_DISPATCH_TASK}"
        return 0
    fi
    local _pf="${_PATH}/agent-prompt.txt"
    if [[ ! -r "${_pf}" ]]; then
        echo "###${_NAME}: ERROR: ${_pf} 不存在或不可读（prompt 单一来源缺失）###" >&2
        exit 1
    fi
    PROMPT="$(<"${_pf}")"
    # ${CONFIGURE_ROOT} = configure 部署根（非 ${HOME}/configure 的部署下同样正确）
    PROMPT="${PROMPT//\$\{CONFIGURE_ROOT\}/${AGENT_CONFIGURE_ROOT:-$(_agent_runtime_configure_root)}}"
    PROMPT="${PROMPT//\$\{HOME\}/${HOME:-}}"
    PROMPT="${PROMPT//\$\{_PWD\}/$_PWD}"
    PROMPT="${PROMPT//\$\{LIST_FILE\}/${LIST_FILE:-}}"
    if [[ -n "${AGENT_CONTEXT_PROMPT:-}" ]]; then
        PROMPT+="${AGENT_CONTEXT_PROMPT}"
    fi
    if [[ -n "${AGENT_DISPATCH_TASK:-}" ]]; then
        PROMPT+=$'\n\n### 本次派发任务 ###\n'
        PROMPT+="${AGENT_DISPATCH_TASK}"
    fi
}

# 全局 agent 配置目录清单注入（co/cl 共用）：只列路径，不读取内容
_append_agent_config_dirs() {
    [[ "${AGENT_DISPATCH_MINIMAL:-0}" == 1 ]] && return 0
    local _title="$1" _agent_dir
    shift
    PROMPT+=$'\n\n### '"${_title}"$' ###\n'
    for _agent_dir in "$@"; do
        if [[ -d "${_agent_dir}" ]]; then
            PROMPT+="${_agent_dir}"$'\n'
        else
            PROMPT+="（未找到 ${_agent_dir}）"$'\n'
        fi
    done
}

# 数组元素包含判断（bash 3.2 无关联数组，用线性查找）
_contains() {
    local _target="$1"
    shift
    local _item
    for _item in "$@"; do
        [[ "${_item}" == "${_target}" ]] && return 0
    done
    return 1
}

# 父 agent 上下文：供 agent-dispatch.sh 默认原样继承本轮启动设置。
_export_parent_context() {
    local _provider="$1" _model="$2" _strength="$3" _sandbox="${4:-}" _approval="${5:-}"
    export AGENT_PARENT_LAUNCHER="${_NAME:-}"
    export AGENT_PARENT_AGENT="${_AGENT:-}"
    export AGENT_PARENT_PROVIDER="${_provider}"
    export AGENT_PARENT_MODEL="${_model}"
    export AGENT_PARENT_STRENGTH="${_strength}"
    export AGENT_PARENT_CWD="${_PWD:-$PWD}"
    export AGENT_PARENT_WORKSPACE="${AGENT_WORKSPACE_ROOT:-${_PWD:-$PWD}}"
    export AGENT_PARENT_DATA_ROOT="${AGENT_DATA_ROOT:-}"
    export AGENT_PARENT_RUN_ID="${AGENT_RUN_ID:-}"
    export AGENT_PARENT_MANIFEST="${AGENT_MANIFEST_FILE:-}"
    export AGENT_PARENT_SECURE="${_SECURE:-0}"
    export AGENT_PARENT_SANDBOX="${_sandbox}"
    export AGENT_PARENT_APPROVAL="${_approval}"
}

# 终端编码兜底：cl/op/co/cm 的 TUI 依赖 UTF-8 locale，但启动器可能来自
# 未 source env.sh 的 SSH/IDE/非登录 shell（LANG=C，或 LANG 指向未生成的 locale）。
# 这里用 `locale charmap` 实测，而不是只看 LANG 字符串是否含 UTF-8。
_AGENT_UTF8_LOCALE=""
_ensure_utf8_locale() {
    local _charmap _cand
    _charmap="$(locale charmap 2>/dev/null || true)"
    if [[ "${_charmap}" == "UTF-8" ]]; then
        _AGENT_UTF8_LOCALE="${LC_ALL:-${LC_CTYPE:-${LANG:-C.UTF-8}}}"
        return 0
    fi
    for _cand in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8 zh_CN.UTF-8 zh_CN.utf8; do
        if [[ "$(LC_ALL=${_cand} locale charmap 2>/dev/null || true)" == "UTF-8" ]]; then
            export LANG="${_cand}" LC_ALL="${_cand}"
            _AGENT_UTF8_LOCALE="${_cand}"
            echo "###${_NAME}: warning: 当前 locale 非 UTF-8（charmap=${_charmap:-unknown}），已切换为 ${_cand} 以避免中文乱码###" >&2
            return 0
        fi
    done
    echo "###${_NAME}: warning: 未找到可用的 UTF-8 locale，中文可能显示异常（请安装 C.UTF-8 或 en_US.UTF-8）###" >&2
    return 1
}

# screen 可能由旧版 helper、IDE 或未 source env.sh 的父 shell 创建。
# 在启动 TUI 前把基础/哑终端 term 提升为 screen 的 256 色 term，避免
# 颜色与字符绘制能力不足造成页面乱码；screen 外不修改 TERM。
_ensure_screen_terminal() {
    [[ -n "${STY:-}" ]] || return 0
    case "${TERM:-}" in
        ''|dumb|screen|screen-bce|screen-bce.*) ;;
        *) return 0 ;;
    esac
    local _screen_term=${SCREEN_TERM:-screen-256color}
    if [[ -z "${SCREEN_TERM:-}" ]] &&
       { ! command -v infocmp >/dev/null 2>&1 ||
         ! command infocmp "${_screen_term}" >/dev/null 2>&1; }; then
        _screen_term=screen
    fi
    export TERM="${_screen_term}"
}

# 按字符截断实时日志行。GNU `cut -c` 实际按字节切，在中文行上会留下半个
# 字符形成乱码；用 python3 按 UTF-8 解码后截断，缺失解释器时退回 cut（保底不报错）。
_clip_text() {
    local _s="$1" _n="${2:-140}" _py
    _py="$(command -v "${AGENT_STATE_PYTHON:-python3}" 2>/dev/null || true)"
    if [[ -n "${_py}" ]]; then
        printf '%s' "${_s}" | "${_py}" -c '
import sys
text = sys.stdin.buffer.read().decode("utf-8", "ignore")
sys.stdout.buffer.write(text[:int(sys.argv[1])].encode("utf-8"))
' "${_n}"
    else
        printf '%s' "${_s}" | cut -c1-"${_n}"
    fi
}

# JSON 字符串值转义（反斜杠/双引号/换行；用于 cl 的 --settings 私有设置文件）
_json_escape() {
    local _s="$1"
    _s="${_s//\\/\\\\}"
    _s="${_s//\"/\\\"}"
    _s="${_s//$'\n'/}"
    _s="${_s//$'\r'/}"
    printf '%s' "${_s}"
}

# 派发结果捕获：stdout 写入独立结果文件，stderr 仍进入 run 日志。
_run_agent_command() {
    local _capture="${AGENT_DISPATCH_OUTPUT_FILE:-}"
    if [[ -n "${_capture}" ]]; then
        "$@" >"${_capture}" 2>>"${LOG_FILE}"
    else
        "$@" 2>>"${LOG_FILE}"
    fi
}

# Claude 首轮 JSON 回合：--output-format json 从 stdout 同时取得 session_id 与最终文本。
# 终端/派发接口只接收 result 文本；解析失败时保留原始输出，由调用方回退 stderr 正则。
_CLAUDE_JSON_SESSION=""
_CLAUDE_JSON_TMP=""
_run_claude_json_command() {
    local _json_file _result_file _sid_file _rc=0 _py_rc=0 _parsed=0 _is_error=0 _text=""
    _CLAUDE_JSON_SESSION=""
    _json_file="$(mktemp "${AGENT_SCRATCH_ROOT:-${TMPDIR:-/tmp}}/claude-json.XXXXXX")" || return 70
    _CLAUDE_JSON_TMP="$_json_file"
    _result_file="${_json_file}.result"
    _sid_file="${_json_file}.sid"
    "$@" >"${_json_file}" 2>>"${LOG_FILE}"
    _rc=$?
    if command -v "${AGENT_STATE_PYTHON:-python3}" >/dev/null 2>&1 &&
       "${AGENT_STATE_PYTHON:-python3}" - "${_json_file}" "${_result_file}" "${_sid_file}" <<'PY'
import json
import sys

src, result_path, sid_path = sys.argv[1:4]
try:
    with open(src, encoding="utf-8", errors="replace") as handle:
        data = json.load(handle)
except Exception:
    sys.exit(3)
text = data.get("result", "")
if not isinstance(text, str):
    text = json.dumps(text, ensure_ascii=False)
with open(result_path, "w", encoding="utf-8") as handle:
    handle.write(text)
with open(sid_path, "w", encoding="utf-8") as handle:
    handle.write(str(data.get("session_id") or data.get("sessionId") or ""))
sys.exit(4 if data.get("is_error") else 0)
PY
    then
        _parsed=1
    else
        _py_rc=$?
        if (( _py_rc == 4 )); then
            _parsed=1
            _is_error=1
        fi
    fi
    if (( _parsed )); then
        _CLAUDE_JSON_SESSION="$(cat -- "${_sid_file}" 2>/dev/null || true)"
        _text="$(cat -- "${_result_file}" 2>/dev/null || true)"
        if [[ -n "${AGENT_DISPATCH_OUTPUT_FILE:-}" ]]; then
            printf '%s' "${_text}" >"${AGENT_DISPATCH_OUTPUT_FILE}"
        elif [[ -n "${_text}" ]]; then
            printf '%s\n' "${_text}"
        fi
        if [[ -n "${_CLAUDE_JSON_SESSION}" ]]; then
            printf 'session_id=%s\n' "${_CLAUDE_JSON_SESSION}" >>"${LOG_FILE}"
        fi
        if (( _is_error )) && (( _rc == 0 )); then
            _rc=1
        fi
    else
        echo "###${_NAME}: warning: 无法解析 claude JSON 输出（python3 缺失或输出非 JSON），回退 stderr 会话提取###" >&2
        if [[ -s "${_json_file}" ]]; then
            if [[ -n "${AGENT_DISPATCH_OUTPUT_FILE:-}" ]]; then
                cp -- "${_json_file}" "${AGENT_DISPATCH_OUTPUT_FILE}" 2>/dev/null || true
            else
                cat -- "${_json_file}"
            fi
        fi
    fi
    rm -f -- "${_json_file}" "${_result_file}" "${_sid_file}"
    _CLAUDE_JSON_TMP=""
    return "${_rc}"
}

# OpenCode V2 JSONL 运行输出：stdout 同时保留给终端/派发接口，并缓存供会话 ID 解析。
_run_opencode_v2() {
    local _capture="${AGENT_RUN_DIR}/opencode-events.jsonl" _rc=0
    _OPENCODE_EVENTS_FILE="${_capture}"
    : >"${_capture}"
    if [[ -n "${AGENT_DISPATCH_OUTPUT_FILE:-}" ]]; then
        "$@" >"${AGENT_DISPATCH_OUTPUT_FILE}" 2>>"${LOG_FILE}"
        _rc=$?
        cp -- "${AGENT_DISPATCH_OUTPUT_FILE}" "${_capture}" 2>/dev/null || true
    else
        "$@" 2>>"${LOG_FILE}" | tee "${_capture}"
        _rc=${PIPESTATUS[0]}
    fi
    return "${_rc}"
}

_opencode_major_version() {
    local _bin="${1:-}" _raw=""
    [[ -n "${_bin}" ]] || {
        printf '0\n'
        return 0
    }
    _raw="$("${_bin}" --version 2>/dev/null | head -1 || true)"
    _raw="${_raw##* }"
    _raw="${_raw#v}"
    if [[ "${_raw}" =~ ^([0-9]+)(\.|$) ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
    else
        printf '0\n'
    fi
}

_opencode_session_from_output() {
    local _file="${1:-}"
    [[ -r "${_file}" ]] || return 1
    sed -n 's/.*"sessionID":"\([A-Za-z0-9_-]*\)".*/\1/p' "${_file}" | head -1
}

# 派发结果回传：opencode --format json 的 stdout 是事件流，最终回答分散在
# {"type":"text","part":{"text":...}} 事件里；拼接后写入派发结果文件。
_opencode_final_text() {
    local _file="${1:-}"
    [[ -r "${_file}" ]] || return 1
    "${_AGENT_PYTHON:-python3}" - "$_file" <<'PY'
import json
import sys

chunks = []
with open(sys.argv[1], encoding="utf-8", errors="replace") as handle:
    for line in handle:
        line = line.strip()
        if not line:
            continue
        try:
            event = json.loads(line)
        except Exception:
            continue
        if not isinstance(event, dict) or event.get("type") != "text":
            continue
        part = event.get("part")
        text = part.get("text") if isinstance(part, dict) else None
        if isinstance(text, str) and text:
            chunks.append(text)
sys.stdout.write("".join(chunks))
PY
}

_opencode_capture_dispatch_result() {
    local _events="${1:-}" _capture="${AGENT_DISPATCH_OUTPUT_FILE:-}" _text=""
    [[ -n "$_capture" && -n "$_events" ]] || return 0
    _text="$(_opencode_final_text "$_events" 2>/dev/null)" || return 0
    [[ -n "$_text" ]] && printf '%s' "$_text" >"$_capture"
    return 0
}

_opencode_session_from_log() {
    local _file="${1:-}" _sid=""
    [[ -r "${_file}" ]] || return 1
    _sid="$(grep -o 'session\.id=[A-Za-z0-9_-]*' "${_file}" 2>/dev/null | head -1 | cut -d= -f2)"
    if [[ -z "${_sid}" ]]; then
        _sid="$(grep -o '/session/ses_[A-Za-z0-9_-]*' "${_file}" 2>/dev/null | head -1 | sed 's#.*/##')"
    fi
    [[ -n "${_sid}" ]] || return 1
    printf '%s\n' "${_sid}"
}

# 旧 key 环境变量名过渡：新名缺失而旧名存在时导出新名（并告警提示迁移）
#   DEEPSEEK_API_KEY → DEEPSEEK_PAY_API_KEY
_migrate_legacy_keys() {
    local _pair _new_name _old_name
    for _pair in "DEEPSEEK_PAY_API_KEY:DEEPSEEK_API_KEY"; do
        _new_name="${_pair%%:*}"
        _old_name="${_pair##*:}"
        if [[ -z "${!_new_name:-}" && -n "${!_old_name:-}" ]]; then
            export "${_new_name}=${!_old_name}"
            echo "###${_NAME}: warning: 未设置 ${_new_name}，回退使用旧变量 ${_old_name}（建议迁移到新名）###" >&2
        fi
    done
}

# OPENCODE_GO_API_KEY 与兼容别名 OPENCODE_API_KEY 归一化到两者。
_migrate_opencode_keys() {
    local _value="${OPENCODE_GO_API_KEY:-${OPENCODE_API_KEY:-}}"
    [[ -n "${_value}" ]] || return 0
    local _conflict=0
    if [[ -n "${OPENCODE_API_KEY:-}" && "${OPENCODE_API_KEY}" != "${_value}" ]]; then
        _conflict=1
    fi
    export OPENCODE_API_KEY="${_value}"
    export OPENCODE_GO_API_KEY="${_value}"
    if (( _conflict )); then
        echo "###${_NAME:-agent}: warning: OPENCODE_API_KEY/OPENCODE_GO_API_KEY 值不一致，已按 GO>API 统一###" >&2
    fi
}

# 途径名规整化，与 _agent_config_load 展开出的 _CFG_* 变量名保持一致
_cfg_provider_key() {
    printf '%s' "$1" | tr '[:lower:]-' '[:upper:]_'
}

# 供应商快捷词：pay→deepseek-pay、go|cgo→opencode-go、zen→opencode-zen、gt|tgo→commandcode-goat、
# dgo→opendesign-go、cpa→cli-proxy-api；完整途径名原样返回
_provider_alias() {
    case "$1" in
        pay) printf 'deepseek-pay\n';;
        go|cgo)  printf 'opencode-go\n';;
        gt|tgo)  printf 'commandcode-goat\n';;
        dgo) printf 'opendesign-go\n';;
        cpa) printf 'cli-proxy-api\n';;
        zen) printf 'opencode-zen\n';;
        *)   printf '%s\n' "$1";;
    esac
}

# 途径在某 agent 下的默认模型（个性化配置 providers.<途径>.default_models.<agent>），未配置输出空
_cfg_provider_default_model() {
    local _pkey _akey _var
    _pkey="$(_cfg_provider_key "$1")"
    _akey="$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
    _var="_CFG_PROVIDERS_${_pkey}_DEFAULT_MODELS_${_akey}"
    printf '%s' "${!_var:-}"
}

# 途径在某 agent 下的默认强度（个性化配置 providers.<途径>.default_strengths.<agent>），未配置输出空
_cfg_provider_default_strength() {
    local _pkey _akey _var
    _pkey="$(_cfg_provider_key "$1")"
    _akey="$(printf '%s' "$2" | tr '[:lower:]' '[:upper:]')"
    _var="_CFG_PROVIDERS_${_pkey}_DEFAULT_STRENGTHS_${_akey}"
    printf '%s' "${!_var:-}"
}

# Codex 模型展示名（通用配置 agents.codex.model_catalog.display_names.<slug>），未配置输出空
_cfg_codex_model_display_name() {
    local _var
    _var="_CFG_AGENTS_CODEX_MODEL_CATALOG_DISPLAY_NAMES_$(printf '%s' "$1" | tr -c 'A-Za-z0-9' '_' | tr '[:lower:]' '[:upper:]')"
    while [[ "${_var}" == *__* ]]; do
        _var="${_var//__/_}"
    done
    printf '%s' "${!_var:-}"
}

# =====================================================================
# 配置文件加载：agent-config.json（通用配置）与 agent-custom.json（个性化配置，
# 缺失时回退 agent-custom.json.refer）深度合并后展开为一组 _CFG_* 变量。
# 解析器用 python3（可用 AGENT_CONFIG_PYTHON 指定其他解释器）。
# =====================================================================
_agent_config_load() {
    local _cfg="${_PATH}/agent-config.json"
    local _custom="${_PATH}/agent-custom.json"
    [[ -s "${_custom}" ]] || _custom="${_PATH}/agent-custom.json.refer"
    if [[ ! -s "${_cfg}" ]]; then
        echo "###${_NAME}: ERROR: 缺少通用配置 ${_cfg}###" >&2
        exit 1
    fi
    if [[ ! -s "${_custom}" ]]; then
        echo "###${_NAME}: ERROR: 缺少个性化配置（${_PATH}/agent-custom.json 与 agent-custom.json.refer 均不存在或为空）###" >&2
        exit 1
    fi
    local _py="${AGENT_CONFIG_PYTHON:-}"
    if [[ -z "${_py}" ]]; then
        if command -v python3 >/dev/null 2>&1; then
            _py=python3
        elif command -v python >/dev/null 2>&1; then
            _py=python
        else
            echo "###${_NAME}: ERROR: 解析配置文件需要 python3（或设置 AGENT_CONFIG_PYTHON）###" >&2
            exit 1
        fi
    fi
    _AGENT_PYTHON="${_py}" # 供后续 helper（如 Codex 模型目录）复用同一解释器
    _AGENT_CONFIG_FILE="${_cfg}"
    _AGENT_CUSTOM_CONFIG_FILE="${_custom}"
    local _dump
    if ! _dump="$("${_py}" - "${_cfg}" "${_custom}" <<'PYEOF'
import json
import os
import shlex
import sys


def deep_merge(base, override):
    if isinstance(base, dict) and isinstance(override, dict):
        merged = dict(base)
        for key, value in override.items():
            merged[key] = deep_merge(merged.get(key), value)
        return merged
    return override


def flatten(node, prefix, out):
    if isinstance(node, dict):
        for key, value in node.items():
            flatten(value, prefix + [str(key)], out)
    elif isinstance(node, list):
        out.append((prefix, json.dumps(node, ensure_ascii=False, separators=(",", ":"))))
    elif isinstance(node, bool):
        out.append((prefix, "true" if node else "false"))
    elif node is None:
        out.append((prefix, ""))
    else:
        out.append((prefix, str(node)))


def variable_name(parts):
    raw = "_".join(parts)
    name = "".join(ch if ch.isalnum() else "_" for ch in raw).upper()
    while "__" in name:
        name = name.replace("__", "_")
    return "_CFG_" + name.strip("_")


def opencode_providers(cfg):
    agents = cfg.get("agents") or {}
    providers = cfg.get("providers") or {}
    key_providers = (agents.get("opencode") or {}).get("key_providers") or []
    blocks = {}
    for name in key_providers:
        provider = providers.get(name)
        if not isinstance(provider, dict):
            continue
        env_key = str(provider.get("env_key") or "")
        if not env_key or not os.environ.get(env_key):
            continue
        provider_id = str(provider.get("opencode_provider_id") or name)
        block = {"options": {"apiKey": "{env:%s}" % env_key}}
        opencode_cfg = provider.get("opencode")
        if isinstance(opencode_cfg, dict):
            npm = str(opencode_cfg.get("npm") or "").strip()
            if npm:
                block["npm"] = npm
            display = str(opencode_cfg.get("name") or provider.get("label") or "").strip()
            if display:
                block["name"] = display
            base_url = str(opencode_cfg.get("base_url") or provider.get("base_url") or "").strip().rstrip("/")
            if base_url:
                block["options"]["baseURL"] = base_url
        blocks[provider_id] = block
    return blocks


def main():
    with open(sys.argv[1], encoding="utf-8") as fh:
        base = json.load(fh)
    with open(sys.argv[2], encoding="utf-8") as fh:
        custom = json.load(fh)
    if not isinstance(base, dict) or not isinstance(custom, dict):
        raise SystemExit("config root must be a JSON object")
    cfg = deep_merge(base, custom)
    leaves = []
    flatten(cfg, [], leaves)
    lines = ["%s=%s" % (variable_name(parts), shlex.quote(value)) for parts, value in leaves]
    fallback_exports = []
    providers = cfg.get("providers") or {}
    for provider_name, provider_cfg in providers.items():
        if not isinstance(provider_cfg, dict):
            continue
        env_key = str(provider_cfg.get("env_key") or "").strip()
        fallback = str(provider_cfg.get("env_key_fallback") or "").strip()
        if not env_key or not fallback:
            continue
        if not env_key.replace("_", "").isalnum():
            continue
        if not fallback.replace("_", "").isalnum():
            continue
        if not os.environ.get(env_key) and os.environ.get(fallback):
            os.environ[env_key] = os.environ[fallback]
            fallback_exports.append((env_key, os.environ[fallback]))
    provider_json = json.dumps(opencode_providers(cfg), ensure_ascii=False, separators=(",", ":"))
    lines.append("_CFG_OPENCODE_PROVIDER_JSON=%s" % shlex.quote(provider_json))
    for env_key, fallback_value in fallback_exports:
        lines.append("export %s=%s" % (env_key, shlex.quote(fallback_value)))
    # 以 UTF-8 字节写出：不受调用方 locale（如 LANG=C）影响，避免中文值编码错误
    sys.stdout.buffer.write(("\n".join(lines) + "\n").encode("utf-8"))


main()
PYEOF
    )"; then
        echo "###${_NAME}: ERROR: 解析配置失败（${_cfg} / ${_custom}）###" >&2
        exit 1
    fi
    eval "${_dump}"
}

# 供应商模型目录：优先在线刷新，失败回退缓存/静态配置；解析结果同时用于模型模糊匹配
# 与强度顺延。helper 缺失时保持旧行为，不让已有部署因升级不完整而无法启动。
_agent_model_catalog_call() {
    local _provider="$1"
    shift
    local _helper="${_PATH}/agent-model-catalog.py"
    if [[ ! -r "${_helper}" ]]; then
        return 127
    fi
    "${_AGENT_PYTHON}" "${_helper}" \
        --config "${_AGENT_CONFIG_FILE}" \
        --custom-config "${_AGENT_CUSTOM_CONFIG_FILE}" \
        --cache "$(_agent_model_catalog_cache_path "${_provider}")" \
        "$@"
}

_agent_model_catalog_cache_path() {
    local _provider="$1" _safe
    _safe="$(printf '%s' "${_provider}" | tr -c 'A-Za-z0-9._-' '-')"
    [[ -n "${_safe}" ]] || _safe=provider
    printf '%s\n' "${AGENT_DATA_ROOT:-${TMPDIR:-/tmp}}/cache/provider-models/${_safe}.json"
}

_agent_model_catalog_warn_unavailable() {
    if [[ "${_AGENT_MODEL_CATALOG_WARNED:-0}" != 1 ]]; then
        echo "###${_NAME}: warning: ${_PATH}/agent-model-catalog.py 缺失，跳过动态模型目录与模糊匹配###" >&2
        _AGENT_MODEL_CATALOG_WARNED=1
    fi
}

_agent_model_resolve_catalog() {
    local _agent="$1" _provider="$2" _model="$3" _strength="$4" _assert_match="${5:-0}"
    local _dump _rc _warn _idx _resolved_warning_count
    AGENT_MODEL_RESOLVED_MODEL="${_model}"
    AGENT_MODEL_RESOLVED_STRENGTH="${_strength}"
    AGENT_MODEL_RESOLVED_MATCH="unknown"
    AGENT_MODEL_RESOLVED_STRENGTH_MATCH="unverified"
    AGENT_MODEL_RESOLVED_CODEX_WIRE_API=""
    AGENT_MODEL_RESOLVED_CODEX_UNSUPPORTED_REASON=""
    AGENT_MODEL_RESOLVED_CODEX_BRIDGE_PROTOCOL=""
    AGENT_MODEL_RESOLVED_CLAUDE_WIRE_API=""
    AGENT_MODEL_RESOLVED_CLAUDE_UNSUPPORTED_REASON=""
    AGENT_MODEL_RESOLVED_CLAUDE_BRIDGE_PROTOCOL=""
    local -a _args=(
        resolve
        --provider "${_provider}"
        --agent "${_agent}"
        --model "${_model}"
        --strength "${_strength}"
    )
    (( _assert_match )) && _args+=(--assert-model-match)
    _dump="$(_agent_model_catalog_call "${_provider}" "${_args[@]}" 2>&1)"
    _rc=$?
    if (( _rc != 0 )); then
        if (( _rc == 127 )); then
            _agent_model_catalog_warn_unavailable
            return 0
        fi
        printf '%s\n' "${_dump}" >&2
        return "${_rc}"
    fi
    eval "${_dump}"
    AGENT_MODEL_RESOLVED_MODEL="${RESOLVED_MODEL:-${_model}}"
    AGENT_MODEL_RESOLVED_STRENGTH="${RESOLVED_STRENGTH:-${_strength}}"
    AGENT_MODEL_RESOLVED_MATCH="${RESOLVED_MODEL_MATCH:-unknown}"
    AGENT_MODEL_RESOLVED_STRENGTH_MATCH="${RESOLVED_STRENGTH_MATCH:-unverified}"
    AGENT_MODEL_RESOLVED_CODEX_WIRE_API="${RESOLVED_CODEX_WIRE_API:-}"
    AGENT_MODEL_RESOLVED_CODEX_UNSUPPORTED_REASON="${RESOLVED_CODEX_UNSUPPORTED_REASON:-}"
    AGENT_MODEL_RESOLVED_CODEX_BRIDGE_PROTOCOL="${RESOLVED_CODEX_BRIDGE_PROTOCOL:-}"
    AGENT_MODEL_RESOLVED_CLAUDE_WIRE_API="${RESOLVED_CLAUDE_WIRE_API:-}"
    AGENT_MODEL_RESOLVED_CLAUDE_UNSUPPORTED_REASON="${RESOLVED_CLAUDE_UNSUPPORTED_REASON:-}"
    AGENT_MODEL_RESOLVED_CLAUDE_BRIDGE_PROTOCOL="${RESOLVED_CLAUDE_BRIDGE_PROTOCOL:-}"
    _resolved_warning_count=0
    if [[ "${RESOLVED_WARNING_COUNT:-0}" =~ ^[0-9]+$ ]]; then
        _resolved_warning_count="${RESOLVED_WARNING_COUNT}"
        for ((_idx = 0; _idx < RESOLVED_WARNING_COUNT; _idx++)); do
            _warn="RESOLVED_WARNING_${_idx}"
            [[ -n "${!_warn:-}" ]] && echo "###${_NAME}: warning: ${!_warn}###" >&2
        done
    fi
    unset RESOLVED_MODEL RESOLVED_MODEL_BASE RESOLVED_MODEL_MATCH \
        RESOLVED_STRENGTH RESOLVED_STRENGTH_MATCH RESOLVED_WARNING_COUNT \
        RESOLVED_CODEX_WIRE_API RESOLVED_CODEX_UNSUPPORTED_REASON \
        RESOLVED_CODEX_BRIDGE_PROTOCOL \
        RESOLVED_CLAUDE_WIRE_API RESOLVED_CLAUDE_UNSUPPORTED_REASON \
        RESOLVED_CLAUDE_BRIDGE_PROTOCOL
    for ((_idx = 0; _idx < ${_resolved_warning_count:-0}; _idx++)); do
        unset "RESOLVED_WARNING_${_idx}" 2>/dev/null || true
    done
}

_agent_model_provider_json() {
    local _provider="$1" _base_json="$2" _out _rc
    _out="$(_agent_model_catalog_call "${_provider}" provider-json --provider "${_provider}" --base-json "${_base_json}" 2>&1)"
    _rc=$?
    if (( _rc != 0 )); then
        if (( _rc == 127 )); then
            _agent_model_catalog_warn_unavailable
            printf '%s\n' "${_base_json}"
            return 0
        fi
        echo "###${_NAME}: warning: 动态模型目录注入失败：${_out}###" >&2
        printf '%s\n' "${_base_json}"
        return 0
    fi
    printf '%s\n' "${_out}"
}

# 全局/工作区 SKILL.md 路径清单注入（co/cl 共用）：只列路径；去重
_append_skill_list() {
    [[ "${AGENT_DISPATCH_MINIMAL:-0}" == 1 ]] && return 0
    local _title="$1" _root _skill_path _found=0 _discovered=0
    shift
    PROMPT+=$'\n\n### '"${_title}"$' ###\n'
    for _root in "$@"; do
        [[ -d "${_root}" ]] || continue
        while IFS= read -r _skill_path; do
            [[ -n "${_skill_path}" ]] || continue
            _discovered=1
            if ! _contains "${_skill_path}" "${_SEEN_SKILL_PATHS[@]}"; then
                PROMPT+="${_skill_path}"$'\n'
                _SEEN_SKILL_PATHS+=("${_skill_path}")
                _found=1
            fi
        done < <(find "${_root}" -type f -name SKILL.md -print 2>/dev/null | sort)
    done
    if (( ! _found )); then
        if (( _discovered )); then
            PROMPT+=$'（与前序清单重复，未重复列出）\n'
        else
            PROMPT+=$'（未找到 SKILL.md）\n'
        fi
    fi
}

# 实时监视器清理（公共）：驱动模式下各分支启动 _live_log 并写入 _LIVE_PID；
# op 分支另有用户输入兜底补录（_recover_inputs，仅 op 分支定义）
_LIVE_PID=""
_CLAUDE_SETTINGS_TMP=""
_TUI_APP_SERVER_PID=""
_TUI_APP_SERVER_SOCKET=""
_TUI_APP_SERVER_LOG=""
_BRIDGE_PID=""
_BRIDGE_READY_FILE=""
_BRIDGE_PORT=""
_BRIDGE_TMP_DIR=""
_bridge_stop() {
    if [[ -n "${_BRIDGE_PID:-}" ]]; then
        kill "${_BRIDGE_PID}" 2>/dev/null || true
        wait "${_BRIDGE_PID}" 2>/dev/null || true
        _BRIDGE_PID=""
    fi
    if [[ -n "${_BRIDGE_READY_FILE:-}" && -f "${_BRIDGE_READY_FILE}" ]]; then
        rm -f -- "${_BRIDGE_READY_FILE}"
    fi
    if [[ -n "${_BRIDGE_TMP_DIR:-}" && -d "${_BRIDGE_TMP_DIR}" ]]; then
        rm -f -- "${_BRIDGE_TMP_DIR}/bridge.log"
        rmdir "${_BRIDGE_TMP_DIR}" 2>/dev/null || true
    fi
    _BRIDGE_READY_FILE=""
    _BRIDGE_PORT=""
    _BRIDGE_TMP_DIR=""
}
_cleanup() {
    local _exit_rc=$?
    if [[ "${_AGENT:-}" == opencode ]] && declare -F _recover_inputs >/dev/null 2>&1; then
        _recover_inputs
    fi
    [[ -n "${_LIVE_PID:-}" ]] && kill "${_LIVE_PID}" 2>/dev/null
    _agent_runtime_stop_codex_app_server
    _bridge_stop
    if [[ -n "${_CLAUDE_JSON_TMP:-}" && -f "${_CLAUDE_JSON_TMP}" ]]; then
        rm -f -- "${_CLAUDE_JSON_TMP}" "${_CLAUDE_JSON_TMP}.result" "${_CLAUDE_JSON_TMP}.sid"
    fi
    if [[ -n "${_CLAUDE_SETTINGS_TMP:-}" && -f "${_CLAUDE_SETTINGS_TMP}" ]]; then
        rm -f -- "${_CLAUDE_SETTINGS_TMP}"
    fi
    _agent_runtime_on_exit "${_exit_rc}"
    return "${_exit_rc}"
}
trap '_cleanup' EXIT
_interrupt() {
    _agent_runtime_mark stopped "收到中断信号" 130
    exit 130
}
_terminate() {
    _agent_runtime_mark stopped "收到终止信号" 143
    exit 143
}
trap '_interrupt' INT
trap '_terminate' TERM

# Command Code 原生 statusline：只合并 agents.commandcode.statusline，保留用户其余配置。
# 官方 schema 位于 ~/.commandcode/config.json；若用户已有更高版本布局则保持只读不改。
_commandcode_apply_statusline() {
    local _target="${HOME:?HOME is required}/.commandcode/config.json"
    "${_AGENT_PYTHON:-python3}" - \
        "$_AGENT_CONFIG_FILE" "$_AGENT_CUSTOM_CONFIG_FILE" "$_target" <<'PY'
import json
import os
import shutil
import sys
import tempfile
import time

base_path, custom_path, target_path = sys.argv[1:4]

def merge(base, override):
    if isinstance(base, dict) and isinstance(override, dict):
        result = dict(base)
        for key, value in override.items():
            result[key] = merge(result.get(key), value)
        return result
    return override

with open(base_path, encoding="utf-8") as handle:
    base = json.load(handle)
with open(custom_path, encoding="utf-8") as handle:
    custom = json.load(handle)
config = merge(base, custom)
statusline = (((config.get("agents") or {}).get("commandcode") or {}).get("statusline"))
if not isinstance(statusline, dict):
    raise SystemExit(0)

try:
    with open(target_path, encoding="utf-8") as handle:
        target = json.load(handle)
    if not isinstance(target, dict):
        raise ValueError("root is not an object")
except FileNotFoundError:
    target = {}
except Exception as error:
    print(f"###{os.environ.get('_NAME', 'cm')}: warning: 无法更新 Command Code statusline: {target_path}: {error}###", file=sys.stderr)
    raise SystemExit(1)

old = target.get("statusline")
try:
    old_version = int(old.get("version", 0)) if isinstance(old, dict) else 0
    new_version = int(statusline.get("version", 1))
except (TypeError, ValueError):
    old_version = 0
    new_version = 1
if old_version > new_version:
    raise SystemExit(0)
if old == statusline:
    raise SystemExit(0)

parent = os.path.dirname(target_path)
os.makedirs(parent, mode=0o700, exist_ok=True)
if os.path.exists(target_path):
    backup = f"{target_path}.bak.{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}"
    shutil.copy2(target_path, backup)
target["statusline"] = statusline
fd, tmp_path = tempfile.mkstemp(prefix=".config.", dir=parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(target, handle, ensure_ascii=False, sort_keys=True, indent=2)
        handle.write("\n")
    os.chmod(tmp_path, 0o600)
    os.replace(tmp_path, target_path)
finally:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
PY
}

# Command Code BYOK providers：把 agent-config.json 中标记 commandcode.byok 的途径
# 合并进 ~/.commandcode/providers.json（保留用户其他条目）。模型元数据优先取本地
# 模型目录缓存补齐 contextWindow/reasoningEfforts，缓存缺失时用静态配置。
_commandcode_apply_providers() {
    local _target="${HOME:?HOME is required}/.commandcode/providers.json"
    local _cache_dir="${AGENT_DATA_ROOT:-${TMPDIR:-/tmp}}/cache/provider-models"
    "${_AGENT_PYTHON:-python3}" - \
        "$_AGENT_CONFIG_FILE" "$_AGENT_CUSTOM_CONFIG_FILE" "$_target" "$_cache_dir" <<'PY'
import json
import os
import re
import shutil
import sys
import tempfile
import time

base_path, custom_path, target_path, cache_dir = sys.argv[1:5]
ALLOWED_EFFORTS = ["low", "medium", "high", "xhigh", "max"]


def merge(base, override):
    if isinstance(base, dict) and isinstance(override, dict):
        result = dict(base)
        for key, value in override.items():
            result[key] = merge(result.get(key), value)
        return result
    return override


def positive_int(value):
    try:
        number = int(value)
    except (TypeError, ValueError):
        return 0
    return number if number > 0 else 0


def normalize_efforts(values):
    result = []
    for value in values if isinstance(values, list) else []:
        level = str(value).strip().lower()
        if level in ALLOWED_EFFORTS and level not in result:
            result.append(level)
    return result


def cache_models(provider_name):
    safe = re.sub(r"[^A-Za-z0-9._-]", "-", provider_name) or "provider"
    path = os.path.join(cache_dir, safe + ".json")
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except Exception:
        return {}
    models = data.get("models") if isinstance(data, dict) else None
    return models if isinstance(models, dict) else {}


with open(base_path, encoding="utf-8") as handle:
    base_config = json.load(handle)
with open(custom_path, encoding="utf-8") as handle:
    custom_config = json.load(handle)
config = merge(base_config, custom_config)
providers = config.get("providers") if isinstance(config.get("providers"), dict) else {}
wanted = {}
for provider_name, provider in providers.items():
    if not isinstance(provider, dict):
        continue
    byok = provider.get("commandcode")
    if not isinstance(byok, dict) or not byok.get("byok"):
        continue
    base_url = str(provider.get("base_url") or "").strip().rstrip("/")
    env_key = str(provider.get("env_key") or "").strip()
    static_models = provider.get("models")
    if not isinstance(static_models, dict):
        static_models = {}
    if not base_url or not env_key:
        continue
    cached = cache_models(provider_name)
    provider_context_window = positive_int(byok.get("context_window"))
    model_ids = list(static_models)
    if not model_ids and byok.get("models_from_cache"):
        model_ids = list(cached)
    if not model_ids:
        continue
    entry = {
        "name": str(provider.get("label") or provider_name),
        "baseURL": base_url,
        "apiKey": "$" + env_key,
        "models": {},
    }
    for model_id in model_ids:
        metadata = static_models.get(model_id)
        metadata = metadata if isinstance(metadata, dict) else {}
        cached_model = cached.get(model_id) if isinstance(cached.get(model_id), dict) else {}
        model = {}
        endpoint = str(metadata.get("endpoint") or "").strip().lower()
        if endpoint == "messages":
            model["api"] = "anthropic-messages"
            anthropic_url = str(provider.get("anthropic_base_url") or "").strip().rstrip("/")
            if anthropic_url:
                model["baseURL"] = anthropic_url
        elif endpoint == "responses":
            model["api"] = "openai-responses"
        context_window = positive_int(
            metadata.get("context_window")
            or cached_model.get("context_window")
            or (cached_model.get("limit") or {}).get("context")
            or provider_context_window
        )
        if context_window:
            model["contextWindow"] = context_window
        max_output = positive_int(
            metadata.get("max_output")
            or (cached_model.get("limit") or {}).get("output")
        )
        if max_output:
            model["maxOutput"] = max_output
        efforts = normalize_efforts(
            metadata.get("supported_strengths")
            or cached_model.get("supported_strengths")
            or provider.get("supported_strengths")
        )
        if efforts:
            model["reasoningEfforts"] = efforts
        display_name = str(metadata.get("name") or cached_model.get("name") or "").strip()
        if display_name:
            model["name"] = display_name
        entry["models"][model_id] = model
    if entry["models"]:
        wanted[provider_name] = entry

if not wanted:
    raise SystemExit(0)

try:
    with open(target_path, encoding="utf-8") as handle:
        target = json.load(handle)
    if not isinstance(target, dict):
        raise ValueError("root is not an object")
except FileNotFoundError:
    target = {}
except Exception as error:
    print(f"###{os.environ.get('_NAME', 'cm')}: warning: 无法更新 Command Code providers.json: {target_path}: {error}###", file=sys.stderr)
    raise SystemExit(1)

existing = target.get("provider")
if not isinstance(existing, dict):
    existing = {}
changed = False
for provider_name, entry in wanted.items():
    if existing.get(provider_name) != entry:
        existing[provider_name] = entry
        changed = True
if not changed:
    raise SystemExit(0)

target["provider"] = existing
parent = os.path.dirname(target_path)
os.makedirs(parent, mode=0o700, exist_ok=True)
if os.path.exists(target_path):
    backup = f"{target_path}.bak.{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}"
    shutil.copy2(target_path, backup)
fd, tmp_path = tempfile.mkstemp(prefix=".providers.", dir=parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(target, handle, ensure_ascii=False, sort_keys=True, indent=2)
        handle.write("\n")
    os.chmod(tmp_path, 0o600)
    os.replace(tmp_path, target_path)
finally:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
PY
}

_commandcode_extract_session_id() {
    local _log="$1"
    [[ -r "$_log" ]] || return 1
    "${_AGENT_PYTHON:-python3}" - "$_log" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8", errors="replace") as handle:
    for line in handle:
        try:
            event = json.loads(line)
        except Exception:
            continue
        values = [event.get("sessionId")]
        nested = event.get("event")
        if isinstance(nested, dict):
            values.append(nested.get("sessionId"))
            result = nested.get("result")
            if isinstance(result, dict):
                values.append(result.get("sessionId"))
                state = result.get("nextState")
                if isinstance(state, dict):
                    values.append(state.get("sessionId"))
        for value in values:
            if isinstance(value, str) and value:
                print(value)
                raise SystemExit(0)
raise SystemExit(1)
PY
}

# 派发结果回传：Command Code 的 --output-format json 把最终回答放在
# run_end.result.finalText（末行 result 事件亦有顶层 finalText），取最后一条写入派发结果文件。
_commandcode_capture_dispatch_result() {
    local _log="$1" _capture="${AGENT_DISPATCH_OUTPUT_FILE:-}" _text=""
    [[ -n "$_capture" && -r "$_log" ]] || return 0
    _text="$("${_AGENT_PYTHON:-python3}" - "$_log" <<'PY'
import json
import sys

text = ""
with open(sys.argv[1], encoding="utf-8", errors="replace") as handle:
    for line in handle:
        try:
            event = json.loads(line)
        except Exception:
            continue
        candidates = []
        if isinstance(event, dict):
            candidates.append(event.get("finalText"))
            for payload in (event, event.get("event")):
                if isinstance(payload, dict):
                    result = payload.get("result")
                    if isinstance(result, dict):
                        candidates.append(result.get("finalText"))
        for candidate in candidates:
            if isinstance(candidate, str) and candidate:
                text = candidate
sys.stdout.write(text)
PY
)" || return 0
    [[ -n "$_text" ]] && printf '%s' "$_text" >"$_capture"
    return 0
}

# Command Code 账号认证：gt 与 BYOK 通路在 CLI 启动时（含 TUI）都要求账号凭据，
# 缺失即停在交互式登录门（Ready to log in / Sign in to Command Code）。
# 凭据来源与 CLI 一致：COMMAND_CODE_API_KEY 环境变量 > ~/.commandcode/auth.json 的 apiKey。
# 用 grep 而非 python 子进程探测：启动路径上每次省约 17ms（20ms → 3ms）。
# 首字符须为 '{'，与 CLI 的 auth.json 格式一致，避免坏文件被误判为已有凭据。
_commandcode_account_key_present() {
    [[ -n "${COMMAND_CODE_API_KEY:-}" ]] && return 0
    local _auth="${HOME:-}/.commandcode/auth.json" _first=""
    [[ -r "$_auth" ]] || return 1
    IFS= read -r -n 1 _first <"$_auth" 2>/dev/null || return 1
    [[ "$_first" == "{" ]] || return 1
    grep -qE '"apiKey"[[:space:]]*:[[:space:]]*"[^"[:space:]]' "$_auth" 2>/dev/null
}

_commandcode_lookup_session_id() {
    local _state_python _tool _dump
    _state_python="$(command -v "${AGENT_STATE_PYTHON:-python3}" 2>/dev/null || true)"
    _tool="${AGENT_CONFIGURE_ROOT:-$(_agent_runtime_configure_root)}/tools/agent-session-state.py"
    [[ -n "$_state_python" && -r "$_tool" ]] || return 1
    _dump="$("$_state_python" "$_tool" --agent commandcode \
        --run-id "$AGENT_RUN_ID" --cwd "$_PWD" --created-at "${AGENT_CREATED_AT:-}" \
        --data-dir "${AGENT_COMMANDCODE_DATA_DIR:-${HOME:-}/.commandcode}" 2>/dev/null || true)"
    printf '%s\n' "$_dump" | sed -n 's/^session_id=//p' | head -n 1
}

# =====================================================================
# Command Code 分支（cm/cms）：TUI 或 --print NDJSON 驱动链
# =====================================================================
run_commandcode() {
    local _COMMAND_CODE_BIN="${COMMAND_CODE_BIN:-}"
    if (( _SECURE )) && [[ -z "${_COMMAND_CODE_BIN}" && -n "${_CFG_AGENTS_COMMANDCODE_SECURE_BINARY:-}" ]]; then
        _COMMAND_CODE_BIN="$(_prepare_secure_binary commandcode "${_CFG_AGENTS_COMMANDCODE_SECURE_BINARY}" COMMAND_CODE_BIN)" || exit $?
    fi
    if [[ -z "${_COMMAND_CODE_BIN}" ]]; then _COMMAND_CODE_BIN="$(command -v command-code 2>/dev/null || true)"; fi
    if [[ -z "${_COMMAND_CODE_BIN}" ]]; then _COMMAND_CODE_BIN="$(command -v cmdc 2>/dev/null || true)"; fi
    if [[ -z "${_COMMAND_CODE_BIN}" ]]; then _COMMAND_CODE_BIN="$(command -v cmd 2>/dev/null || true)"; fi
    if [[ -z "${_COMMAND_CODE_BIN}" ]]; then
        _agent_runtime_ensure_agent commandcode || true
        _COMMAND_CODE_BIN="$(_agent_runtime_locate_binary command-code || true)"
    fi
    if [[ -z "${_COMMAND_CODE_BIN}" ]]; then
        echo "###${_NAME}: ERROR: 未找到 command-code，请安装 Command Code 或设置 COMMAND_CODE_BIN###" >&2
        exit 127
    fi

    local PROVIDER_OVERRIDE="${COMMANDCODE_PROVIDER:-}"
    local MODEL_OVERRIDE="${COMMANDCODE_MODEL:-}"
    local MODEL_ENV_OVERRIDE="${MODEL_OVERRIDE}"
    local EFFORT_OVERRIDE="${COMMANDCODE_EFFORT:-${COMMANDCODE_REASONING_EFFORT:-}}"
    local EFFORT_ENV_OVERRIDE="${EFFORT_OVERRIDE}"
    local PERMISSION_MODE="${COMMANDCODE_PERMISSION_MODE:-${_CFG_AGENTS_COMMANDCODE_PERMISSION_MODE:-yolo}}"
    local MODEL_ID MODEL_NAME EFFORT DRIVE_FILE="" DRIVE_INTERVAL="" DRIVE_MODE=0 GOAL_OBJECTIVE=""
    local MODEL_EXPLICIT=0 MODEL_FLAG_EXPLICIT=0 STRENGTH_FLAG_EXPLICIT=0
    local MODEL_FROM_POSITIONAL=0 STRENGTH_FROM_POSITIONAL=0
    local -a POSITIONAL=()
    local MAX_TURNS_RAW="${AGENT_MAX_TURNS:-${_CFG_AGENTS_COMMANDCODE_GOAL_TURN_BUDGET:-1000}}"
    local MAX_RUNTIME_RAW="${AGENT_MAX_RUNTIME:-0}"
    local STOP_FILE_ARG="${AGENT_STOP_PATH:-}"
    local RESUME_RUN_ID="${AGENT_RESUME_RUN_ID:-}"
    local ONCE_MODE="${AGENT_ONCE:-0}"
    [[ -n "${MODEL_OVERRIDE}" ]] && MODEL_EXPLICIT=1
    [[ -n "${EFFORT_OVERRIDE}" ]] && STRENGTH_FLAG_EXPLICIT=1

    while (( $# )); do
        case "$1" in
            gt|tgo|commandcode-goat|pay|go|cgo|deepseek-pay|opencode-go|zen|opencode-zen|dgo|opendesign-go|cli-proxy-api|cpa)
                PROVIDER_OVERRIDE="$(_provider_alias "$1")"; shift;;
            --model|-model)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少模型参数###" >&2; exit 64; fi
                MODEL_OVERRIDE="$2"; MODEL_EXPLICIT=1; MODEL_FLAG_EXPLICIT=1; shift 2;;
            --effort|--reasoning-effort)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少等级参数###" >&2; exit 64; fi
                EFFORT_OVERRIDE="$2"; STRENGTH_FLAG_EXPLICIT=1; shift 2;;
            --permission-mode)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少权限模式###" >&2; exit 64; fi
                PERMISSION_MODE="$2"; shift 2;;
            --goal)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少目标描述###" >&2; exit 64; fi
                GOAL_OBJECTIVE="$2"; shift 2;;
            goal)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: goal 缺少 objective|status|clear###" >&2; exit 64; fi
                GOAL_OBJECTIVE="$2"; shift 2;;
            --plan) PERMISSION_MODE=plan; shift;;
            --accept-edits) PERMISSION_MODE=accept-edits; shift;;
            --yolo) PERMISSION_MODE=yolo; shift;;
            --help)
                echo "用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [--effort LEVEL] [-file PATH] [-time DUR]"
                echo "默认: gt|tgo=commandcode-goat，模型=DeepSeek V4.1 Flash，强度=max，上下文=1M，权限=yolo。"
                echo "BYOK: pay=deepseek-pay / go|cgo=opencode-go / zen=opencode-zen / dgo=opendesign-go / cpa=cli-proxy-api（CLIProxyAPI），自动合并进 ~/.commandcode/providers.json，模型以 <途径>/<模型> 传入。"
                echo "Goal: ${_NAME} --goal <objective> 或 ${_NAME} goal <objective|status|clear>（预算由 --max-turns 控制）。"
                echo "认证: 先 source ~/env-key.sh；gt|tgo 使用 COMMANDCODE_GOAT_API_KEY（映射为 COMMAND_CODE_API_KEY），pay/go|cgo/dgo/cpa/zen 分别使用 DEEPSEEK_PAY_API_KEY/OPENCODE_GO_API_KEY/OPENDESIGN_GO_API_KEY/CLI_PROXY_API_KEY/OPENCODE_ZEN_API_KEY（zen 缺失时回退 OPENCODE_GO_API_KEY）。"
                echo "恢复: --resume RUN_ID 单独使用时进入原生 TUI 恢复；与 --once/-time/--max-turns 等驱动选项同用时进入 headless 驱动。"
                echo "驱动控制: [--once] [--max-turns N] [--max-runtime DUR] [--stop-file PATH] [--resume RUN_ID]。"
                echo "权限: [--permission-mode default|plan|accept-edits|yolo|dont-ask] [--plan] [--accept-edits] [--yolo]。"
                echo "不给驱动选项时进入 Command Code TUI；给出驱动选项时进入驱动模式。"
                exit 0;;
            -file|--file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                DRIVE_FILE="$2"; DRIVE_MODE=1; shift 2;;
            -time|--time)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                _ti_raw="$2"; DRIVE_MODE=1; shift 2;;
            --once) ONCE_MODE=1; DRIVE_MODE=1; shift;;
            --max-turns)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少回合数###" >&2; exit 64; fi
                MAX_TURNS_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --max-runtime)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                MAX_RUNTIME_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --stop-file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                STOP_FILE_ARG="$2"; DRIVE_MODE=1; shift 2;;
            --resume)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少 run id###" >&2; exit 64; fi
                RESUME_RUN_ID="$2"; shift 2;;
            -*) echo "###${_NAME}: ERROR: 未知参数 '$1'（用法见 ${_NAME} --help）###" >&2; exit 64;;
            *) POSITIONAL+=("$1"); shift;;
        esac
    done

    if (( ${#POSITIONAL[@]} > 0 )) && [[ -z "${MODEL_ENV_OVERRIDE}" && ${MODEL_FLAG_EXPLICIT} == 0 ]]; then
        MODEL_OVERRIDE="${POSITIONAL[0]}"; MODEL_EXPLICIT=1; MODEL_FROM_POSITIONAL=1
    fi
    if (( ${#POSITIONAL[@]} > 1 )) && [[ -z "${EFFORT_ENV_OVERRIDE}" && ${STRENGTH_FLAG_EXPLICIT} == 0 ]]; then
        EFFORT_OVERRIDE="${POSITIONAL[1]}"; STRENGTH_FROM_POSITIONAL=1
    fi
    if (( ${#POSITIONAL[@]} > 2 )); then echo "###${_NAME}: ERROR: 位置参数过多（最多为 [供应商] [模型] [强度]）###" >&2; exit 64; fi
    if [[ -n "${_ti_raw:-}" ]]; then
        if ! DRIVE_INTERVAL="$(_parse_interval "$_ti_raw")"; then echo "###${_NAME}: ERROR: --time '${_ti_raw}' 格式无效###" >&2; exit 64; fi
    fi
    unset _ti_raw
    [[ -n "${DRIVE_INTERVAL}" ]] || DRIVE_INTERVAL=30
    if ! MAX_TURNS_RAW="$(_parse_nonnegative_integer "$MAX_TURNS_RAW")"; then echo "###${_NAME}: ERROR: --max-turns 必须是非负整数###" >&2; exit 64; fi
    if ! MAX_RUNTIME_RAW="$(_parse_runtime_limit "$MAX_RUNTIME_RAW")"; then echo "###${_NAME}: ERROR: --max-runtime 格式无效###" >&2; exit 64; fi

    # 显式标记只反映用户输入；manifest 注入的途径虽然决定路由，但不改变两层默认的择序。
    local PROVIDER_EXPLICIT=0
    [[ -n "${PROVIDER_OVERRIDE}" ]] && PROVIDER_EXPLICIT=1
    # 恢复时沿用原 run 记录的 provider：命令行快捷词/环境变量仍是最高优先级，
    # 其次 manifest，最后才是配置默认值。否则恢复出来的模型会与端点分属不同供应商。
    if [[ -z "${PROVIDER_OVERRIDE}" && -n "${RESUME_RUN_ID}" ]]; then
        local _cc_resume_provider
        _cc_resume_provider="$(_agent_runtime_resume_manifest_value "${RESUME_RUN_ID}" provider || true)"
        [[ -z "${_cc_resume_provider}" ]] || PROVIDER_OVERRIDE="$(_provider_alias "${_cc_resume_provider}")"
    fi

    local _cc_provider="$(_provider_alias "${PROVIDER_OVERRIDE:-${_CFG_AGENTS_COMMANDCODE_PROVIDER:-commandcode-goat}}")"
    case "${_cc_provider}" in
        commandcode-goat|deepseek-pay|opencode-go|opencode-zen|opendesign-go|cli-proxy-api|cpa) ;;
        *)
            echo "###${_NAME}: ERROR: cm 仅支持途径 commandcode-goat（gt|tgo）/ deepseek-pay（pay）/ opencode-go（go|cgo）/ opencode-zen（zen）/ opendesign-go（dgo）/ cpa=cli-proxy-api（CLIProxyAPI），当前为 '${_cc_provider}'###" >&2
            exit 64;;
    esac
    local _cc_agent_model="${_CFG_AGENTS_COMMANDCODE_MODEL:-}"
    local _cc_provider_model="$(_cfg_provider_default_model "$_cc_provider" commandcode)"
    local _cc_model_label="（途径默认）"
    if [[ -n "${MODEL_OVERRIDE}" ]]; then MODEL_ID="${MODEL_OVERRIDE}"; _cc_model_label="（override）"
    elif (( PROVIDER_EXPLICIT )) && [[ -n "${_cc_provider_model}" ]]; then MODEL_ID="${_cc_provider_model}"
    elif [[ -n "${_cc_agent_model}" ]]; then MODEL_ID="${_cc_agent_model}"; _cc_model_label="（agent 默认）"
    else MODEL_ID="${_cc_provider_model}"; fi
    if [[ -z "${MODEL_ID}" ]]; then echo "###${_NAME}: ERROR: 途径 '${_cc_provider}' 未定义 commandcode 默认模型###" >&2; exit 64; fi
    local _cc_agent_effort="${_CFG_AGENTS_COMMANDCODE_STRENGTH:-}"
    local _cc_provider_effort="$(_cfg_provider_default_strength "$_cc_provider" commandcode)"
    if (( PROVIDER_EXPLICIT )) && [[ -n "${_cc_provider_effort}" ]]; then EFFORT="${_cc_provider_effort}"
    elif [[ -n "${_cc_agent_effort}" ]]; then EFFORT="${_cc_agent_effort}"
    else EFFORT="${_cc_provider_effort}"; fi
    [[ -n "${EFFORT}" ]] || EFFORT=max
    [[ -n "${EFFORT_OVERRIDE}" ]] && EFFORT="${EFFORT_OVERRIDE}"
    local _cc_assert_model_match=0
    (( MODEL_FROM_POSITIONAL )) && _cc_assert_model_match=1
    _agent_model_resolve_catalog commandcode "${_cc_provider}" "${MODEL_ID}" "${EFFORT}" "${_cc_assert_model_match}"
    local _cc_model_rc=$?
    if (( _cc_model_rc != 0 )); then exit "${_cc_model_rc}"; fi
    MODEL_ID="${AGENT_MODEL_RESOLVED_MODEL}"; EFFORT="${AGENT_MODEL_RESOLVED_STRENGTH}"
    if [[ "${_cc_provider}" != "commandcode-goat" ]]; then
        [[ "${MODEL_ID}" =~ ^(.*)\[[^]]+\]$ ]] && MODEL_ID="${BASH_REMATCH[1]}"
        case "${MODEL_ID}" in
            "${_cc_provider}"/*) ;;
            *) MODEL_ID="${_cc_provider}/${MODEL_ID}" ;;
        esac
    fi
    MODEL_NAME="${MODEL_ID}${_cc_model_label}"
    [[ "${AGENT_MODEL_RESOLVED_MATCH}" == "fuzzy" ]] && MODEL_NAME+="（模型匹配）"
    case "${PERMISSION_MODE}" in default|plan|accept-edits|yolo|dont-ask|standard|auto-accept|bypass) ;; *) echo "###${_NAME}: ERROR: 非法权限模式 '${PERMISSION_MODE}'###" >&2; exit 64;; esac

    local _runtime_mode=tui
    (( DRIVE_MODE )) && _runtime_mode=drive
    [[ -n "${RESUME_RUN_ID}" ]] && _runtime_mode=resume
    AGENT_ONCE="${ONCE_MODE}"
    AGENT_RUNTIME_PROVIDER="${_cc_provider}"
    AGENT_RUNTIME_REASONING="${EFFORT}"
    AGENT_RUNTIME_VARIANT=""
    AGENT_RUNTIME_GOAL_OBJECTIVE="${GOAL_OBJECTIVE}"
    _agent_runtime_start_or_resume commandcode "$MODEL_ID" "$_runtime_mode" \
        "${AGENT_ROLE:-solo-agent}" "${AGENT_TIER:-standard}" "${AGENT_POSTURE:-frontier-orchestrator}" \
        "$MAX_TURNS_RAW" "$MAX_RUNTIME_RAW" "$STOP_FILE_ARG" "$RESUME_RUN_ID" "$MODEL_EXPLICIT" 1 0 || exit $?
    MODEL_ID="${AGENT_RUNTIME_MODEL:-$MODEL_ID}"; EFFORT="${AGENT_RUNTIME_REASONING:-$EFFORT}"
    GOAL_OBJECTIVE="${AGENT_RUNTIME_GOAL_OBJECTIVE:-$GOAL_OBJECTIVE}"
    # 恢复后模型可能来自旧 manifest，横幅必须反映真正传给 CLI 的值。
    [[ -z "${RESUME_RUN_ID}" ]] || MODEL_NAME="${MODEL_ID}（恢复）"
    [[ -z "${RESUME_RUN_ID}" ]] ||
        _agent_runtime_resolve_session_identity commandcode "$RESUME_RUN_ID" || true
    _export_parent_context "${_cc_provider}" "${MODEL_ID}" "${EFFORT}"
    export AGENT_PARENT_PERMISSION_MODE="${PERMISSION_MODE}"
    _load_prompt

    local _configure_agent_root="${AGENT_CONFIGURE_ROOT:-$(_agent_runtime_configure_root)}" _git_root _workspace_root
    local -a _agent_config_dirs _workspace_skill_roots _SEEN_SKILL_PATHS=()
    _agent_config_dirs=("${_configure_agent_root}/skills" "${_configure_agent_root}/tools" "${_configure_agent_root}/hooks" "${_configure_agent_root}/plugins")
    _workspace_root="${_PWD}"
    if _git_root="$(git -C "${_PWD}" rev-parse --show-toplevel 2>/dev/null)"; then [[ -n "${_git_root}" ]] && _workspace_root="${_git_root}"; fi
    _workspace_skill_roots=("${_PWD}/skills" "${_PWD}/.codex/skills" "${_PWD}/.commandcode/skills")
    if [[ "${_workspace_root}" != "${_PWD}" ]]; then _workspace_skill_roots+=("${_workspace_root}/skills" "${_workspace_root}/.codex/skills" "${_workspace_root}/.commandcode/skills"); fi
    _append_agent_config_dirs "全局 Agent 配置目录（按需读取）" "${_agent_config_dirs[@]}"
    _append_skill_list "全局技能（${_agent_config_dirs[0]}）" "${_agent_config_dirs[0]}"
    _append_skill_list "当前工作目录技能（${_PWD}）" "${_workspace_skill_roots[@]}"
    unset _git_root _workspace_root
    _agent_runtime_append_prompt_contract "$_runtime_mode" "$MODEL_ID" "$EFFORT" ""

    if [[ "${_cc_provider}" == "commandcode-goat" ]]; then
        if [[ -n "${COMMANDCODE_GOAT_API_KEY:-}" ]]; then
            if [[ -n "${COMMAND_CODE_API_KEY:-}" && "${COMMAND_CODE_API_KEY}" != "${COMMANDCODE_GOAT_API_KEY}" ]]; then
                echo "###${_NAME}: warning: COMMAND_CODE_API_KEY 与 COMMANDCODE_GOAT_API_KEY 不一致，已按 gt 策略使用后者###" >&2
            fi
            export COMMAND_CODE_API_KEY="${COMMANDCODE_GOAT_API_KEY}"
        elif ! _commandcode_account_key_present; then
            echo "###${_NAME}: warning: 未找到 Command Code 账号凭据；请先 source ~/env-key.sh（COMMANDCODE_GOAT_API_KEY）或运行一次 command-code login，否则 CLI 会停在登录门###" >&2
        fi
    else
        local _cc_env_var _cc_env_name=""
        _cc_env_var="_CFG_PROVIDERS_$(_cfg_provider_key "${_cc_provider}")_ENV_KEY"
        _cc_env_name="${!_cc_env_var:-}"
        if [[ -n "${_cc_env_name}" ]]; then
            if [[ -n "${!_cc_env_name:-}" ]]; then
                export "${_cc_env_name}"
            else
                echo "###${_NAME}: warning: ${_cc_env_name} 未设置；请先 source ~/env-key.sh，否则 ${_cc_provider} 请求会 401###" >&2
            fi
        fi
        # BYOK 只替换模型通路，CLI 仍需 Command Code 账号凭据才会越过登录门。
        # COMMANDCODE_GOAT_API_KEY 本身就是账号级凭据（user_ 前缀），缺失时按 gt 同样的语义兜底。
        if ! _commandcode_account_key_present; then
            if [[ -n "${COMMANDCODE_GOAT_API_KEY:-}" ]]; then
                export COMMAND_CODE_API_KEY="${COMMANDCODE_GOAT_API_KEY}"
                echo "###${_NAME}: note: 未找到 Command Code 账号凭据，已用 COMMANDCODE_GOAT_API_KEY 作为账号认证（BYOK 模型请求仍走 ${_cc_provider}）###" >&2
            else
                echo "###${_NAME}: warning: 途径 '${_cc_provider}' 使用 BYOK，但未找到 Command Code 账号凭据；CLI 会停在登录门。请运行一次 command-code login，或在 ~/env-key.sh 设置 COMMAND_CODE_API_KEY###" >&2
            fi
        fi
    fi
    _commandcode_apply_statusline || echo "###${_NAME}: warning: statusline 配置未更新，继续使用现有 Command Code 配置###" >&2
    _commandcode_apply_providers || echo "###${_NAME}: warning: providers.json 未更新，继续使用现有 Command Code provider 配置###" >&2

    local _cc_trust="${_CFG_AGENTS_COMMANDCODE_TRUST:-true}" _cc_skip_onboarding="${_CFG_AGENTS_COMMANDCODE_SKIP_ONBOARDING:-true}"
    local -a _CC_PERMISSION_ARGS _CC_BASE_ARGS _CC_SKILL_ARGS _CC_ADD_DIR_ARGS=()
    local -a _CC_TRUST_ARGS=() _CC_SKIP_ARGS=() _CC_SEEN_DIRS=() _CC_SEEN_SKILLS=()
    case "${PERMISSION_MODE}" in
        yolo|bypass) _CC_PERMISSION_ARGS=(--yolo) ;;
        *) _CC_PERMISSION_ARGS=(--permission-mode "$PERMISSION_MODE") ;;
    esac
    case "${_cc_trust}" in false|0|off) ;; *) _CC_TRUST_ARGS+=(--trust);; esac
    case "${_cc_skip_onboarding}" in false|0|off) ;; *) _CC_SKIP_ARGS+=(--skip-onboarding);; esac
    _CC_BASE_ARGS=(--model "$MODEL_ID" --effort "$EFFORT" "${_CC_PERMISSION_ARGS[@]}" --no-auto-update)
    [[ -n "${GOAL_OBJECTIVE}" ]] && _CC_BASE_ARGS+=(--max-turns "$MAX_TURNS_RAW")
    _CC_BASE_ARGS+=("${_CC_TRUST_ARGS[@]}" "${_CC_SKIP_ARGS[@]}")
    for _dir in "${_agent_config_dirs[@]}" "${_workspace_skill_roots[@]}"; do
        [[ -d "$_dir" ]] || continue
        (( ${#_CC_SEEN_DIRS[@]} )) && _contains "$_dir" "${_CC_SEEN_DIRS[@]}" && continue
        _CC_SEEN_DIRS+=("$_dir")
        _CC_ADD_DIR_ARGS+=(--add-dir "$_dir")
    done
    for _dir in "${_agent_config_dirs[0]}" "${_workspace_skill_roots[@]}"; do
        [[ -d "$_dir" ]] || continue
        (( ${#_CC_SEEN_SKILLS[@]} )) && _contains "$_dir" "${_CC_SEEN_SKILLS[@]}" && continue
        _CC_SEEN_SKILLS+=("$_dir")
        _CC_SKILL_ARGS+=(--skill "$_dir")
    done
    unset _dir _CC_SEEN_DIRS _CC_SEEN_SKILLS

    # print (-p) 模式默认扣留 todo_write 等工具；长任务恢复至少保留待办跟踪，
    # 需要与 TUI 完全对齐时把 headless_tools_all 设为 true。
    local -a _CC_PRINT_ARGS=()
    local _cc_headless_tools="${_CFG_AGENTS_COMMANDCODE_HEADLESS_TOOLS:-todo_write}"
    local _cc_headless_tools_all="${_CFG_AGENTS_COMMANDCODE_HEADLESS_TOOLS_ALL:-false}"
    case "${_cc_headless_tools_all}" in
        true|1|yes|on) _CC_PRINT_ARGS+=(--tools-all) ;;
        *) [[ -z "${_cc_headless_tools}" ]] || _CC_PRINT_ARGS+=(--tools-enable "${_cc_headless_tools}") ;;
    esac
    local _cc_headless_max_turns="${_CFG_AGENTS_COMMANDCODE_HEADLESS_MAX_TURNS:-1000}"
    if ! _cc_headless_max_turns="$(_parse_nonnegative_integer "${_cc_headless_max_turns}")" ||
       [[ "${_cc_headless_max_turns}" == 0 ]]; then
        echo "###${_NAME}: ERROR: agents.commandcode.headless_max_turns 必须是正整数###" >&2
        exit 64
    fi
    # -p 默认 100 回合即退出 8；非 goal 的驱动/恢复显式放宽，避免长回合被截断。
    [[ -n "${GOAL_OBJECTIVE}" ]] || _CC_PRINT_ARGS+=(--max-turns "${_cc_headless_max_turns}")

    echo "============================================================"
    echo "  Command Code: ${MODEL_NAME} | effort=${EFFORT} | permission=${PERMISSION_MODE}"
    if [[ "${_cc_provider}" == "commandcode-goat" ]]; then
        echo "  provider: ${_cc_provider} | context=1000000"
    else
        echo "  provider: ${_cc_provider} (BYOK) | context=per-model"
    fi
    echo "  run: ${AGENT_RUN_ID}"
    echo "  log: ${LOG_FILE}"
    echo "  state: ${AGENT_MANIFEST_FILE}"
    if (( _SECURE )); then echo "  launcher: secure/HPC"; fi
    if (( DRIVE_MODE )); then
        echo "  drive mode: ON | interval=${DRIVE_INTERVAL}s | max-turns=${AGENT_MAX_TURNS} | max-runtime=${AGENT_MAX_RUNTIME}s"
    elif [[ -n "${RESUME_RUN_ID}" ]]; then
        echo "  mode: TUI resume | run=${RESUME_RUN_ID} | session=${AGENT_SESSION_ID:-${AGENT_RUN_ID}}"
    else
        echo "  mode: TUI interactive"
    fi
    [[ -n "${GOAL_OBJECTIVE}" ]] && echo "  goal: ${GOAL_OBJECTIVE} | native /goal | budget=${MAX_TURNS_RAW}"
    echo "============================================================"

    if (( ! DRIVE_MODE )); then
        local -a _CC_TUI_ARGS=("${_CC_BASE_ARGS[@]}" "${_CC_ADD_DIR_ARGS[@]}" "${_CC_SKILL_ARGS[@]}")
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            # 新 TUI run 以 run_id 作为 session 名称；旧 run 若未保存 session_id，
            # 可直接按该名称恢复，已反查到原生 id 时则优先使用原生 id。
            _CC_TUI_ARGS+=(--resume "${AGENT_SESSION_ID:-${AGENT_RUN_ID}}")
            [[ -z "${GOAL_OBJECTIVE}" ]] || _CC_TUI_ARGS+=("/goal ${GOAL_OBJECTIVE}")
        else
            local _cc_initial_prompt="$PROMPT"
            [[ -n "${GOAL_OBJECTIVE}" ]] && _cc_initial_prompt="/goal ${GOAL_OBJECTIVE}"
            _CC_TUI_ARGS+=(--name "$AGENT_RUN_ID" "$_cc_initial_prompt")
        fi
        local _cc_recovery_json='[]'
        if command -v python3 >/dev/null 2>&1; then
            local _cc_recovery_prompt="继续。上次回合因瞬时服务故障中断，请从原任务断点继续完成；不要重复已完成工作。"
            [[ -n "${GOAL_OBJECTIVE}" ]] && _cc_recovery_prompt="/goal ${GOAL_OBJECTIVE}"
            local -a _CC_RECOVERY_ARGS=(--session "{session_id}" --output-format json "${_CC_SKIP_ARGS[@]}" \
                "${_CC_TRUST_ARGS[@]}" --no-auto-update --model "$MODEL_ID" --effort "$EFFORT" \
                "${_CC_PERMISSION_ARGS[@]}" "${_CC_PRINT_ARGS[@]}" "${_CC_ADD_DIR_ARGS[@]}" "${_CC_SKILL_ARGS[@]}")
            [[ -n "${GOAL_OBJECTIVE}" ]] && _CC_RECOVERY_ARGS+=(--max-turns "$MAX_TURNS_RAW")
            _cc_recovery_json="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' \
                "$_COMMAND_CODE_BIN" -p "$_cc_recovery_prompt" "${_CC_RECOVERY_ARGS[@]}")"
        fi
        local _cc_idle_json='[]'
        if command -v python3 >/dev/null 2>&1; then
            local -a _CC_IDLE_ARGS=(--session "{session_id}" --output-format json "${_CC_SKIP_ARGS[@]}" \
                "${_CC_TRUST_ARGS[@]}" --no-auto-update --model "$MODEL_ID" --effort "$EFFORT" \
                "${_CC_PERMISSION_ARGS[@]}" "${_CC_PRINT_ARGS[@]}" "${_CC_ADD_DIR_ARGS[@]}" "${_CC_SKILL_ARGS[@]}")
            _cc_idle_json="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' \
                "$_COMMAND_CODE_BIN" -p "{message}" "${_CC_IDLE_ARGS[@]}")"
        fi
        _agent_runtime_turn_begin
        local _cc_tui_started=$SECONDS
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            AGENT_TUI_IDLE_COMMAND_JSON="$_cc_idle_json" \
                _agent_runtime_run_tui_watched commandcode "$_cc_recovery_json" \
                "$_COMMAND_CODE_BIN" "${_CC_TUI_ARGS[@]}" 2>>"${LOG_FILE}"
        else
            AGENT_TUI_IDLE_COMMAND_JSON="$_cc_idle_json" \
                _agent_runtime_run_tui_watched commandcode "$_cc_recovery_json" \
                "$_COMMAND_CODE_BIN" "${_CC_TUI_ARGS[@]}" 2>"${LOG_FILE}"
        fi
        local _run_rc=$?
        local _cc_tui_elapsed=$(( SECONDS - _cc_tui_started ))
        if (( _run_rc == 0 )); then _agent_runtime_turn_success; else _agent_runtime_turn_failure; fi
        local _cc_sid="$(_commandcode_lookup_session_id || true)"
        [[ -n "$_cc_sid" ]] && _agent_runtime_set_session "$_cc_sid" ""
        # TUI 的 stderr 落在日志里；启动即退出且日志含错误信号时回显，否则用户只看到空屏后秒退。
        if (( _run_rc != 0 )) || (( _cc_tui_elapsed < 5 )); then
            local _cc_tail=""
            _cc_tail="$(tail -n 5 "${LOG_FILE}" 2>/dev/null | sed -e 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r')"
            if (( _run_rc != 0 )) ||
               [[ "${_cc_tail}" =~ [Ee]rror|[Ff]ailed|[Rr]equires|[Nn]ot\ authenticated|[Ii]nvalid ]]; then
                if [[ -n "${_cc_tail//[[:space:]]/}" ]]; then
                    echo "###${_NAME}: command-code 退出码 ${_run_rc}（运行 ${_cc_tui_elapsed}s），日志尾部：###" >&2
                    printf '%s\n' "${_cc_tail}" | sed 's/^/  /' >&2
                fi
            fi
        fi
        echo "logs -> ${LOG_FILE}"
        return "${_run_rc}"
    fi

    if _agent_runtime_stop_file_requested; then echo "logs -> ${LOG_FILE}"; return 0; fi
    local _cc_sid="${AGENT_SESSION_ID:-}" _cc_rc=0 _cc_text=""
    local -a _CC_RESUME_BASE=(--output-format json "${_CC_SKIP_ARGS[@]}" "${_CC_TRUST_ARGS[@]}" --no-auto-update --model "$MODEL_ID" --effort "$EFFORT" "${_CC_PERMISSION_ARGS[@]}" "${_CC_PRINT_ARGS[@]}" "${_CC_ADD_DIR_ARGS[@]}" "${_CC_SKILL_ARGS[@]}")
    [[ -n "${GOAL_OBJECTIVE}" ]] && _CC_RESUME_BASE+=(--max-turns "$MAX_TURNS_RAW")
    if [[ -z "${RESUME_RUN_ID}" ]]; then
        _agent_runtime_turn_begin
        local _cc_initial_prompt="$PROMPT"
        [[ -n "${GOAL_OBJECTIVE}" ]] && _cc_initial_prompt="/goal ${GOAL_OBJECTIVE}"
        if "$_COMMAND_CODE_BIN" -p "$_cc_initial_prompt" "${_CC_BASE_ARGS[@]}" "${_CC_ADD_DIR_ARGS[@]}" "${_CC_SKILL_ARGS[@]}" "${_CC_PRINT_ARGS[@]}" --output-format json >>"${LOG_FILE}" 2>&1; then _cc_rc=0; else _cc_rc=$?; fi
        if (( _cc_rc != 0 )); then
            _agent_runtime_turn_failure
            echo "###${_NAME}: ERROR: prompt 回合失败（退出码 ${_cc_rc}），驱动终止###" >&2
            exit "${_cc_rc}"
        fi
        _agent_runtime_turn_success
        _cc_sid="$(_commandcode_extract_session_id "$LOG_FILE" 2>/dev/null || true)"
        if [[ -z "$_cc_sid" ]]; then echo "###${_NAME}: ERROR: 无法从 ${LOG_FILE} 提取 sessionId，驱动终止###" >&2; exit 1; fi
        _agent_runtime_set_session "$_cc_sid" ""
    elif [[ -z "$_cc_sid" ]]; then
        echo "###${_NAME}: ERROR: 可恢复会话没有 session_id，驱动终止###" >&2
        exit 1
    fi
    if [[ -n "${GOAL_OBJECTIVE}" && -n "${RESUME_RUN_ID}" ]]; then
        _cc_text="/goal ${GOAL_OBJECTIVE}"
    fi
    if [[ -n "${DRIVE_FILE}" ]]; then
        if [[ ! -r "${DRIVE_FILE}" ]]; then echo "###${_NAME}: ERROR: --file '${DRIVE_FILE}' 不存在或不可读###" >&2; exit 64; fi
        _cc_text="$(tr -d '\r' < "$DRIVE_FILE")"
    fi
    # 恢复型 once 必须有实际回合内容：--resume 且既无 /goal 也无 -file 时补发「继续」，
    # 与 cl/op/co 的 headless 行为一致。否则会静默跳过回合却把 run 标记为 finished，
    # 让自动恢复链得到假成功且无法重试。新建 run 的首个 prompt 回合已在上面执行，不补发。
    if (( ONCE_MODE )) && [[ -n "${RESUME_RUN_ID}" && -z "${_cc_text}" ]]; then
        _cc_text="继续"
    fi
    if (( ONCE_MODE )); then
        if [[ -n "${_cc_text}" ]]; then
            _agent_runtime_turn_begin
            if "$_COMMAND_CODE_BIN" -p "$_cc_text" --session "$_cc_sid" "${_CC_RESUME_BASE[@]}" >>"${LOG_FILE}" 2>&1; then _agent_runtime_turn_success; else _cc_rc=$?; _agent_runtime_turn_failure; fi
        fi
        if (( _cc_rc == 0 )); then _agent_runtime_mark finished "once 模式"; fi
        _commandcode_capture_dispatch_result "${LOG_FILE}"
        echo "logs -> ${LOG_FILE}"
        return "${_cc_rc}"
    fi
    local _nudges=0 _fails=0
    if [[ -n "${_cc_text}" ]]; then
        _agent_runtime_turn_begin
        if "$_COMMAND_CODE_BIN" -p "$_cc_text" --session "$_cc_sid" "${_CC_RESUME_BASE[@]}" >>"${LOG_FILE}" 2>&1; then _agent_runtime_turn_success; _nudges=$((_nudges + 1)); else _agent_runtime_turn_failure; _fails=$((_fails + 1)); fi
        _cc_text=""
    fi
    while :; do
        _agent_runtime_should_stop "$_nudges" && break
        sleep "$DRIVE_INTERVAL"
        _agent_runtime_should_stop "$_nudges" && break
        _agent_runtime_turn_begin
        if "$_COMMAND_CODE_BIN" -p "继续" --session "$_cc_sid" "${_CC_RESUME_BASE[@]}" >>"${LOG_FILE}" 2>&1; then
            _agent_runtime_turn_success; _nudges=$((_nudges + 1)); _fails=0
            echo "---- drive: 继续 #${_nudges} ok $(date "+%F-%T") ----"
        else
            _cc_rc=$?; _agent_runtime_turn_failure; _fails=$((_fails + 1))
            echo "###${_NAME}: warning: 继续发送失败 ${_fails}/3（退出码 ${_cc_rc}）###" >&2
            if (( _fails >= 3 )); then _agent_runtime_mark blocked "连续 3 次继续失败" "${_cc_rc}"; echo "logs -> ${LOG_FILE}"; return 1; fi
        fi
    done
    echo "logs -> ${LOG_FILE}"
    return 0
}

# =====================================================================
# Claude Code 分支（cl/cls）：TUI 或 -p/--resume 驱动链；模型旗标与 op/co 一致
# =====================================================================
run_claude() {
    local _CLAUDE_BIN="${CLAUDE_BIN:-}"
    if (( _SECURE )) && [[ -z "${_CLAUDE_BIN}" && -n "${_CFG_AGENTS_CLAUDE_SECURE_BINARY:-}" ]]; then
        # HPC/secure 变体：优先使用 agent-custom.json 的 agents.claude.secure_binary 部署路径，
        # 缺失时由 _prepare_secure_binary 从 PATH 中的 claude 完整复制（非符号链接）
        _CLAUDE_BIN="$(_prepare_secure_binary claude "${_CFG_AGENTS_CLAUDE_SECURE_BINARY}" CLAUDE_BIN)" || exit $?
    fi
    if [[ -z "${_CLAUDE_BIN}" ]]; then
        _CLAUDE_BIN="$(command -v claude 2>/dev/null || true)"
    fi
    if [[ -z "${_CLAUDE_BIN}" ]]; then
        # 环境里还没装：按 agent 系列约定运行部署内安装脚本，再重新探测一次
        _agent_runtime_ensure_agent claude || true
        _CLAUDE_BIN="$(_agent_runtime_locate_binary claude)" || _CLAUDE_BIN=""
    fi
    if [[ -z "${_CLAUDE_BIN}" ]]; then
        echo "###${_NAME}: ERROR: 未找到 claude，请安装 Claude Code 或设置 CLAUDE_BIN###" >&2
        exit 127
    fi

    # ---- 途径设置与 --settings 生成在模型选择之后执行（供应商快捷词需要先解析） ----

    # 与 co 相同的注入：全局 agent 配置目录 + skill 清单
    local _configure_agent_root="${AGENT_CONFIGURE_ROOT:-$(_agent_runtime_configure_root)}" _git_root _workspace_root
    local -a _agent_config_dirs _workspace_skill_roots _SEEN_SKILL_PATHS=()
    _agent_config_dirs=(
        "${_configure_agent_root}/skills"
        "${_configure_agent_root}/tools"
        "${_configure_agent_root}/hooks"
        "${_configure_agent_root}/plugins"
    )
    _workspace_root="${_PWD}"
    if _git_root="$(git -C "${_PWD}" rev-parse --show-toplevel 2>/dev/null)"; then
        [[ -n "${_git_root}" ]] && _workspace_root="${_git_root}"
    fi
    _workspace_skill_roots=(
        "${_PWD}/skills"
        "${_PWD}/.codex/skills"
    )
    if [[ "${_workspace_root}" != "${_PWD}" ]]; then
        _workspace_skill_roots+=(
            "${_workspace_root}/skills"
            "${_workspace_root}/.codex/skills"
        )
    fi
    # dirs/skills 注入在 _load_prompt 之后执行（_load_prompt 会重置 PROMPT）

    # ---- 参数解析：模型/途径覆盖 + 无人值守驱动选项 ----
    # 用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [-file PATH] [-time DUR]
    #   --model MODEL     : 直接指定模型 ID；也可用 CLAUDE_MODEL 环境变量覆盖。
    #                       未指定时按两层默认取（显式选途径时途径默认优先，否则 agent 自身默认优先）：
    #                       providers.<途径>.default_models.claude 与 agents.claude.model 互为一层，高优先层缺值回退另一层。
    #   -file/--file PATH : 驱动模式——prompt 回合完成后以文件内容为第一条指令，
    #                       之后每 --time 间隔向同一会话发送「继续」，直至 Ctrl+C 或连续 3 次失败
    #   -time/--time DUR  : 「继续」发送间隔，纯数字=秒；支持 s/m/h 后缀（如 30s/5m/2h），默认 30s
    # 不给驱动选项时保持原有 TUI 交互模式不变
    local MODEL_OVERRIDE="${CLAUDE_MODEL:-}"
    local MODEL_ENV_OVERRIDE="${MODEL_OVERRIDE}"
    local CLAUDE_STRENGTH_OVERRIDE=""
    local CLAUDE_STRENGTH_ENV_OVERRIDE=""
    local PROVIDER_OVERRIDE="${CLAUDE_PROVIDER:-}"
    local MODEL_ID MODEL_NAME DRIVE_FILE="" DRIVE_INTERVAL="" DRIVE_MODE=0
    local MODEL_EXPLICIT=0 MODEL_FLAG_EXPLICIT=0 STRENGTH_FLAG_EXPLICIT=0
    local MODEL_FROM_POSITIONAL=0 STRENGTH_FROM_POSITIONAL=0
    local -a POSITIONAL=()
    local MAX_TURNS_RAW="${AGENT_MAX_TURNS:-100}"
    local MAX_RUNTIME_RAW="${AGENT_MAX_RUNTIME:-0}"
    local STOP_FILE_ARG="${AGENT_STOP_PATH:-}"
    local RESUME_RUN_ID="${AGENT_RESUME_RUN_ID:-}"
    local ONCE_MODE="${AGENT_ONCE:-0}"
    [[ -n "${MODEL_OVERRIDE}" ]] && MODEL_EXPLICIT=1
    while (( $# )); do
        case "$1" in
            pay|go|cgo|gt|tgo|dgo|zen|opencode-zen|cpa|cli-proxy-api|deepseek-pay|opencode-go|commandcode-goat|opendesign-go)
                PROVIDER_OVERRIDE="$(_provider_alias "$1")"; shift;;
            --model)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少模型参数###" >&2; exit 64; fi
                MODEL_OVERRIDE="$2"; MODEL_EXPLICIT=1; MODEL_FLAG_EXPLICIT=1; shift 2;;
            --help)
                echo "用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [-file PATH] [-time DUR]"
                echo "供应商快捷词: pay=deepseek-pay / go|cgo=opencode-go / zen=opencode-zen / gt|tgo=commandcode-goat / dgo=opendesign-go / cpa=cli-proxy-api（CLIProxyAPI）（如 ${_NAME} tgo）。"
                echo "位置参数: [供应商] [模型] [强度] 均可省略；支持不完整模型名匹配与过高强度顺延。"
                echo "模型: 两层默认——显式选途径（快捷词或 CLAUDE_PROVIDER 环境变量）时优先取 providers.<途径>.default_models.claude，否则优先取 agents.claude.model，缺值回退另一层；--model/CLAUDE_MODEL 直接覆盖。"
                echo "恢复: --resume RUN_ID 单独使用时进入原生 Claude TUI 恢复；与 --once/-time/--max-turns 等驱动选项同用时进入 headless 驱动。"
                echo "不给驱动选项时进入 Claude TUI，给出驱动选项时进入驱动模式。"
                exit 0;;
            -file|--file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                DRIVE_FILE="$2"; DRIVE_MODE=1; shift 2;;
            -time|--time)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                _ti_raw="$2"; DRIVE_MODE=1; shift 2;;
            --once)
                ONCE_MODE=1; DRIVE_MODE=1; shift;;
            --max-turns)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少回合数###" >&2; exit 64; fi
                MAX_TURNS_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --max-runtime)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                MAX_RUNTIME_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --stop-file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                STOP_FILE_ARG="$2"; DRIVE_MODE=1; shift 2;;
            --resume)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少 run id###" >&2; exit 64; fi
                RESUME_RUN_ID="$2"; shift 2;;
            -*)
                echo "###${_NAME}: ERROR: 未知参数 '$1'（用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [-file PATH] [-time 30s]）###" >&2
                exit 64;;
            *)
                if (( ${#POSITIONAL[@]} >= 2 )); then
                    echo "###${_NAME}: ERROR: 位置参数过多 '$1'（最多为 [供应商] [模型] [强度]）###" >&2
                    exit 64
                fi
                POSITIONAL+=("$1")
                shift
                ;;
        esac
    done
    if (( ${#POSITIONAL[@]} > 0 )) && [[ -z "${MODEL_ENV_OVERRIDE}" && ${MODEL_FLAG_EXPLICIT} == 0 ]]; then
        MODEL_OVERRIDE="${POSITIONAL[0]}"
        MODEL_EXPLICIT=1
        MODEL_FROM_POSITIONAL=1
    fi
    if (( ${#POSITIONAL[@]} > 1 )) && [[ -z "${CLAUDE_STRENGTH_ENV_OVERRIDE}" && ${STRENGTH_FLAG_EXPLICIT} == 0 ]]; then
        CLAUDE_STRENGTH_OVERRIDE="${POSITIONAL[1]}"
        STRENGTH_FROM_POSITIONAL=1
    fi
    if [[ -n "${_ti_raw:-}" ]]; then
        if ! DRIVE_INTERVAL="$(_parse_interval "${_ti_raw}")"; then
            echo "###${_NAME}: ERROR: --time '${_ti_raw}' 格式无效（示例: 30 / 30s / 5m / 2h）###" >&2
            exit 64
        fi
    fi
    unset _ti_raw
    [[ -n "${DRIVE_INTERVAL}" ]] || DRIVE_INTERVAL=30
    if ! MAX_TURNS_RAW="$(_parse_nonnegative_integer "${MAX_TURNS_RAW}")"; then
        echo "###${_NAME}: ERROR: --max-turns '${MAX_TURNS_RAW}' 必须是非负整数###" >&2
        exit 64
    fi
    if ! MAX_RUNTIME_RAW="$(_parse_runtime_limit "${MAX_RUNTIME_RAW}")"; then
        echo "###${_NAME}: ERROR: --max-runtime '${MAX_RUNTIME_RAW}' 格式无效（示例: 0 / 30 / 5m / 2h）###" >&2
        exit 64
    fi

    # ---- 途径设置：Anthropic 兼容端点与 key 均取自 agent-config.json/agent-custom.json ----
    # 端点与 baseline 环境变量无条件覆盖外部同名变量；ANTHROPIC_AUTH_TOKEN 取自途径 env_key 环境变量。
    # 途径来自命令行快捷词（pay/go/cgo/gt/tgo/dgo）、CLAUDE_PROVIDER 环境变量或个性化配置 agents.claude.provider。
    # 环境变量值同样过别名规整，使 CLAUDE_PROVIDER=go 等价于命令行快捷词 go。
    # 显式标记只反映用户输入；manifest 注入的途径决定路由，但不改变两层默认的择序。
    local PROVIDER_EXPLICIT=0
    if [[ -n "${PROVIDER_OVERRIDE}" ]]; then PROVIDER_EXPLICIT=1; fi
    # 恢复时沿用原 run 记录的 provider（命令行/环境变量优先级最高，其次 manifest）。
    if [[ -z "${PROVIDER_OVERRIDE}" && -n "${RESUME_RUN_ID}" ]]; then
        local _cl_resume_provider
        _cl_resume_provider="$(_agent_runtime_resume_manifest_value "${RESUME_RUN_ID}" provider || true)"
        [[ -z "${_cl_resume_provider}" ]] || PROVIDER_OVERRIDE="$(_provider_alias "${_cl_resume_provider}")"
    fi
    local _cl_provider="$(_provider_alias "${PROVIDER_OVERRIDE:-${_CFG_AGENTS_CLAUDE_PROVIDER}}")"
    if [[ -z "${_cl_provider}" ]]; then
        echo "###${_NAME}: ERROR: 未指定途径（命令行快捷词 pay|go|cgo|gt|tgo|dgo、CLAUDE_PROVIDER 环境变量或 agent-custom.json agents.claude.provider）###" >&2
        exit 64
    fi
    local _CL_PERMISSION_MODE="${_CFG_AGENTS_CLAUDE_PERMISSION_MODE:-auto}"
    local _cl_pkey _cl_var _cl_key_name _cl_key=""
    _cl_pkey="$(_cfg_provider_key "${_cl_provider}")"
    _cl_var="_CFG_PROVIDERS_${_cl_pkey}_ANTHROPIC_BASE_URL"
    ANTHROPIC_BASE_URL="${!_cl_var:-}"
    if [[ -z "${ANTHROPIC_BASE_URL}" ]]; then
        echo "###${_NAME}: ERROR: 途径 '${_cl_provider}' 未定义 anthropic_base_url，cl 无法使用该途径（见 agent-config.json / agent-custom.json）###" >&2
        exit 64
    fi
    _cl_var="_CFG_PROVIDERS_${_cl_pkey}_ENV_KEY"
    _cl_key_name="${!_cl_var:-}"
    _cl_var="_CFG_PROVIDERS_${_cl_pkey}_BASE_URL"
    local _cl_bridge_upstream="${!_cl_var:-}"
    _cl_var="_CFG_PROVIDERS_${_cl_pkey}_CLAUDE_BRIDGE_AUTH"
    local CLAUDE_BRIDGE_AUTH="${CLAUDE_BRIDGE_AUTH:-${!_cl_var:-bearer}}"
    export ANTHROPIC_BASE_URL

    # 模型选择（两层默认：显式选途径时 providers 层优先，否则 agent 层优先；高优先层缺值回退另一层）：
    #   1) --model/CLAUDE_MODEL 显式覆盖；
    #   2) 显式途径时取 providers.<途径>.default_models.claude，缺省回退 agents.claude.model；
    #   3) 途径来自 agents.claude.provider 时取 agents.claude.model，缺省回退途径默认模型。
    # 两层皆空时启动报错，避免模型与端点脱钩。
    local _cl_agent_model="${_CFG_AGENTS_CLAUDE_MODEL:-}"
    local _cl_provider_model
    _cl_provider_model="$(_cfg_provider_default_model "${_cl_provider}" claude)"
    local _cl_model_label="（途径默认）"
    if [[ -n "${MODEL_OVERRIDE}" ]]; then
        MODEL_ID="${MODEL_OVERRIDE}"
        _cl_model_label="（override）"
    elif (( PROVIDER_EXPLICIT )) && [[ -n "${_cl_provider_model}" ]]; then
        MODEL_ID="${_cl_provider_model}"
    elif [[ -n "${_cl_agent_model}" ]]; then
        MODEL_ID="${_cl_agent_model}"
        _cl_model_label="（agent 默认）"
    else
        MODEL_ID="${_cl_provider_model}"
    fi
    if [[ -z "${MODEL_ID}" ]]; then
        echo "###${_NAME}: ERROR: 途径 '${_cl_provider}' 未定义 claude 默认模型（见 agent-custom.json agents.claude.model 或 providers.${_cl_provider}.default_models.claude）###" >&2
        exit 64
    fi
    MODEL_NAME="${MODEL_ID}${_cl_model_label}"
    # 强度选择（与模型同两层优先级；cl 无强度覆盖入口，故无 override 槽）：
    #   显式途径时 providers.<途径>.default_strengths.claude 优先，否则 agent 层优先；
    #   agent 层内部顺序不变：agents.claude.strength > 旧键 agents.claude.env.CLAUDE_CODE_EFFORT_LEVEL；
    #   高优先层缺值回退另一层，皆空则 max（内置兜底）。
    local CLAUDE_STRENGTH=""
    local _cl_agent_strength="${_CFG_AGENTS_CLAUDE_STRENGTH:-}"
    [[ -n "${_cl_agent_strength}" ]] || _cl_agent_strength="${_CFG_AGENTS_CLAUDE_ENV_CLAUDE_CODE_EFFORT_LEVEL:-}"
    local _cl_provider_strength
    _cl_provider_strength="$(_cfg_provider_default_strength "${_cl_provider}" claude)"
    if (( PROVIDER_EXPLICIT )) && [[ -n "${_cl_provider_strength}" ]]; then
        CLAUDE_STRENGTH="${_cl_provider_strength}"
    elif [[ -n "${_cl_agent_strength}" ]]; then
        CLAUDE_STRENGTH="${_cl_agent_strength}"
    else
        CLAUDE_STRENGTH="${_cl_provider_strength}"
    fi
    [[ -n "${CLAUDE_STRENGTH}" ]] || CLAUDE_STRENGTH="max"
    [[ -n "${CLAUDE_STRENGTH_OVERRIDE}" ]] && CLAUDE_STRENGTH="${CLAUDE_STRENGTH_OVERRIDE}"
    local _cl_assert_model_match=0
    (( MODEL_FROM_POSITIONAL )) && _cl_assert_model_match=1
    _agent_model_resolve_catalog claude "${_cl_provider}" "${MODEL_ID}" "${CLAUDE_STRENGTH}" "${_cl_assert_model_match}"
    _cl_model_rc=$?
    if (( _cl_model_rc != 0 )); then
        exit "${_cl_model_rc}"
    fi
    MODEL_ID="${AGENT_MODEL_RESOLVED_MODEL}"
    CLAUDE_STRENGTH="${AGENT_MODEL_RESOLVED_STRENGTH}"
    if [[ "${AGENT_MODEL_RESOLVED_MATCH}" == "fuzzy" ]]; then
        MODEL_NAME="${MODEL_ID}${_cl_model_label}（模型匹配）"
    else
        MODEL_NAME="${MODEL_ID}${_cl_model_label}"
    fi
    if [[ -z "${AGENT_MODEL_RESOLVED_CLAUDE_BRIDGE_PROTOCOL}" &&
          -n "${AGENT_MODEL_RESOLVED_CLAUDE_WIRE_API}" &&
          "${AGENT_MODEL_RESOLVED_CLAUDE_WIRE_API}" != "messages" ]]; then
        local _cl_provider_hint="${_cl_provider}"
        case "${_cl_provider}" in
            deepseek-pay) _cl_provider_hint=pay;;
            opencode-go) _cl_provider_hint=cgo;;
            commandcode-goat) _cl_provider_hint=tgo;;
            opendesign-go) _cl_provider_hint=dgo;;
            cli-proxy-api|cpa) _cl_provider_hint=cpa;;
            opencode-zen|zen) _cl_provider_hint=zen;;
        esac
        echo "###${_NAME}: ERROR: 模型 '${MODEL_ID}' 不支持 Claude 的 Anthropic Messages 协议：${AGENT_MODEL_RESOLVED_CLAUDE_UNSUPPORTED_REASON:-该模型不支持 /v1/messages}###" >&2
        echo "###${_NAME}: hint: 请改用 'op ${_cl_provider_hint} ${MODEL_ID}'，OpenCode 会按模型能力选择 /chat/completions 或 /messages###" >&2
        exit 64
    fi
    if [[ -n "${AGENT_MODEL_RESOLVED_CLAUDE_BRIDGE_PROTOCOL}" ]]; then
        local _cl_bridge_target="${CLAUDE_BRIDGE_UPSTREAM_BASE:-${_cl_bridge_upstream}}"
        _start_protocol_bridge \
            "${AGENT_MODEL_RESOLVED_CLAUDE_BRIDGE_PROTOCOL}" \
            "${_cl_bridge_target}" \
            "${_cl_key_name}" \
            "${CLAUDE_BRIDGE_AUTH}" || exit $?
        ANTHROPIC_BASE_URL="http://127.0.0.1:${_BRIDGE_PORT}"
        export ANTHROPIC_BASE_URL
    fi
    # 状态栏（与 co 同款的通用 statusline 配置，经 agent-statusline.sh 渲染）
    export AGENT_STATUSLINE_SEGMENTS="${_CFG_STATUSLINE_SEGMENTS:-[]}"
    export AGENT_STATUSLINE_USE_COLORS="${_CFG_STATUSLINE_USE_COLORS:-true}"
    export AGENT_PERMISSION_MODE="${_CL_PERMISSION_MODE}"
    local -a _cl_env_keys=(
        ANTHROPIC_MODEL ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL
        ANTHROPIC_DEFAULT_HAIKU_MODEL CLAUDE_CODE_SUBAGENT_MODEL
        CLAUDE_CODE_EFFORT_LEVEL CLAUDE_CODE_AUTO_COMPACT_WINDOW DISABLE_AUTOUPDATER
    )
    local _cl_env_key _cl_env_value
    for _cl_env_key in "${_cl_env_keys[@]}"; do
        _cl_var="_CFG_AGENTS_CLAUDE_ENV_${_cl_env_key}"
        _cl_env_value="${!_cl_var:-}"
        if [[ -n "${_cl_env_value}" ]]; then
            # 模型类 env 值同样要走模型解析：配置里可能写简写（如 deepseek-flash），
            # 直接原样下发会让供应商报 ModelNotInGo。只解析模型名，强度类变量不动。
            case "${_cl_env_key}" in
                ANTHROPIC_MODEL|ANTHROPIC_DEFAULT_OPUS_MODEL|\
                ANTHROPIC_DEFAULT_SONNET_MODEL|ANTHROPIC_DEFAULT_HAIKU_MODEL|\
                CLAUDE_CODE_SUBAGENT_MODEL)
                    _agent_model_resolve_catalog claude "${_cl_provider}" \
                        "${_cl_env_value}" "${CLAUDE_STRENGTH}" 0
                    _cl_env_value="${AGENT_MODEL_RESOLVED_MODEL}"
                    ;;
            esac
            printf -v "${_cl_env_key}" '%s' "${_cl_env_value}"
            export "${_cl_env_key}"
        else
            unset "${_cl_env_key}"
        fi
    done
    unset _cl_env_key _cl_env_value
    # ANTHROPIC_MODEL 与最终模型保持一致（快捷词/两层默认切换模型时同步 env 与 --settings）；
    # OPUS/SONNET 别名未在 agents.claude.env 显式配置时同样跟随最终模型，避免切换途径后残留旧模型
    ANTHROPIC_MODEL="${MODEL_ID}"
    export ANTHROPIC_MODEL
    if [[ -z "${_CFG_AGENTS_CLAUDE_ENV_ANTHROPIC_DEFAULT_OPUS_MODEL:-}" ]]; then
        ANTHROPIC_DEFAULT_OPUS_MODEL="${MODEL_ID}"
        export ANTHROPIC_DEFAULT_OPUS_MODEL
    fi
    if [[ -z "${_CFG_AGENTS_CLAUDE_ENV_ANTHROPIC_DEFAULT_SONNET_MODEL:-}" ]]; then
        ANTHROPIC_DEFAULT_SONNET_MODEL="${MODEL_ID}"
        export ANTHROPIC_DEFAULT_SONNET_MODEL
    fi
    # 强度落地：CLAUDE_CODE_EFFORT_LEVEL 取解析结果（覆盖外部/旧配置同名变量）
    printf -v CLAUDE_CODE_EFFORT_LEVEL '%s' "${CLAUDE_STRENGTH}"
    export CLAUDE_CODE_EFFORT_LEVEL
    # 认证头：多数 Anthropic 兼容端点接受 Authorization: Bearer（ANTHROPIC_AUTH_TOKEN），
    # 少数（如 opencode-go）只认 x-api-key（ANTHROPIC_API_KEY）；由途径的 anthropic_auth 选择
    # （取值 api_key / auth_token，缺省 auth_token）。另一认证变量显式清除，避免残留旧值抢占。
    _cl_var="_CFG_PROVIDERS_${_cl_pkey}_ANTHROPIC_AUTH"
    if [[ "${!_cl_var:-auth_token}" == "api_key" ]]; then
        _cl_auth_var="ANTHROPIC_API_KEY"
        _cl_auth_other="ANTHROPIC_AUTH_TOKEN"
    else
        _cl_auth_var="ANTHROPIC_AUTH_TOKEN"
        _cl_auth_other="ANTHROPIC_API_KEY"
    fi
    [[ -n "${_cl_key_name}" ]] && _cl_key="${!_cl_key_name:-}"
    # apiKeyHelper 在独立子进程中执行，必须确保原始 key 变量已导出（父 shell 可能只定义未 export）。
    if [[ -n "${_cl_key}" && -n "${_cl_key_name}" && "${_cl_key_name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        export "${_cl_key_name}"
    fi
    if [[ -n "${_cl_key}" ]]; then
        printf -v "${_cl_auth_var}" '%s' "${_cl_key}"
        export "${_cl_auth_var}"
        unset "${_cl_auth_other}"
    else
        unset "${_cl_auth_var}" "${_cl_auth_other}"
        echo "###${_NAME}: warning: 未设置 ${_cl_key_name:-途径 key 环境变量}，${_cl_auth_var} 已清除，Claude Code 可能无法认证###" >&2
    fi

    # 用户级 settings.json 的 env 块（如 cc-switch 遗留的 ANTHROPIC_BASE_URL）优先级高于进程环境变量，
    # 因此再生成只读私有临时设置文件并经 CLI --settings 注入（优先级高于用户/项目设置）；退出时清理。
    _CLAUDE_SETTINGS_TMP="$(mktemp "${AGENT_SCRATCH_ROOT:-${TMPDIR:-/tmp}}/claude-settings.XXXXXX")" || {
        echo "###${_NAME}: ERROR: 无法创建 claude --settings 临时文件###" >&2
        exit 1
    }
    chmod 600 "${_CLAUDE_SETTINGS_TMP}"
    # 两个认证键都显式写入（生效的带值、另一个为空串），以覆盖用户级 settings.json 里可能遗留的旧 token
    # （如 PROXY_MANAGED）或另一种认证头的残留值，避免误导性 401
    if [[ "${_cl_auth_var}" == "ANTHROPIC_API_KEY" ]]; then
        _claude_token_fragment=",\"ANTHROPIC_API_KEY\":\"$(_json_escape "${ANTHROPIC_API_KEY:-}")\",\"ANTHROPIC_AUTH_TOKEN\":\"\""
    else
        _claude_token_fragment=",\"ANTHROPIC_AUTH_TOKEN\":\"$(_json_escape "${ANTHROPIC_AUTH_TOKEN:-}")\",\"ANTHROPIC_API_KEY\":\"\""
    fi
    # Claude Code TUI 只在 ANTHROPIC_API_KEY 已获用户批准时使用它，否则回退 OAuth/keychain；
    # keychain 锁定时表现为 “Not logged in”。apiKeyHelper 不受该审批状态约束，且 settings 中
    # 只保存环境变量名，不重复保存密钥。
    local _claude_helper_fragment="" _printenv_bin=""
    if [[ "${_cl_auth_var}" == "ANTHROPIC_API_KEY" && -n "${_cl_key_name}" && -n "${_cl_key}" &&
          "${_cl_key_name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        _printenv_bin="$(command -v printenv 2>/dev/null || true)"
        _printenv_bin="${_printenv_bin:-printenv}"
        _claude_helper_fragment=",\"apiKeyHelper\":\"$(_json_escape "${_printenv_bin} ${_cl_key_name}")\""
    fi
    # env 块由 _cl_env_keys 动态生成（未配置的键省略，含 DISABLE_AUTOUPDATER 等）
    local _claude_env_fragment="" _cl_frag_key _cl_frag_value
    for _cl_frag_key in "${_cl_env_keys[@]}"; do
        _cl_frag_value="${!_cl_frag_key:-}"
        [[ -n "${_cl_frag_value}" ]] || continue
        _claude_env_fragment+=",\"$(_json_escape "${_cl_frag_key}")\":\"$(_json_escape "${_cl_frag_value}")\""
    done
    unset _cl_frag_key _cl_frag_value
    # statusLine 命令路径加引号（路径含空格可用；Windows 经 Git Bash 执行时须用正斜杠）
    _claude_statusline_cmd="\"$(_json_escape "${_PATH}/agent-statusline.sh")\""
    {
        printf '{"env":{"ANTHROPIC_BASE_URL":"%s"%s%s}%s,"statusLine":{"type":"command","command":"%s"}}\n' \
            "$(_json_escape "${ANTHROPIC_BASE_URL}")" \
            "${_claude_env_fragment}" "${_claude_token_fragment}" \
            "${_claude_helper_fragment}" \
            "$(_json_escape "${_claude_statusline_cmd}")"
    } > "${_CLAUDE_SETTINGS_TMP}"
    unset _claude_token_fragment _claude_env_fragment _claude_helper_fragment _claude_statusline_cmd \
        _printenv_bin _cl_auth_var _cl_auth_other

    local _runtime_mode=tui
    (( DRIVE_MODE )) && _runtime_mode=drive
    [[ -n "${RESUME_RUN_ID}" ]] && _runtime_mode=resume
    AGENT_ONCE="${ONCE_MODE}"
    AGENT_RUNTIME_PROVIDER="${_cl_provider}"
    AGENT_RUNTIME_REASONING=""
    AGENT_RUNTIME_VARIANT=""
    _agent_runtime_start_or_resume \
        claude "$MODEL_ID" "$_runtime_mode" \
        "${AGENT_ROLE:-solo-agent}" "${AGENT_TIER:-standard}" \
        "${AGENT_POSTURE:-deep-worker}" "$MAX_TURNS_RAW" "$MAX_RUNTIME_RAW" \
        "$STOP_FILE_ARG" "$RESUME_RUN_ID" "$MODEL_EXPLICIT" 0 0 || exit $?
    MODEL_ID="${AGENT_RUNTIME_MODEL:-$MODEL_ID}"
    [[ -z "${RESUME_RUN_ID}" ]] ||
        _agent_runtime_resolve_session_identity claude "$RESUME_RUN_ID" || true
    _export_parent_context "${_cl_provider}" "${MODEL_ID}" "${CLAUDE_STRENGTH}"
    _load_prompt
    _append_agent_config_dirs "全局 Agent 配置目录（按需读取）" "${_agent_config_dirs[@]}"
    _append_skill_list "全局技能（${_agent_config_dirs[0]}）" "${_agent_config_dirs[0]}"
    _append_skill_list "当前工作目录技能（${_PWD}）" "${_workspace_skill_roots[@]}"
    unset _git_root _workspace_root _workspace_skill_roots
    _agent_runtime_append_prompt_contract "$_runtime_mode" "$MODEL_ID" "" ""

    echo "============================================================"
    echo "  Claude Code: ${MODEL_NAME} | provider=${_cl_provider} | permission-mode ${_CL_PERMISSION_MODE}"
    if [[ -n "${_BRIDGE_PORT}" ]]; then
        echo "  bridge: Anthropic Messages -> ${AGENT_MODEL_RESOLVED_CLAUDE_BRIDGE_PROTOCOL} (127.0.0.1:${_BRIDGE_PORT})"
    fi
    if [[ -n "${_cl_key}" ]]; then
        echo "  auth: ${_cl_key_name} 已设置"
    else
        echo "  auth: ${_cl_key_name:-<途径未定义 key 变量>} 未设置 —— 请先 export 该变量（缺失时请求会 401）"
    fi
    echo "  run: ${AGENT_RUN_ID}"
    echo "  log: ${LOG_FILE}"
    echo "  state: ${AGENT_MANIFEST_FILE}"
    echo "  context: ${AGENT_CONTEXT_COUNT} 层说明文件（清单：${AGENT_CONTEXT_FILE}）"
    if (( _SECURE )); then
        echo "  launcher: secure/HPC"
    fi
    if (( DRIVE_MODE )); then
        echo "  drive mode: ON | interval=${DRIVE_INTERVAL}s | max-turns=${AGENT_MAX_TURNS} | max-runtime=${AGENT_MAX_RUNTIME}s | first-instruction=${DRIVE_FILE:-<无，仅继续循环>}"
    elif [[ -n "${RESUME_RUN_ID}" ]]; then
        echo "  mode: TUI resume | run=${RESUME_RUN_ID} | session=${AGENT_SESSION_ID:-<未绑定>}"
    else
        echo "  mode: TUI interactive"
    fi
    echo "============================================================"

    if (( ! DRIVE_MODE )); then
        # TUI 交互模式：新建会话传初始 prompt；显式 --resume 时只恢复原生会话，
        # 不额外发送用户回合。
        local -a _CLAUDE_TUI_RECOVERY=(
            "${_CLAUDE_BIN}"
            --bg
            --resume "{session_id}"
            --settings "${_CLAUDE_SETTINGS_TMP}"
            --permission-mode "${_CL_PERMISSION_MODE}"
            --model "${MODEL_ID}"
            "继续。上次回合因瞬时服务故障中断，请从原任务断点继续完成；不要重复已完成工作。"
        )
        local _CLAUDE_RECOVERY_JSON='[]'
        command -v python3 >/dev/null 2>&1 &&
            _CLAUDE_RECOVERY_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' "${_CLAUDE_TUI_RECOVERY[@]}")"
        unset _CLAUDE_TUI_RECOVERY
        local -a _CLAUDE_TUI_IDLE=(
            "${_CLAUDE_BIN}"
            --bg
            --resume "{session_id}"
            --settings "${_CLAUDE_SETTINGS_TMP}"
            --permission-mode "${_CL_PERMISSION_MODE}"
            --model "${MODEL_ID}"
            "{message}"
        )
        local _CLAUDE_IDLE_JSON='[]'
        command -v python3 >/dev/null 2>&1 &&
            _CLAUDE_IDLE_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' "${_CLAUDE_TUI_IDLE[@]}")"
        unset _CLAUDE_TUI_IDLE
        local -a _CLAUDE_TUI_ARGS
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            if [[ -z "${AGENT_SESSION_ID:-}" ]]; then
                echo "###${_NAME}: ERROR: 可恢复会话没有 session_id，无法进入 Claude TUI###" >&2
                exit 1
            fi
            _CLAUDE_TUI_ARGS=(
                "${_CLAUDE_BIN}"
                --resume "${AGENT_SESSION_ID}"
                --settings "${_CLAUDE_SETTINGS_TMP}"
                --permission-mode "${_CL_PERMISSION_MODE}"
                --model "${MODEL_ID}"
            )
        else
            _CLAUDE_TUI_ARGS=(
                "${_CLAUDE_BIN}"
                --settings "${_CLAUDE_SETTINGS_TMP}"
                --permission-mode "${_CL_PERMISSION_MODE}"
                --model "${MODEL_ID}"
                "${PROMPT}"
            )
        fi
        _agent_runtime_turn_begin
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            AGENT_TUI_IDLE_COMMAND_JSON="$_CLAUDE_IDLE_JSON" \
                _agent_runtime_run_tui_watched claude "$_CLAUDE_RECOVERY_JSON" \
                "${_CLAUDE_TUI_ARGS[@]}" 2>>"${LOG_FILE}"
        else
            AGENT_TUI_IDLE_COMMAND_JSON="$_CLAUDE_IDLE_JSON" \
                _agent_runtime_run_tui_watched claude "$_CLAUDE_RECOVERY_JSON" \
                "${_CLAUDE_TUI_ARGS[@]}" 2>"${LOG_FILE}"
        fi
        _run_rc=$?
        if (( _run_rc == 0 )); then
            _agent_runtime_turn_success
        else
            _agent_runtime_turn_failure
        fi
        unset _CLAUDE_TUI_ARGS _CLAUDE_RECOVERY_JSON
        return "${_run_rc}"
    fi

    # ---- 驱动模式：headless claude -p → --resume 链式驱动 ----
    # 回合1 prompt → 从 stdout JSON 提取 session id（解析失败回退 stderr）→（可选）回合2 文件首指令 → 每 N 秒「继续」
    # 实时活动监视器：claude stderr 无结构化事件行，仅筛出关键行（错误/警告/会话）实时输出
    _live_log()
    {
        [[ -n "${AGENT_DISPATCH_TASK:-}" ]] && return 0
        [[ "${AGENT_LIVE_LOG:-1}" != 0 ]] || return 0
        [[ -t 1 ]] || return 0
        local _iu
        if tail --version 2>/dev/null | head -1 | grep -q GNU; then
            _iu="-s 0.2 --pid=$$"
        else
            _iu="-s 0.2"
        fi
        ( tail ${_iu} -n 0 -F "${LOG_FILE}" 2>/dev/null | \
          while IFS= read -r _lt; do
              case "${_lt}" in
                  *ERROR*|*error*|*Error*|*WARN*|*warning*|*Warning*|*session*|*Session*) ;;
                  *) continue ;;
              esac
              printf '[%s] %s\n' "$(date +%H:%M:%S)" "$(_clip_text "${_lt}" 140)"
          done ) &
        _LIVE_PID=$!
    }
    if [[ -n "${DRIVE_FILE}" && ! -r "${DRIVE_FILE}" ]]; then
        echo "###${_NAME}: ERROR: --file '${DRIVE_FILE}' 不存在或不可读###" >&2
        exit 66
    fi
    if _agent_runtime_stop_file_requested; then
        echo "logs -> ${LOG_FILE}"
        return 0
    fi
    _live_log
    _drv_sid="${AGENT_SESSION_ID:-}"
    if [[ -n "${RESUME_RUN_ID}" ]]; then
        if [[ -z "${_drv_sid}" ]]; then
            echo "###${_NAME}: ERROR: 可恢复会话没有 session_id，驱动终止###" >&2
            exit 1
        fi
        echo "---- drive: resume session=${_drv_sid} interval=${DRIVE_INTERVAL}s ----"
    else
        echo "---- drive: prompt round start $(date "+%F-%T") ----"
        _agent_runtime_turn_begin
        _run_claude_json_command "${_CLAUDE_BIN}" -p --settings "${_CLAUDE_SETTINGS_TMP}" --permission-mode "${_CL_PERMISSION_MODE}" --model "${MODEL_ID}" --output-format json "${PROMPT}"
        _drv_rc=$?
        if (( _drv_rc != 0 )); then
            _agent_runtime_turn_failure
            echo "###${_NAME}: ERROR: prompt 回合失败（退出码 ${_drv_rc}），驱动终止###" >&2
            exit "${_drv_rc}"
        fi
        _agent_runtime_turn_success
        _drv_sid="${_CLAUDE_JSON_SESSION:-}"
        if [[ -z "${_drv_sid}" ]]; then
            _drv_sid="$(grep -oE 'session_(id|\.id)=[A-Za-z0-9_-]+' "${LOG_FILE}" 2>/dev/null | head -1 | cut -d= -f2)"
        fi
        if [[ -z "${_drv_sid}" ]]; then
            if (( ONCE_MODE )) && [[ -z "${DRIVE_FILE}" ]]; then
                _agent_runtime_mark finished "once 模式（模型无会话 ID，无需续链）"
                echo "logs -> ${LOG_FILE}"
                return 0
            fi
            echo "###${_NAME}: ERROR: 无法从 ${LOG_FILE} 提取 session id，驱动终止###" >&2
            exit 1
        fi
        _agent_runtime_set_session "${_drv_sid}" ""
    fi
    echo "---- drive: session=${_drv_sid} interval=${DRIVE_INTERVAL}s ----"
    if [[ -n "${DRIVE_FILE}" ]]; then
        _drv_instr="$(<"${DRIVE_FILE}")"
        # 指令文件可能来自 Windows（CRLF）；残留的 \r 会让 TUI 显示 ^M 并干扰匹配
        _drv_instr="${_drv_instr//$'\r'/}"
        echo "---- drive: first instruction <- ${DRIVE_FILE}（$(wc -c < "${DRIVE_FILE}") 字节）$(date "+%F-%T") ----"
        _agent_runtime_turn_begin
        "${_CLAUDE_BIN}" -p --resume "${_drv_sid}" --settings "${_CLAUDE_SETTINGS_TMP}" --permission-mode "${_CL_PERMISSION_MODE}" --model "${MODEL_ID}" "${_drv_instr}" \
                2>> "${LOG_FILE}"
        _drv_rc=$?
        if (( _drv_rc == 0 )); then
            _agent_runtime_turn_success
        else
            _agent_runtime_turn_failure
        fi
        if (( _drv_rc != 0 )); then
            echo "###${_NAME}: warning: 首条指令回合退出码 ${_drv_rc}，仍进入继续循环###" >&2
        fi
        unset _drv_instr
    else
        echo "---- drive: 未提供 -file，跳过首条指令直接进入继续循环 ----"
    fi
    if (( ONCE_MODE )); then
        if [[ -n "${RESUME_RUN_ID}" && -z "${DRIVE_FILE}" ]]; then
            _agent_runtime_turn_begin
            "${_CLAUDE_BIN}" -p --resume "${_drv_sid}" --settings "${_CLAUDE_SETTINGS_TMP}" --permission-mode "${_CL_PERMISSION_MODE}" --model "${MODEL_ID}" "继续" \
                    2>> "${LOG_FILE}"
            _drv_rc=$?
            if (( _drv_rc == 0 )); then
                _agent_runtime_turn_success
                _agent_runtime_mark finished "resume once"
                echo "logs -> ${LOG_FILE}"
                return 0
            fi
            _agent_runtime_turn_failure
            _agent_runtime_mark failed "resume once 失败" "${_drv_rc}"
            return "${_drv_rc}"
        fi
        _agent_runtime_should_stop 0 || true
        echo "logs -> ${LOG_FILE}"
        return 0
    fi
    _nudges=0
    _fails=0
    _loop_rc=0
    while :; do
        if _agent_runtime_should_stop "${_nudges}"; then
            break
        fi
        sleep "${DRIVE_INTERVAL}"
        if _agent_runtime_should_stop "${_nudges}"; then
            break
        fi
        _agent_runtime_turn_begin
        if "${_CLAUDE_BIN}" -p --resume "${_drv_sid}" --settings "${_CLAUDE_SETTINGS_TMP}" --permission-mode "${_CL_PERMISSION_MODE}" --model "${MODEL_ID}" "继续" \
                2>> "${LOG_FILE}"; then
            _agent_runtime_turn_success
            _nudges=$((_nudges + 1))
            _fails=0
            echo "---- drive: 继续 #${_nudges} ok $(date "+%F-%T") ----"
        else
            _drv_rc=$?
            _agent_runtime_turn_failure
            _fails=$((_fails + 1))
            echo "###${_NAME}: warning: 继续发送失败 ${_fails}/3（退出码 ${_drv_rc}）###" >&2
            if (( _fails >= 3 )); then
                echo "###${_NAME}: ERROR: 连续 3 次「继续」失败，驱动循环终止（累计成功 ${_nudges} 次）###" >&2
                _agent_runtime_mark blocked "连续 3 次继续失败" "${_drv_rc}"
                _loop_rc=1
                break
            fi
        fi
    done
    _drive_result="${_loop_rc:-0}"
    unset _drv_sid _drv_rc _nudges _fails _loop_rc
    echo "logs -> ${LOG_FILE}"
    return "${_drive_result}"
}

# =====================================================================
# OpenCode 分支（op/ops）：TUI 或 run -s 驱动链；自动收集项目上下文注入 prompt
# =====================================================================
run_opencode() {
    local _OPENCODE_BIN="${OPENCODE_BIN:-}"
    if (( _SECURE )) && [[ -z "${_OPENCODE_BIN}" ]]; then
        # HPC/secure 变体：opencode 部署在 vscode-server 目录内（升级后路径会变，请更新或设 OPENCODE_BIN）；
        # 机器相关路径取自 agent-custom.json 的 agents.opencode.secure_binary，
        # 缺失时由 _prepare_secure_binary 从 PATH 中的 opencode 完整复制（非符号链接）
        if [[ -n "${_CFG_AGENTS_OPENCODE_SECURE_BINARY:-}" ]]; then
            _OPENCODE_BIN="$(_prepare_secure_binary opencode "${_CFG_AGENTS_OPENCODE_SECURE_BINARY}" OPENCODE_BIN)" || exit $?
        fi
    fi
    if [[ -z "${_OPENCODE_BIN}" ]]; then
        _OPENCODE_BIN="$(command -v opencode 2>/dev/null || true)"
    fi
    if [[ -z "${_OPENCODE_BIN}" ]]; then
        # 环境里还没装：按 agent 系列约定运行部署内安装脚本，再重新探测一次
        _agent_runtime_ensure_agent opencode || true
        _OPENCODE_BIN="$(_agent_runtime_locate_binary opencode)" || _OPENCODE_BIN=""
    fi
    if [[ -z "${_OPENCODE_BIN}" ]]; then
        echo "###${_NAME}: ERROR: 未找到 opencode，请安装 opencode 或设置 OPENCODE_BIN###" >&2
        exit 127
    fi

    # ---- 参数解析：模型/途径覆盖 + 无人值守驱动选项 ----
    # 用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [--variant LEVEL] [-file PATH] [-time DUR]
    #   --model MODEL     : 直接指定模型 ID；也可用 OPENCODE_MODEL 环境变量覆盖。
    #                       未指定时按两层默认取（显式选途径时途径默认优先，否则 agent 自身默认优先）：
    #                       providers.<途径>.default_models.opencode 与 agents.opencode.model 互为一层，高优先层缺值回退另一层。
    #   --variant LEVEL   : 直接指定 build agent 的 variant（max/xhigh/high/low 等）。
    #   -file/--file PATH : 驱动模式——prompt 回合完成后以文件内容为第一条指令，
    #                       之后每 --time 间隔向同一会话发送「继续」，直至 Ctrl+C 或连续 3 次失败
    #   -time/--time DUR  : 「继续」发送间隔，纯数字=秒；支持 s/m/h 后缀（如 30s/5m/2h），默认 30s
    # 不给驱动选项时保持原有 TUI 交互模式不变
    local MODEL_OVERRIDE="${OPENCODE_MODEL:-}"
    local MODEL_ENV_OVERRIDE="${MODEL_OVERRIDE}"
    local VARIANT_OVERRIDE="${OPENCODE_VARIANT:-}"
    local VARIANT_ENV_OVERRIDE="${VARIANT_OVERRIDE}"
    local PROVIDER_OVERRIDE="${OPENCODE_PROVIDER:-}"
    local MODEL_ID MODEL_NAME VARIANT="" DRIVE_FILE="" DRIVE_INTERVAL="" DRIVE_MODE=0
    local MODEL_EXPLICIT=0 VARIANT_EXPLICIT=0 MODEL_FLAG_EXPLICIT=0 STRENGTH_FLAG_EXPLICIT=0
    local MODEL_FROM_POSITIONAL=0 STRENGTH_FROM_POSITIONAL=0
    local -a POSITIONAL=()
    local MAX_TURNS_RAW="${AGENT_MAX_TURNS:-100}"
    local MAX_RUNTIME_RAW="${AGENT_MAX_RUNTIME:-0}"
    local STOP_FILE_ARG="${AGENT_STOP_PATH:-}"
    local RESUME_RUN_ID="${AGENT_RESUME_RUN_ID:-}"
    local ONCE_MODE="${AGENT_ONCE:-0}"
    [[ -n "${MODEL_OVERRIDE}" ]] && MODEL_EXPLICIT=1
    [[ -n "${VARIANT_OVERRIDE}" ]] && VARIANT_EXPLICIT=1
    while (( $# )); do
        case "$1" in
            pay|go|cgo|gt|tgo|dgo|zen|opencode-zen|cpa|cli-proxy-api|deepseek-pay|opencode-go|commandcode-goat|opendesign-go)
                PROVIDER_OVERRIDE="$(_provider_alias "$1")"; shift;;
            --model)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少模型参数###" >&2; exit 64; fi
                MODEL_OVERRIDE="$2"; MODEL_EXPLICIT=1; MODEL_FLAG_EXPLICIT=1; shift 2;;
            --variant)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少等级参数###" >&2; exit 64; fi
                VARIANT_OVERRIDE="$2"; VARIANT_EXPLICIT=1; STRENGTH_FLAG_EXPLICIT=1; shift 2;;
            --help)
                echo "用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [--variant LEVEL] [-file PATH] [-time DUR]"
                echo "供应商快捷词: pay=deepseek-pay / go|cgo=opencode-go / zen=opencode-zen / gt|tgo=commandcode-goat / dgo=opendesign-go / cpa=cli-proxy-api（CLIProxyAPI）（如 ${_NAME} tgo）。"
                echo "位置参数: [供应商] [模型] [强度] 均可省略；支持不完整模型名匹配与过高强度顺延。"
                echo "模型: 两层默认——显式选途径（快捷词或 OPENCODE_PROVIDER 环境变量）时优先取 providers.<途径>.default_models.opencode，否则优先取 agents.opencode.model，缺值回退另一层；--model/OPENCODE_MODEL 直接覆盖。"
                echo "恢复: --resume RUN_ID 单独使用时进入原生 OpenCode TUI 恢复；与 --once/-time/--max-turns 等驱动选项同用时进入 headless 驱动。"
                echo "不给驱动选项时进入 OpenCode TUI，给出驱动选项时进入驱动模式。"
                exit 0;;
            -file|--file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                DRIVE_FILE="$2"; DRIVE_MODE=1; shift 2;;
            -time|--time)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                _ti_raw="$2"; DRIVE_MODE=1; shift 2;;
            --once)
                ONCE_MODE=1; DRIVE_MODE=1; shift;;
            --max-turns)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少回合数###" >&2; exit 64; fi
                MAX_TURNS_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --max-runtime)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                MAX_RUNTIME_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --stop-file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                STOP_FILE_ARG="$2"; DRIVE_MODE=1; shift 2;;
            --resume)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少 run id###" >&2; exit 64; fi
                RESUME_RUN_ID="$2"; shift 2;;
            -*)
                echo "###${_NAME}: ERROR: 未知参数 '$1'（用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [--variant LEVEL] [-file PATH] [-time 30s]）###" >&2
                exit 64;;
            *)
                if (( ${#POSITIONAL[@]} >= 2 )); then
                    echo "###${_NAME}: ERROR: 位置参数过多 '$1'（最多为 [供应商] [模型] [强度]）###" >&2
                    exit 64
                fi
                POSITIONAL+=("$1")
                shift
                ;;
        esac
    done
    if (( ${#POSITIONAL[@]} > 0 )) && [[ -z "${MODEL_ENV_OVERRIDE}" && ${MODEL_FLAG_EXPLICIT} == 0 ]]; then
        MODEL_OVERRIDE="${POSITIONAL[0]}"
        MODEL_EXPLICIT=1
        MODEL_FROM_POSITIONAL=1
    fi
    if (( ${#POSITIONAL[@]} > 1 )) && [[ -z "${VARIANT_ENV_OVERRIDE}" && ${STRENGTH_FLAG_EXPLICIT} == 0 ]]; then
        VARIANT_OVERRIDE="${POSITIONAL[1]}"
        VARIANT_EXPLICIT=1
        STRENGTH_FROM_POSITIONAL=1
    fi
    if [[ -n "${_ti_raw:-}" ]]; then
        if ! DRIVE_INTERVAL="$(_parse_interval "${_ti_raw}")"; then
            echo "###${_NAME}: ERROR: --time '${_ti_raw}' 格式无效（示例: 30 / 30s / 5m / 2h）###" >&2
            exit 64
        fi
    fi
    unset _ti_raw
    [[ -n "${DRIVE_INTERVAL}" ]] || DRIVE_INTERVAL=30
    _max_turns_input="$MAX_TURNS_RAW"
    if ! MAX_TURNS_RAW="$(_parse_nonnegative_integer "${_max_turns_input}")"; then
        echo "###${_NAME}: ERROR: --max-turns '${_max_turns_input}' 必须是非负整数###" >&2
        exit 64
    fi
    _max_runtime_input="$MAX_RUNTIME_RAW"
    if ! MAX_RUNTIME_RAW="$(_parse_runtime_limit "${_max_runtime_input}")"; then
        echo "###${_NAME}: ERROR: --max-runtime '${_max_runtime_input}' 格式无效（示例: 0 / 30 / 5m / 2h）###" >&2
        exit 64
    fi
    unset _max_turns_input _max_runtime_input

    # 模型选择（两层默认：显式选途径时 providers 层优先，否则 agent 层优先；高优先层缺值回退另一层）：
    #   1) --model/OPENCODE_MODEL 显式覆盖；
    #   2) 显式途径时取 providers.<途径>.default_models.opencode，缺省回退 agents.opencode.model；
    #   3) 途径来自 agents.opencode.provider 时取 agents.opencode.model，缺省回退途径默认模型。
    # 两层皆空时启动报错。
    # 显式标记只反映用户输入；manifest 注入的途径决定路由，但不改变两层默认的择序。
    local PROVIDER_EXPLICIT=0
    if [[ -n "${PROVIDER_OVERRIDE}" ]]; then PROVIDER_EXPLICIT=1; fi
    # 恢复时沿用原 run 记录的 provider（命令行/环境变量优先级最高，其次 manifest）。
    if [[ -z "${PROVIDER_OVERRIDE}" && -n "${RESUME_RUN_ID}" ]]; then
        local _op_resume_provider
        _op_resume_provider="$(_agent_runtime_resume_manifest_value "${RESUME_RUN_ID}" provider || true)"
        [[ -z "${_op_resume_provider}" ]] || PROVIDER_OVERRIDE="$(_provider_alias "${_op_resume_provider}")"
    fi
    local _op_provider="$(_provider_alias "${PROVIDER_OVERRIDE:-${_CFG_AGENTS_OPENCODE_PROVIDER}}")"
    if [[ -z "${_op_provider}" ]]; then
        echo "###${_NAME}: ERROR: 未指定途径（命令行快捷词 pay|go|cgo|gt|tgo|dgo、OPENCODE_PROVIDER 环境变量或 agent-custom.json agents.opencode.provider）###" >&2
        exit 64
    fi
    local _op_agent_model="${_CFG_AGENTS_OPENCODE_MODEL:-}"
    local _op_provider_model
    _op_provider_model="$(_cfg_provider_default_model "${_op_provider}" opencode)"
    local _op_model_label="（途径默认）"
    if [[ -n "${MODEL_OVERRIDE}" ]]; then
        MODEL_ID="${MODEL_OVERRIDE}"
        _op_model_label="（override）"
    elif (( PROVIDER_EXPLICIT )) && [[ -n "${_op_provider_model}" ]]; then
        MODEL_ID="${_op_provider_model}"
    elif [[ -n "${_op_agent_model}" ]]; then
        MODEL_ID="${_op_agent_model}"
        _op_model_label="（agent 默认）"
    else
        MODEL_ID="${_op_provider_model}"
    fi
    if [[ -z "${MODEL_ID}" ]]; then
        echo "###${_NAME}: ERROR: 途径 '${_op_provider}' 未定义 opencode 默认模型（见 agent-custom.json agents.opencode.model 或 providers.${_op_provider}.default_models.opencode）###" >&2
        exit 64
    fi
    MODEL_NAME="${MODEL_ID}${_op_model_label}"
    # 强度（variant，与模型同两层优先级）：override 仍在链尾最后赋值取胜
    #   agent 层内部顺序不变：agents.opencode.strength > 旧键 agents.opencode.variant
    local _op_agent_variant="${_CFG_AGENTS_OPENCODE_STRENGTH:-}"
    [[ -n "${_op_agent_variant}" ]] || _op_agent_variant="${_CFG_AGENTS_OPENCODE_VARIANT:-}"
    local _op_provider_variant
    _op_provider_variant="$(_cfg_provider_default_strength "${_op_provider}" opencode)"
    if (( PROVIDER_EXPLICIT )) && [[ -n "${_op_provider_variant}" ]]; then
        VARIANT="${_op_provider_variant}"
    elif [[ -n "${_op_agent_variant}" ]]; then
        VARIANT="${_op_agent_variant}"
    else
        VARIANT="${_op_provider_variant}"
    fi
    [[ -n "${VARIANT}" ]] || VARIANT="max"
    [[ -n "${VARIANT_OVERRIDE}" ]] && VARIANT="${VARIANT_OVERRIDE}"
    local _op_assert_model_match=0
    (( MODEL_FROM_POSITIONAL )) && _op_assert_model_match=1
    _agent_model_resolve_catalog opencode "${_op_provider}" "${MODEL_ID}" "${VARIANT}" "${_op_assert_model_match}"
    _op_model_rc=$?
    if (( _op_model_rc != 0 )); then
        exit "${_op_model_rc}"
    fi
    MODEL_ID="${AGENT_MODEL_RESOLVED_MODEL}"
    VARIANT="${AGENT_MODEL_RESOLVED_STRENGTH}"
    if [[ "${AGENT_MODEL_RESOLVED_MATCH}" == "fuzzy" ]]; then
        MODEL_NAME="${MODEL_ID}${_op_model_label}（模型匹配）"
    else
        MODEL_NAME="${MODEL_ID}${_op_model_label}"
    fi

    # 显式指定途径时提示该途径 key 未设置（op 仅注册 key 已设置的途径；显式途径下模型取自 providers 层，
    # 该途径若因缺 key 未注册，模型就落空了）——命令行快捷词与环境变量一视同仁
    if (( PROVIDER_EXPLICIT )); then
        local _op_pkey _op_key_var _op_key_name
        _op_pkey="$(_cfg_provider_key "${_op_provider}")"
        _op_key_var="_CFG_PROVIDERS_${_op_pkey}_ENV_KEY"
        _op_key_name="${!_op_key_var:-}"
        if [[ -n "${_op_key_name}" && -z "${!_op_key_name:-}" ]]; then
            echo "###${_NAME}: warning: 途径 '${_op_provider}' 的 key 环境变量 ${_op_key_name} 未设置，opencode 将无法请求该途径###" >&2
        fi
    fi

    local _runtime_mode=tui
    (( DRIVE_MODE )) && _runtime_mode=drive
    [[ -n "${RESUME_RUN_ID}" ]] && _runtime_mode=resume
    AGENT_ONCE="${ONCE_MODE}"
    AGENT_RUNTIME_PROVIDER="${_op_provider}"
    AGENT_RUNTIME_REASONING=""
    AGENT_RUNTIME_VARIANT="$VARIANT"
    _agent_runtime_start_or_resume \
        opencode "$MODEL_ID" "$_runtime_mode" \
        "${AGENT_ROLE:-solo-agent}" "${AGENT_TIER:-standard}" \
        "${AGENT_POSTURE:-deep-worker}" "$MAX_TURNS_RAW" "$MAX_RUNTIME_RAW" \
        "$STOP_FILE_ARG" "$RESUME_RUN_ID" "$MODEL_EXPLICIT" 0 "$VARIANT_EXPLICIT" || exit $?
    MODEL_ID="${AGENT_RUNTIME_MODEL:-$MODEL_ID}"
    VARIANT="${AGENT_RUNTIME_VARIANT:-$VARIANT}"
    [[ -z "${RESUME_RUN_ID}" ]] ||
        _agent_runtime_resolve_session_identity opencode "$RESUME_RUN_ID" || true
    _export_parent_context "${_op_provider}" "${MODEL_ID}" "${VARIANT}"
    _load_prompt
    local _configure_agent_root="${AGENT_CONFIGURE_ROOT:-$(_agent_runtime_configure_root)}" _git_root _workspace_root
    local -a _agent_config_dirs _workspace_skill_roots _SEEN_SKILL_PATHS=()
    _agent_config_dirs=(
        "${_configure_agent_root}/skills"
        "${_configure_agent_root}/tools"
        "${_configure_agent_root}/hooks"
        "${_configure_agent_root}/plugins"
    )
    _workspace_root="${_PWD}"
    if _git_root="$(git -C "${_PWD}" rev-parse --show-toplevel 2>/dev/null)"; then
        [[ -n "${_git_root}" ]] && _workspace_root="${_git_root}"
    fi
    _workspace_skill_roots=(
        "${_PWD}/skills"
        "${_PWD}/.codex/skills"
    )
    if [[ "${_workspace_root}" != "${_PWD}" ]]; then
        _workspace_skill_roots+=(
            "${_workspace_root}/skills"
            "${_workspace_root}/.codex/skills"
        )
    fi
    _append_agent_config_dirs "全局 Agent 配置目录（按需读取）" "${_agent_config_dirs[@]}"
    _append_skill_list "全局技能（${_agent_config_dirs[0]}）" "${_agent_config_dirs[0]}"
    _append_skill_list "当前工作目录技能（${_PWD}）" "${_workspace_skill_roots[@]}"
    unset _git_root _workspace_root _workspace_skill_roots
    _agent_runtime_append_prompt_contract "$_runtime_mode" "$MODEL_ID" "" "$VARIANT"

    local _OP_AGENT="${_CFG_AGENTS_OPENCODE_AGENT:-build}"
    local _OP_AUTOUPDATE="${OPENCODE_AUTOUPDATE:-${_CFG_AGENTS_OPENCODE_AUTOUPDATE:-false}}"
    local _op_v2=0 _op_update="disable" _op_autoupdate_lc=""
    if (( $(_opencode_major_version "${_OPENCODE_BIN}") >= 2 )); then
        _op_v2=1
        _OPENCODE_V2=1
    else
        _OPENCODE_V2=0
    fi
    _op_autoupdate_lc="$(printf '%s' "${_OP_AUTOUPDATE}" | tr '[:upper:]' '[:lower:]')"
    case "${_op_autoupdate_lc}" in
        1|true|yes|on|auto) _op_update="auto";;
        notify) _op_update="notify";;
        *) _op_update="disable";;
    esac
    local _op_provider_json="${_CFG_OPENCODE_PROVIDER_JSON:-}"
    if [[ -z "${_op_provider_json}" ]]; then
        _op_provider_json='{}'
    fi
    _op_provider_json="$(_agent_model_provider_json "${_op_provider}" "${_op_provider_json}")"
    export OPENCODE_CONFIG_CONTENT
    if (( _op_v2 )); then
        OPENCODE_CONFIG_CONTENT="$("${_AGENT_PYTHON:-python3}" - \
            "${_OP_AGENT}" "${MODEL_ID}" "${VARIANT}" "${_op_update}" \
            "${_CFG_AGENTS_OPENCODE_LSP:-true}" "${_op_provider_json}" <<'PYEOF'
import json
import sys

agent, model, variant, update, lsp, providers_raw = sys.argv[1:7]
try:
    providers = json.loads(providers_raw or "{}")
except Exception:
    providers = {}
if not isinstance(providers, dict):
    providers = {}
model_ref = model if not variant else model + "#" + variant
config = {
    "$schema": "https://opencode.ai/config.json",
    "lsp": lsp.lower() not in ("0", "false", "off", "no"),
    "update": update,
    "default_agent": agent,
    "model": model,
    "agents": {agent: {"model": model_ref}},
    "providers": providers,
}
print(json.dumps(config, ensure_ascii=False, separators=(",", ":")))
PYEOF
        )"
    else
        OPENCODE_CONFIG_CONTENT="$(printf '{"lsp":%s,"autoupdate":%s,"agent":{"%s":{"model":"%s","variant":"%s"}},"provider":%s}' \
            "${_CFG_AGENTS_OPENCODE_LSP:-true}" "${_OP_AUTOUPDATE}" "${_OP_AGENT}" "${MODEL_ID}" "${VARIANT}" \
            "${_op_provider_json}")"
    fi

    echo "============================================================"
    echo "  OpenCode: ${_OP_AGENT} | auto | ${MODEL_NAME} (${VARIANT}) | v$(( _op_v2 + 1 ))"
    echo "  run: ${AGENT_RUN_ID}"
    echo "  log: ${LOG_FILE}"
    echo "  state: ${AGENT_MANIFEST_FILE}"
    echo "  context: ${AGENT_CONTEXT_COUNT} 层说明文件（清单：${AGENT_CONTEXT_FILE}）"
    echo "  user-input list: ${LIST_FILE}"
    if (( _SECURE )); then
        echo "  launcher: secure/HPC"
    fi
    if (( AGENT_CONTEXT_COUNT > 0 )); then
        echo "  project context: ${AGENT_WORKSPACE_ROOT}（分层说明文件清单已注入 prompt）"
    else
        echo "  project context: 未发现分层说明文件（仅使用固定 prompt）"
    fi
    if (( DRIVE_MODE )); then
        echo "  drive mode: ON | interval=${DRIVE_INTERVAL}s | max-turns=${AGENT_MAX_TURNS} | max-runtime=${AGENT_MAX_RUNTIME}s | first-instruction=${DRIVE_FILE:-<无，仅继续循环>}"
    elif [[ -n "${RESUME_RUN_ID}" ]]; then
        echo "  mode: TUI resume | run=${RESUME_RUN_ID} | session=${AGENT_SESSION_ID:-<未绑定>}"
    else
        echo "  mode: TUI interactive"
    fi
    echo "============================================================"

    # 实时活动监视器：opencode run 的文本/事件在回合完成时批量到达，
    # 唯一实时流是 DEBUG 日志——tail -F 跟踪其新写入的关键活动行（工具调用/权限/错误），
    # 以 [HH:MM:SS] [LEVEL] 紧凑行实时输出到终端（GNU tail 用 -s 0.2 近实时；BSD 回退默认 -F）
    _live_log()
    {
        [[ -n "${AGENT_DISPATCH_TASK:-}" ]] && return 0
        [[ "${AGENT_LIVE_LOG:-1}" != 0 ]] || return 0
        [[ -t 1 ]] || return 0
        local _iu
        if tail --version 2>/dev/null | head -1 | grep -q GNU; then
            _iu="-s 0.2 --pid=$$"
        else
            _iu="-s 0.2"
        fi
        ( tail ${_iu} -n 0 -F "${LOG_FILE}" 2>/dev/null | \
          while IFS= read -r _lt; do
              case "${_lt}" in
                  *level=ERROR*|*level=WARN*|*level=error*|*level=warn*|*' tool '*|*permission=*) ;;
                  *) continue ;;
              esac
              printf '[%s] %s\n' "$(date +%H:%M:%S)" \
                     "$(_clip_text "$(sed -E 's/timestamp=[^ ]+ level=([A-Za-z]+) run=[^ ]+ message=/[\1] /; s/"//g' <<<"${_lt}" | tr '[:lower:]' '[:upper:]')" 140)"
          done ) &
        _LIVE_PID=$!
    }

    # 兜底防丢失：trap EXIT（任何退出路径均触发）——从 JSONL/日志提取 session id，export 会话 JSON，
    # python3 提取 user 消息文本（跳过系统注入提示词），与 LIST_FILE 比对后追加补录缺失的用户输入
    _recover_inputs() {
        local _rec_sid="" _rec_jf
        _rec_sid="$(_opencode_session_from_output "${_OPENCODE_EVENTS_FILE:-}" 2>/dev/null || true)"
        [[ -n "${_rec_sid}" ]] || _rec_sid="$(_opencode_session_from_log "${LOG_FILE}" 2>/dev/null || true)"
        [[ -n "${_rec_sid}" ]] || return 0
        [[ -x "${_OPENCODE_BIN}" ]] || return 0
        command -v python3  >/dev/null 2>&1 || return 0
        _rec_jf="${AGENT_RUN_DIR}/export.json"
        if { if (( _OPENCODE_V2 )); then
                "${_OPENCODE_BIN}" session export --standalone "${_rec_sid}"
            else
                "${_OPENCODE_BIN}" export "${_rec_sid}"
            fi
        } 2>/dev/null > "${_rec_jf}"; then
            python3 - "${_rec_jf}" "${LIST_FILE}" <<'PYEOF'
import json, sys, datetime
exp, lst = sys.argv[1], sys.argv[2]
try:
    with open(exp) as f:
        d = json.load(f)
except Exception:
    sys.exit(0)
users = []
for m in d.get('messages', []):
    if m.get('info', {}).get('role') == 'user':
        parts = m.get('parts', [])
    elif m.get('type') == 'user':
        text = m.get('text', '')
        parts = [{'type': 'text', 'text': text}] if text else []
    else:
        continue
    for p in parts:
        if p.get('type') == 'text':
            t = p.get('text', '')
            if t and '【用户输入记录】' not in t:
                users.append(t)
try:
    with open(lst) as f:
        content = f.read()
except FileNotFoundError:
    content = ''
recs = [t for t in users if t not in content]
if recs:
    ts = datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')
    with open(lst, 'a') as f:
        for t in recs:
            f.write(f'---- [{ts}] 兜底补录 ----\n{t}\n')
    print(f"  recover: 兜底补录 {len(recs)} 条缺失用户输入 -> {lst}")
PYEOF
        fi
        rm -f "${_rec_jf}"
    }

    if (( ! DRIVE_MODE )); then
        # 原有 TUI 交互模式（无驱动选项时保持原生交互）
        local _op_tui_port=""
        # V2（≥2.2.0）顶层 TUI 不再接受 --port，standalone 自行选择端口；
        # 端口仅 V1 保留，用于恢复命令 --attach 回连同一私有 server
        (( _op_v2 )) || _op_tui_port="$(_agent_runtime_free_port 2>/dev/null || true)"
        local -a _OPENCODE_TUI_ARGS _OPENCODE_TUI_RECOVERY
        if (( _op_v2 )); then
            if [[ -n "${RESUME_RUN_ID}" ]]; then
                _OPENCODE_TUI_ARGS=(
                    "${_OPENCODE_BIN}" --standalone
                    --session "${AGENT_SESSION_ID:-}"
                    --auto --print-logs --log-level debug
                )
            else
                _OPENCODE_TUI_ARGS=(
                    "${_OPENCODE_BIN}" --standalone --auto --prompt "${PROMPT}"
                    --print-logs --log-level debug
                )
            fi
            _OPENCODE_TUI_RECOVERY=(
                "${_OPENCODE_BIN}" run --standalone -s "{session_id}"
                --model "${MODEL_ID}#${VARIANT}" --agent "${_OP_AGENT}"
                --format json --auto --print-logs --log-level debug
            )
        else
            if [[ -n "${RESUME_RUN_ID}" ]]; then
                _OPENCODE_TUI_ARGS=(
                    "${_OPENCODE_BIN}" --session "${AGENT_SESSION_ID:-}"
                    --agent "${_OP_AGENT}" --auto --print-logs --log-level DEBUG
                )
            else
                _OPENCODE_TUI_ARGS=(
                    "${_OPENCODE_BIN}" --agent "${_OP_AGENT}" --auto --prompt "${PROMPT}"
                    --print-logs --log-level DEBUG
                )
            fi
            [[ -z "$_op_tui_port" ]] || _OPENCODE_TUI_ARGS+=(--port "$_op_tui_port")
            _OPENCODE_TUI_RECOVERY=(
                "${_OPENCODE_BIN}" run -s "{session_id}" --agent "${_OP_AGENT}"
                --auto --print-logs --log-level DEBUG
            )
        fi
        if [[ -n "${RESUME_RUN_ID}" && -z "${AGENT_SESSION_ID:-}" ]]; then
            echo "###${_NAME}: ERROR: 可恢复会话没有 session_id，无法进入 OpenCode TUI###" >&2
            exit 1
        fi
        if [[ -n "$_op_tui_port" ]]; then
            _OPENCODE_TUI_RECOVERY+=(--attach "http://127.0.0.1:${_op_tui_port}")
        fi
        _OPENCODE_TUI_RECOVERY+=(
            "继续。上次回合因瞬时服务故障中断，请从原任务断点继续完成；不要重复已完成工作。"
        )
        # 空闲注入沿用恢复 argv（同一私有 server / 会话），只替换消息占位。
        local -a _OPENCODE_TUI_IDLE
        if (( _op_v2 )); then
            _OPENCODE_TUI_IDLE=(
                "${_OPENCODE_BIN}" run --standalone -s "{session_id}"
                --model "${MODEL_ID}#${VARIANT}" --agent "${_OP_AGENT}"
                --format json --auto --print-logs --log-level debug
            )
        else
            _OPENCODE_TUI_IDLE=(
                "${_OPENCODE_BIN}" run -s "{session_id}" --agent "${_OP_AGENT}"
                --auto --print-logs --log-level DEBUG
            )
        fi
        if [[ -n "$_op_tui_port" ]]; then
            _OPENCODE_TUI_IDLE+=(--attach "http://127.0.0.1:${_op_tui_port}")
        fi
        _OPENCODE_TUI_IDLE+=("{message}")
        local _OPENCODE_RECOVERY_JSON='[]'
        command -v python3 >/dev/null 2>&1 &&
            _OPENCODE_RECOVERY_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' "${_OPENCODE_TUI_RECOVERY[@]}")"
        local _OPENCODE_IDLE_JSON='[]'
        command -v python3 >/dev/null 2>&1 &&
            _OPENCODE_IDLE_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' "${_OPENCODE_TUI_IDLE[@]}")"
        unset _OPENCODE_TUI_RECOVERY _OPENCODE_TUI_IDLE
        _agent_runtime_turn_begin
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            AGENT_TUI_IDLE_COMMAND_JSON="$_OPENCODE_IDLE_JSON" \
                _agent_runtime_run_tui_watched opencode "$_OPENCODE_RECOVERY_JSON" \
                "${_OPENCODE_TUI_ARGS[@]}" 2>>"${LOG_FILE}"
        else
            AGENT_TUI_IDLE_COMMAND_JSON="$_OPENCODE_IDLE_JSON" \
                _agent_runtime_run_tui_watched opencode "$_OPENCODE_RECOVERY_JSON" \
                "${_OPENCODE_TUI_ARGS[@]}" 2>"${LOG_FILE}"
        fi
        _run_rc=$?
        if (( _run_rc == 0 )); then
            _agent_runtime_turn_success
        else
            _agent_runtime_turn_failure
        fi
        unset _OPENCODE_TUI_ARGS _OPENCODE_RECOVERY_JSON
        return "${_run_rc}"
    else
        # ---- 驱动模式：headless opencode run 链式驱动 ----
        # 回合1 prompt → 从日志提取 session.id →（可选）回合2 文件首指令 → 每 N 秒「继续」
        if [[ -n "${DRIVE_FILE}" && ! -r "${DRIVE_FILE}" ]]; then
            echo "###${_NAME}: ERROR: --file '${DRIVE_FILE}' 不存在或不可读###" >&2
            exit 66
        fi
        if _agent_runtime_stop_file_requested; then
            echo "logs -> ${LOG_FILE}"
            return 0
        fi
        _live_log
        _drv_sid="${AGENT_SESSION_ID:-}"
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            if [[ -z "${_drv_sid}" ]]; then
                echo "###${_NAME}: ERROR: 可恢复会话没有 session_id，驱动终止###" >&2
                exit 1
            fi
            echo "---- drive: resume session=${_drv_sid} interval=${DRIVE_INTERVAL}s ----"
        else
            echo "---- drive: prompt round start $(date "+%F-%T") ----"
            _agent_runtime_turn_begin
            if (( _op_v2 )); then
                _run_opencode_v2 "${_OPENCODE_BIN}" run --standalone \
                    --model "${MODEL_ID}#${VARIANT}" --agent "${_OP_AGENT}" \
                    --format json --auto --print-logs --log-level debug "${PROMPT}"
            else
                _run_agent_command "${_OPENCODE_BIN}" run --agent "${_OP_AGENT}" --auto --print-logs --log-level DEBUG "${PROMPT}"
            fi
            _drv_rc=$?
            if (( _drv_rc != 0 )); then
                _agent_runtime_turn_failure
                echo "###${_NAME}: ERROR: prompt 回合失败（退出码 ${_drv_rc}），驱动终止###" >&2
                exit "${_drv_rc}"
            fi
            _agent_runtime_turn_success
            _drv_sid="$(_opencode_session_from_output "${_OPENCODE_EVENTS_FILE:-}" 2>/dev/null || true)"
            [[ -n "${_drv_sid}" ]] || _drv_sid="$(_opencode_session_from_log "${LOG_FILE}" 2>/dev/null || true)"
            if [[ -z "${_drv_sid}" ]]; then
                echo "###${_NAME}: ERROR: 无法从 ${LOG_FILE} 提取 session.id，驱动终止###" >&2
                exit 1
            fi
            _agent_runtime_set_session "${_drv_sid}" ""
        fi
        echo "---- drive: session=${_drv_sid} interval=${DRIVE_INTERVAL}s ----"
        if [[ -n "${DRIVE_FILE}" ]]; then
            _drv_instr="$(<"${DRIVE_FILE}")"
            _drv_instr="${_drv_instr//$'\r'/}"
            echo "---- drive: first instruction <- ${DRIVE_FILE}（$(wc -c < "${DRIVE_FILE}") 字节）$(date "+%F-%T") ----"
            _agent_runtime_turn_begin
            if (( _op_v2 )); then
                _run_opencode_v2 "${_OPENCODE_BIN}" run --standalone -s "${_drv_sid}" \
                    --model "${MODEL_ID}#${VARIANT}" --agent "${_OP_AGENT}" \
                    --format json --auto --print-logs --log-level debug "${_drv_instr}"
            else
                "${_OPENCODE_BIN}" run -s "${_drv_sid}" --agent "${_OP_AGENT}" --auto --print-logs --log-level DEBUG "${_drv_instr}" \
                        2>> "${LOG_FILE}"
            fi
            _drv_rc=$?
            if (( _drv_rc == 0 )); then
                _agent_runtime_turn_success
            else
                _agent_runtime_turn_failure
            fi
            if (( _drv_rc != 0 )); then
                echo "###${_NAME}: warning: 首条指令回合退出码 ${_drv_rc}，仍进入继续循环###" >&2
            fi
            unset _drv_instr
        else
            echo "---- drive: 未提供 -file，跳过首条指令直接进入继续循环 ----"
        fi
        if (( ONCE_MODE )); then
            if [[ -n "${RESUME_RUN_ID}" && -z "${DRIVE_FILE}" ]]; then
                _agent_runtime_turn_begin
                if (( _op_v2 )); then
                    _run_opencode_v2 "${_OPENCODE_BIN}" run --standalone -s "${_drv_sid}" \
                        --model "${MODEL_ID}#${VARIANT}" --agent "${_OP_AGENT}" \
                        --format json --auto --print-logs --log-level debug "继续"
                else
                    "${_OPENCODE_BIN}" run -s "${_drv_sid}" --agent "${_OP_AGENT}" --auto --print-logs --log-level DEBUG "继续" \
                            2>> "${LOG_FILE}"
                fi
                _drv_rc=$?
                if (( _drv_rc == 0 )); then
                    _agent_runtime_turn_success
                    _agent_runtime_mark finished "resume once"
                    _opencode_capture_dispatch_result "${_OPENCODE_EVENTS_FILE:-}"
                    echo "logs -> ${LOG_FILE}"
                    return 0
                fi
                _agent_runtime_turn_failure
                _agent_runtime_mark failed "resume once 失败" "${_drv_rc}"
                return "${_drv_rc}"
            fi
            _agent_runtime_should_stop 0 || true
            _opencode_capture_dispatch_result "${_OPENCODE_EVENTS_FILE:-}"
            echo "logs -> ${LOG_FILE}"
            return 0
        fi
        _nudges=0
        _fails=0
        _loop_rc=0
        while :; do
            if _agent_runtime_should_stop "${_nudges}"; then
                break
            fi
            sleep "${DRIVE_INTERVAL}"
            if _agent_runtime_should_stop "${_nudges}"; then
                break
            fi
            _agent_runtime_turn_begin
            if { if (( _op_v2 )); then
                    _run_opencode_v2 "${_OPENCODE_BIN}" run --standalone -s "${_drv_sid}" \
                        --model "${MODEL_ID}#${VARIANT}" --agent "${_OP_AGENT}" \
                        --format json --auto --print-logs --log-level debug "继续"
                else
                    "${_OPENCODE_BIN}" run -s "${_drv_sid}" --agent "${_OP_AGENT}" --auto --print-logs --log-level DEBUG "继续" \
                            2>> "${LOG_FILE}"
                fi
            }; then
                _agent_runtime_turn_success
                _nudges=$((_nudges + 1))
                _fails=0
                echo "---- drive: 继续 #${_nudges} ok $(date "+%F-%T") ----"
            else
                _drv_rc=$?
                _agent_runtime_turn_failure
                _fails=$((_fails + 1))
                echo "###${_NAME}: warning: 继续发送失败 ${_fails}/3（退出码 ${_drv_rc}）###" >&2
                if (( _fails >= 3 )); then
                    echo "###${_NAME}: ERROR: 连续 3 次「继续」失败，驱动循环终止（累计成功 ${_nudges} 次）###" >&2
                    _agent_runtime_mark blocked "连续 3 次继续失败" "${_drv_rc}"
                    _loop_rc=1
                    break
                fi
            fi
        done
        _drive_result="${_loop_rc:-0}"
        unset _drv_sid _drv_rc _nudges _fails _loop_rc
        echo "logs -> ${LOG_FILE}"
        return "${_drive_result}"
    fi

    if [[ -s "${LIST_FILE}" ]]; then
        echo "user inputs -> ${LIST_FILE}（$(wc -l < "${LIST_FILE}") 行）"
    elif [[ -f "${LIST_FILE}" ]]; then
        echo "user inputs -> ${LIST_FILE}（空）"
    fi
    echo "logs -> ${LOG_FILE}"
    return 0
}

# =====================================================================
# Codex 分支（co/cos）：TUI 或 exec → exec resume 驱动链；注入 skill 清单
# =====================================================================

# Codex 模型元数据目录：Codex 内置目录只含 OpenAI 系模型，三方模型（deepseek 等）启动时
# 会告警「Model metadata for `X` not found. Defaulting to fallback metadata…」。这里以
# `codex debug models` 导出的内置目录为底，克隆模板条目补一条自定义元数据，缓存于
# data/cache/ 并输出文件路径（经 --config model_catalog_json 注入）。模型已在内置目录中、
# 或条件不具备（无 python3 等）时输出空：不注入、保持 Codex 原生行为。
_codex_model_catalog() {
    local _bin="$1" _model="$2" _display="$3" _template="$4" _ctx="$5" _compact="$6"
    local _py="${_AGENT_PYTHON:-python3}"
    command -v "${_py}" >/dev/null 2>&1 || return 0
    [[ -n "${_bin}" && -x "${_bin}" && -n "${_model}" ]] || return 0
    # 数据根由 _agent_runtime_init 解析（部署自洽 + HOME 回退）；拿不到时不注入模型目录
    local _data_root="${AGENT_DATA_ROOT:-}"
    [[ -n "$_data_root" ]] || _data_root="$(_agent_runtime_resolve_data_root 2>/dev/null || true)"
    [[ -n "$_data_root" ]] || return 0
    local _cache_dir="${_data_root}/cache"
    local _ver
    _ver="$("${_bin}" --version 2>/dev/null | head -n 1)" || return 0
    [[ -n "${_ver}" ]] || return 0
    _ver="$(printf '%s' "${_ver}" | tr -c 'A-Za-z0-9._-' '-')"
    [[ -n "${_ver}" ]] || return 0
    local _base="${_cache_dir}/codex-models-${_ver}.json"
    if [[ ! -s "${_base}" ]]; then
        mkdir -p -- "${_cache_dir}" 2>/dev/null || return 0
        local _tmp
        _tmp="$(mktemp "${_cache_dir}/.codex-models.XXXXXX")" || return 0
        if "${_bin}" debug models >"${_tmp}" 2>/dev/null && [[ -s "${_tmp}" ]]; then
            mv -f -- "${_tmp}" "${_base}" 2>/dev/null || true
        else
            rm -f -- "${_tmp}" 2>/dev/null || true
            return 0
        fi
        [[ -s "${_base}" ]] || return 0
    fi
    local _out
    if ! _out="$("${_py}" - "${_base}" "${_cache_dir}" "${_ver}" "${_model}" "${_display}" "${_template}" "${_ctx}" "${_compact}" <<'PYEOF' 2>/dev/null
import hashlib
import json
import os
import re
import sys

base_path, cache_dir, version, model, display, template, ctx, compact = sys.argv[1:9]

def sanitize(text):
    cleaned = re.sub(r"[^A-Za-z0-9._-]+", "_", text).strip("_")
    return cleaned or "model"

def as_int(value, fallback):
    try:
        return int(value)
    except (TypeError, ValueError):
        return fallback

try:
    with open(base_path, encoding="utf-8") as handle:
        catalog = json.load(handle)
except Exception as exc:
    raise SystemExit("无法读取内置模型目录 %s：%s" % (base_path, exc))

models = catalog.get("models") if isinstance(catalog, dict) else None
if not isinstance(models, list) or not models:
    sys.exit(0)

if any(entry.get("slug") == model for entry in models):
    sys.exit(0)  # 内置目录已含该模型：不注入，保持原生行为

tmpl = next((entry for entry in models if entry.get("slug") == template), None)
if tmpl is None:  # 模板缺失时回退到任一含指令文本的条目
    tmpl = next((entry for entry in models if entry.get("base_instructions") or entry.get("model_messages")), None)
if tmpl is None:
    sys.exit(0)

levels = {}
for entry in models:
    for level in entry.get("supported_reasoning_levels") or []:
        if isinstance(level, dict) and level.get("effort"):
            levels.setdefault(level["effort"], level)
order = ["minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
ordered = sorted(levels, key=lambda name: (order.index(name) if name in order else len(order), name))

entry = json.loads(json.dumps(tmpl))
entry.update({
    "slug": model,
    "display_name": display or model,
    "description": "%s（自定义模型目录条目）" % (display or model),
    "priority": 50,
    "upgrade": None,
    "context_window": as_int(ctx, entry.get("context_window")),
    "max_context_window": as_int(ctx, entry.get("max_context_window") or entry.get("context_window")),
    "auto_compact_token_limit": as_int(compact, entry.get("auto_compact_token_limit")),
    "supported_reasoning_levels": [levels[name] for name in ordered] or entry.get("supported_reasoning_levels"),
})

key = hashlib.sha1("|".join([version, model, display or "", template or "", str(ctx), str(compact)]).encode("utf-8")).hexdigest()[:12]
out_path = os.path.join(cache_dir, "codex-models-%s-%s-%s.json" % (sanitize(version), sanitize(model), key))
if not os.path.exists(out_path):
    catalog["models"] = list(models) + [entry]
    tmp_path = "%s.tmp.%d" % (out_path, os.getpid())
    with open(tmp_path, "w", encoding="utf-8") as handle:
        json.dump(catalog, handle, ensure_ascii=False)
    os.replace(tmp_path, out_path)
print(out_path)
PYEOF
    )"; then
        echo "###${_NAME}: warning: Codex 模型目录生成失败，保留内置 fallback 元数据###" >&2
        return 0
    fi
    [[ -n "${_out}" && -f "${_out}" ]] || return 0
    # 最小自检：本次 Codex 必须能加载该目录，否则不注入（避免版本差异下未知配置项拖垮启动）
    if ! "${_bin}" debug models -c "model_catalog_json=\"${_out}\"" >/dev/null 2>&1; then
        echo "###${_NAME}: warning: Codex 无法加载模型目录 ${_out}，本次不注入###" >&2
        return 0
    fi
    printf '%s\n' "${_out}"
}

_start_protocol_bridge() {
    local _protocol="$1" _upstream="$2" _key_env="$3" _auth_mode="$4"
    if [[ "${_protocol}" != "chat_completions" ]]; then
        echo "###${_NAME}: ERROR: 不支持的 Codex 协议桥：${_protocol}###" >&2
        return 64
    fi
    if [[ -z "${_upstream}" ]]; then
        echo "###${_NAME}: ERROR: Codex 协议桥缺少上游地址###" >&2
        return 64
    fi
    local _bridge_script="${_PATH}/agent-protocol-bridge.py"
    if [[ ! -r "${_bridge_script}" ]]; then
        echo "###${_NAME}: ERROR: 缺少协议桥脚本 ${_bridge_script}###" >&2
        return 66
    fi
    local _bridge_dir="${AGENT_RUN_DIR:-}"
    if [[ -z "${_bridge_dir}" ]]; then
        _bridge_dir="$(mktemp -d "${AGENT_SCRATCH_ROOT:-${AGENT_DATA_ROOT:-${TMPDIR:-/tmp}}}/bridge.XXXXXX")" || return 70
        _BRIDGE_TMP_DIR="${_bridge_dir}"
    fi
    local _bridge_log="${_bridge_dir}/bridge.log"
    local _bridge_session="${AGENT_RUN_ID:-}"
    if [[ -z "${_bridge_session}" ]]; then
        _bridge_session="$("${_AGENT_PYTHON}" -c 'import uuid; print(uuid.uuid4())')" || return 70
    fi
    _BRIDGE_READY_FILE="${_bridge_dir}/.bridge-ready.$$"
    : > "${_bridge_log}" 2>/dev/null || true
    local _bridge_key_state="unset"
    if [[ -n "${_key_env}" && "${_key_env}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        if [[ -n "${!_key_env:-}" ]]; then
            # 变量可能在当前 shell 已定义但未导出；桥是独立进程，必须 export 后才能继承。
            export "${_key_env}"
            _bridge_key_state="set"
        else
            _bridge_key_state="missing"
        fi
    fi
    printf '###bridge: upstream=%s auth=%s key_env=%s key=%s###\n' \
        "${_upstream}" "${_auth_mode}" "${_key_env:-<empty>}" "${_bridge_key_state}" >> "${_bridge_log}"
    "${_AGENT_PYTHON}" "${_bridge_script}" \
        --upstream-base "${_upstream}" \
        --api-key-env "${_key_env}" \
        --auth-mode "${_auth_mode}" \
        --session-id "${_bridge_session}" \
        --ready-file "${_BRIDGE_READY_FILE}" \
        >>"${_bridge_log}" 2>&1 &
    _BRIDGE_PID=$!
    local _attempt _port=""
    for ((_attempt = 0; _attempt < 50; _attempt++)); do
        if [[ -s "${_BRIDGE_READY_FILE}" ]]; then
            _port="$(head -n 1 "${_BRIDGE_READY_FILE}" 2>/dev/null || true)"
            break
        fi
        if ! kill -0 "${_BRIDGE_PID}" 2>/dev/null; then
            echo "###${_NAME}: ERROR: Codex 协议桥启动失败，日志：${_bridge_log}###" >&2
            tail -n 20 "${_bridge_log}" >&2 2>/dev/null || true
            _bridge_stop
            return 70
        fi
        sleep 0.1
    done
    if [[ ! "${_port}" =~ ^[0-9]+$ ]] || (( _port <= 0 )); then
        echo "###${_NAME}: ERROR: Codex 协议桥未在 5s 内就绪，日志：${_bridge_log}###" >&2
        tail -n 20 "${_bridge_log}" >&2 2>/dev/null || true
        _bridge_stop
        return 70
    fi
    _BRIDGE_PORT="${_port}"
    return 0
}

run_codex() {
    local _CODEX_BIN="${CODEX_BIN:-}"
    if (( _SECURE )) && [[ -z "${_CODEX_BIN}" && -n "${_CFG_AGENTS_CODEX_SECURE_BINARY:-}" ]]; then
        # HPC/secure 变体：优先使用 agent-custom.json 的 agents.codex.secure_binary 部署路径，
        # 缺失时由 _prepare_secure_binary 从 PATH 中的 codex 完整复制（非符号链接）
        _CODEX_BIN="$(_prepare_secure_binary codex "${_CFG_AGENTS_CODEX_SECURE_BINARY}" CODEX_BIN)" || exit $?
    fi
    if [[ -z "${_CODEX_BIN}" ]]; then
        _CODEX_BIN="$(command -v codex 2>/dev/null || true)"
    fi
    if [[ -z "${_CODEX_BIN}" ]]; then
        # 环境里还没装：按 agent 系列约定运行部署内安装脚本，再重新探测一次
        _agent_runtime_ensure_agent codex || true
        _CODEX_BIN="$(_agent_runtime_locate_binary codex)" || _CODEX_BIN=""
    fi
    if [[ -z "${_CODEX_BIN}" ]]; then
        echo "###${_NAME}: ERROR: 未找到 codex，请安装 Codex CLI 或设置 CODEX_BIN###" >&2
        exit 127
    fi

    # 初始注入包含固定 prompt、全局 agent 配置目录清单以及全局/工作区 skill 清单。
    # 这里只列出路径，不读取配置内容；模型需要时再按需读取。
    local _configure_agent_root="${AGENT_CONFIGURE_ROOT:-$(_agent_runtime_configure_root)}" _git_root _workspace_root
    local -a _agent_config_dirs _workspace_skill_roots _SEEN_SKILL_PATHS=()
    _agent_config_dirs=(
        "${_configure_agent_root}/skills"
        "${_configure_agent_root}/tools"
        "${_configure_agent_root}/hooks"
        "${_configure_agent_root}/plugins"
    )
    _workspace_root="${_PWD}"
    if _git_root="$(git -C "${_PWD}" rev-parse --show-toplevel 2>/dev/null)"; then
        [[ -n "${_git_root}" ]] && _workspace_root="${_git_root}"
    fi
    _workspace_skill_roots=(
        "${_PWD}/skills"
        "${_PWD}/.codex/skills"
    )
    if [[ "${_workspace_root}" != "${_PWD}" ]]; then
        _workspace_skill_roots+=(
            "${_workspace_root}/skills"
            "${_workspace_root}/.codex/skills"
        )
    fi
    # dirs/skills 注入在 _load_prompt 之后执行（_load_prompt 会重置 PROMPT）

    # ---- 参数解析：模型/途径覆盖 + 无人值守驱动选项 ----
    # 用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL]
    #                       [-time DUR]
    #   -time/--time DUR  : 驱动模式中「继续」发送间隔，纯数字=秒；支持 s/m/h 后缀（默认 30s）。
    #   --model MODEL     : 直接指定 Codex 模型；也可用 CODEX_MODEL 环境变量覆盖。
    #                       未指定时按两层默认取（显式选途径时途径默认优先，否则 agent 自身默认优先）：
    #                       providers.<途径>.default_models.codex 与 agents.codex.model 互为一层，高优先层缺值回退另一层。
    #   --reasoning-effort LEVEL : 直接指定 reasoning effort（low/medium/high/xhigh/max/ultra），
    #                              同两层优先级：途径默认强度与 agents.codex.strength 互为一层，缺值回退另一层。
    local MODEL_OVERRIDE="${CODEX_MODEL:-}"
    local MODEL_ENV_OVERRIDE="${MODEL_OVERRIDE}"
    local REASONING_OVERRIDE="${CODEX_REASONING_EFFORT:-}"
    local REASONING_ENV_OVERRIDE="${REASONING_OVERRIDE}"
    local PROVIDER_OVERRIDE="${CODEX_PROVIDER_ID:-}"
    local CODEX_SANDBOX_MODE="${CODEX_SANDBOX:-${_CFG_AGENTS_CODEX_SANDBOX:-danger-full-access}}"
    local CODEX_APPROVAL_POLICY="${CODEX_APPROVAL:-${_CFG_AGENTS_CODEX_APPROVAL:-never}}"
    local MODEL_ID MODEL_NAME REASONING_EFFORT DRIVE_INTERVAL="" DRIVE_MODE=0
    local MODEL_EXPLICIT=0 REASONING_EXPLICIT=0 MODEL_FLAG_EXPLICIT=0 STRENGTH_FLAG_EXPLICIT=0
    local MODEL_FROM_POSITIONAL=0 STRENGTH_FROM_POSITIONAL=0
    local -a POSITIONAL=()
    local MAX_TURNS_RAW="${AGENT_MAX_TURNS:-100}"
    local MAX_RUNTIME_RAW="${AGENT_MAX_RUNTIME:-0}"
    local STOP_FILE_ARG="${AGENT_STOP_PATH:-}"
    local RESUME_RUN_ID="${AGENT_RESUME_RUN_ID:-}"
    local ONCE_MODE="${AGENT_ONCE:-0}"
    [[ -n "${MODEL_OVERRIDE}" ]] && MODEL_EXPLICIT=1
    [[ -n "${REASONING_OVERRIDE}" ]] && REASONING_EXPLICIT=1
    while (( $# )); do
        case "$1" in
            pay|go|cgo|gt|tgo|dgo|zen|opencode-zen|cpa|cli-proxy-api|deepseek-pay|opencode-go|commandcode-goat|opendesign-go)
                PROVIDER_OVERRIDE="$(_provider_alias "$1")"; shift;;
            --model|-model)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少模型参数###" >&2; exit 64; fi
                MODEL_OVERRIDE="$2"; MODEL_EXPLICIT=1; MODEL_FLAG_EXPLICIT=1; shift 2;;
            --reasoning-effort)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少等级参数###" >&2; exit 64; fi
                REASONING_OVERRIDE="$2"; REASONING_EXPLICIT=1; STRENGTH_FLAG_EXPLICIT=1; shift 2;;
            --sandbox)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少策略参数###" >&2; exit 64; fi
                CODEX_SANDBOX_MODE="$2"; shift 2;;
            --ask-for-approval)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少策略参数###" >&2; exit 64; fi
                CODEX_APPROVAL_POLICY="$2"; shift 2;;
            -time|--time)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                _ti_raw="$2"; DRIVE_MODE=1; shift 2;;
            --once)
                ONCE_MODE=1; DRIVE_MODE=1; shift;;
            --max-turns)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少回合数###" >&2; exit 64; fi
                MAX_TURNS_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --max-runtime)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少时长参数###" >&2; exit 64; fi
                MAX_RUNTIME_RAW="$2"; DRIVE_MODE=1; shift 2;;
            --stop-file)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少路径参数###" >&2; exit 64; fi
                STOP_FILE_ARG="$2"; DRIVE_MODE=1; shift 2;;
            --resume)
                if [[ $# -lt 2 ]]; then echo "###${_NAME}: ERROR: $1 缺少 run id###" >&2; exit 64; fi
                RESUME_RUN_ID="$2"; shift 2;;
            --help)
                echo "用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [--reasoning-effort LEVEL] [-time DUR]"
                echo "驱动控制: [--once] [--max-turns N] [--max-runtime DUR] [--stop-file PATH] [--resume RUN_ID]"
                echo "供应商快捷词: pay=deepseek-pay / go|cgo=opencode-go / zen=opencode-zen / gt|tgo=commandcode-goat / dgo=opendesign-go / cpa=cli-proxy-api（CLIProxyAPI）（如 ${_NAME} tgo）。"
                echo "位置参数: [供应商] [模型] [强度] 均可省略；支持不完整模型名匹配与过高强度顺延。"
                echo "模型: 两层默认——显式选途径（快捷词或 CODEX_PROVIDER_ID 环境变量）时优先取 providers.<途径>.default_models.codex，否则优先取 agents.codex.model，缺值回退另一层；--model/CODEX_MODEL 直接覆盖。"
                echo "恢复: --resume RUN_ID 单独使用时进入原生 Codex TUI 恢复；与 --once/-time/--max-turns 等驱动选项同用时进入 headless exec resume。"
                echo "不给驱动选项时进入 Codex TUI，给出驱动选项时进入 exec 模式。"
                exit 0;;
            -*)
                echo "###${_NAME}: ERROR: 未知参数 '$1'（用法: ${_NAME} [pay|go|cgo|gt|tgo|dgo|zen|cpa] [MODEL] [STRENGTH] [--model MODEL] [--reasoning-effort LEVEL] [-time 30s]）###" >&2
                exit 64;;
            *)
                if (( ${#POSITIONAL[@]} >= 2 )); then
                    echo "###${_NAME}: ERROR: 位置参数过多 '$1'（最多为 [供应商] [模型] [强度]）###" >&2
                    exit 64
                fi
                POSITIONAL+=("$1")
                shift
                ;;
        esac
    done
    if (( ${#POSITIONAL[@]} > 0 )) && [[ -z "${MODEL_ENV_OVERRIDE}" && ${MODEL_FLAG_EXPLICIT} == 0 ]]; then
        MODEL_OVERRIDE="${POSITIONAL[0]}"
        MODEL_EXPLICIT=1
        MODEL_FROM_POSITIONAL=1
    fi
    if (( ${#POSITIONAL[@]} > 1 )) && [[ -z "${REASONING_ENV_OVERRIDE}" && ${STRENGTH_FLAG_EXPLICIT} == 0 ]]; then
        REASONING_OVERRIDE="${POSITIONAL[1]}"
        REASONING_EXPLICIT=1
        STRENGTH_FROM_POSITIONAL=1
    fi
    if [[ -n "${_ti_raw:-}" ]]; then
        if ! DRIVE_INTERVAL="$(_parse_interval "${_ti_raw}")"; then
            echo "###${_NAME}: ERROR: --time '${_ti_raw}' 格式无效（示例: 30 / 30s / 5m / 2h）###" >&2
            exit 64
        fi
    fi
    unset _ti_raw
    [[ -n "${DRIVE_INTERVAL}" ]] || DRIVE_INTERVAL=30
    _max_turns_input="$MAX_TURNS_RAW"
    if ! MAX_TURNS_RAW="$(_parse_nonnegative_integer "${_max_turns_input}")"; then
        echo "###${_NAME}: ERROR: --max-turns '${_max_turns_input}' 必须是非负整数###" >&2
        exit 64
    fi
    _max_runtime_input="$MAX_RUNTIME_RAW"
    if ! MAX_RUNTIME_RAW="$(_parse_runtime_limit "${_max_runtime_input}")"; then
        echo "###${_NAME}: ERROR: --max-runtime '${_max_runtime_input}' 格式无效（示例: 0 / 30 / 5m / 2h）###" >&2
        exit 64
    fi
    unset _max_turns_input _max_runtime_input

    # 模型选择（两层默认：显式选途径时 providers 层优先，否则 agent 层优先；高优先层缺值回退另一层）：
    #   1) --model/CODEX_MODEL 显式覆盖；
    #   2) 显式途径时取 providers.<途径>.default_models.codex，缺省回退 agents.codex.model；
    #   3) 途径来自 agents.codex.provider 时取 agents.codex.model，缺省回退途径默认模型。
    # 两层皆空时启动报错。
    # 显式标记只反映用户输入；manifest 注入的途径决定路由，但不改变两层默认的择序。
    local PROVIDER_EXPLICIT=0
    if [[ -n "${PROVIDER_OVERRIDE}" ]]; then PROVIDER_EXPLICIT=1; fi
    # 恢复时沿用原 run 记录的 provider（命令行/环境变量优先级最高，其次 manifest）。
    if [[ -z "${PROVIDER_OVERRIDE}" && -n "${RESUME_RUN_ID}" ]]; then
        local _cx_resume_provider
        _cx_resume_provider="$(_agent_runtime_resume_manifest_value "${RESUME_RUN_ID}" provider || true)"
        [[ -z "${_cx_resume_provider}" ]] || PROVIDER_OVERRIDE="$(_provider_alias "${_cx_resume_provider}")"
    fi
    local _cx_provider="$(_provider_alias "${PROVIDER_OVERRIDE:-${_CFG_AGENTS_CODEX_PROVIDER}}")"
    if [[ -z "${_cx_provider}" ]]; then
        echo "###${_NAME}: ERROR: 未指定途径（命令行快捷词 pay|go|cgo|gt|tgo|dgo、CODEX_PROVIDER_ID 环境变量或 agent-custom.json agents.codex.provider）###" >&2
        exit 64
    fi
    local _cx_agent_model="${_CFG_AGENTS_CODEX_MODEL:-}"
    local _cx_provider_model
    _cx_provider_model="$(_cfg_provider_default_model "${_cx_provider}" codex)"
    local _cx_model_label="（途径默认）"
    if [[ -n "${MODEL_OVERRIDE}" ]]; then
        MODEL_ID="${MODEL_OVERRIDE}"
        _cx_model_label="（override）"
    elif (( PROVIDER_EXPLICIT )) && [[ -n "${_cx_provider_model}" ]]; then
        MODEL_ID="${_cx_provider_model}"
    elif [[ -n "${_cx_agent_model}" ]]; then
        MODEL_ID="${_cx_agent_model}"
        _cx_model_label="（agent 默认）"
    else
        MODEL_ID="${_cx_provider_model}"
    fi
    if [[ -z "${MODEL_ID}" ]]; then
        echo "###${_NAME}: ERROR: 途径 '${_cx_provider}' 未定义 codex 默认模型（见 agent-custom.json agents.codex.model 或 providers.${_cx_provider}.default_models.codex）###" >&2
        exit 64
    fi
    MODEL_NAME="${MODEL_ID}${_cx_model_label}"
    # 强度（reasoning，与模型同两层优先级）：override 仍在链尾最后赋值取胜
    #   agent 层内部顺序不变：agents.codex.strength > 旧键 agents.codex.reasoning
    local _cx_agent_reasoning="${_CFG_AGENTS_CODEX_STRENGTH:-}"
    [[ -n "${_cx_agent_reasoning}" ]] || _cx_agent_reasoning="${_CFG_AGENTS_CODEX_REASONING:-}"
    local _cx_provider_reasoning
    _cx_provider_reasoning="$(_cfg_provider_default_strength "${_cx_provider}" codex)"
    if (( PROVIDER_EXPLICIT )) && [[ -n "${_cx_provider_reasoning}" ]]; then
        REASONING_EFFORT="${_cx_provider_reasoning}"
    elif [[ -n "${_cx_agent_reasoning}" ]]; then
        REASONING_EFFORT="${_cx_agent_reasoning}"
    else
        REASONING_EFFORT="${_cx_provider_reasoning}"
    fi
    [[ -n "${REASONING_EFFORT}" ]] || REASONING_EFFORT="max"
    [[ -n "${REASONING_OVERRIDE}" ]] && REASONING_EFFORT="${REASONING_OVERRIDE}"
    local _cx_assert_model_match=0
    (( MODEL_FROM_POSITIONAL )) && _cx_assert_model_match=1
    _agent_model_resolve_catalog codex "${_cx_provider}" "${MODEL_ID}" "${REASONING_EFFORT}" "${_cx_assert_model_match}"
    _cx_model_rc=$?
    if (( _cx_model_rc != 0 )); then
        exit "${_cx_model_rc}"
    fi
    MODEL_ID="${AGENT_MODEL_RESOLVED_MODEL}"
    REASONING_EFFORT="${AGENT_MODEL_RESOLVED_STRENGTH}"
    if [[ "${AGENT_MODEL_RESOLVED_MATCH}" == "fuzzy" ]]; then
        MODEL_NAME="${MODEL_ID}${_cx_model_label}（模型匹配）"
    else
        MODEL_NAME="${MODEL_ID}${_cx_model_label}"
    fi
    if [[ -z "${AGENT_MODEL_RESOLVED_CODEX_BRIDGE_PROTOCOL}" &&
          -n "${AGENT_MODEL_RESOLVED_CODEX_WIRE_API}" &&
          "${AGENT_MODEL_RESOLVED_CODEX_WIRE_API}" != "responses" ]]; then
        local _cx_provider_hint="${_cx_provider}"
        case "${_cx_provider}" in
            deepseek-pay) _cx_provider_hint=pay;;
            opencode-go) _cx_provider_hint=cgo;;
            commandcode-goat) _cx_provider_hint=tgo;;
            opendesign-go) _cx_provider_hint=dgo;;
            cli-proxy-api|cpa) _cx_provider_hint=cpa;;
            opencode-zen|zen) _cx_provider_hint=zen;;
        esac
        echo "###${_NAME}: ERROR: 模型 '${MODEL_ID}' 不支持 Codex Responses 协议：${AGENT_MODEL_RESOLVED_CODEX_UNSUPPORTED_REASON:-该模型不支持 /responses}###" >&2
        echo "###${_NAME}: hint: 请改用 'op ${_cx_provider_hint} ${MODEL_ID}'，OpenCode 会按模型能力选择 /chat/completions 或 /messages###" >&2
        exit 64
    fi

    local _runtime_mode=tui
    (( DRIVE_MODE )) && _runtime_mode=drive
    [[ -n "${RESUME_RUN_ID}" ]] && _runtime_mode=resume
    AGENT_ONCE="${ONCE_MODE}"
    AGENT_RUNTIME_PROVIDER="${_cx_provider}"
    AGENT_RUNTIME_REASONING="$REASONING_EFFORT"
    AGENT_RUNTIME_VARIANT=""
    _agent_runtime_start_or_resume \
        codex "$MODEL_ID" "$_runtime_mode" \
        "${AGENT_ROLE:-solo-agent}" "${AGENT_TIER:-standard}" \
        "${AGENT_POSTURE:-frontier-orchestrator}" "$MAX_TURNS_RAW" "$MAX_RUNTIME_RAW" \
        "$STOP_FILE_ARG" "$RESUME_RUN_ID" "$MODEL_EXPLICIT" "$REASONING_EXPLICIT" 0 || exit $?
    MODEL_ID="${AGENT_RUNTIME_MODEL:-$MODEL_ID}"
    REASONING_EFFORT="${AGENT_RUNTIME_REASONING:-$REASONING_EFFORT}"
    [[ -z "${RESUME_RUN_ID}" ]] ||
        _agent_runtime_resolve_session_identity codex "$RESUME_RUN_ID" || true
    _export_parent_context "${_cx_provider}" "${MODEL_ID}" "${REASONING_EFFORT}" \
        "${CODEX_SANDBOX_MODE}" "${CODEX_APPROVAL_POLICY}"
    _load_prompt
    _append_agent_config_dirs "全局 Agent 配置目录（按需读取）" "${_agent_config_dirs[@]}"
    _append_skill_list "全局技能（${_agent_config_dirs[0]}）" "${_agent_config_dirs[0]}"
    _append_skill_list "当前工作目录技能（${_PWD}）" "${_workspace_skill_roots[@]}"
    unset _git_root _workspace_root _workspace_skill_roots
    _agent_runtime_append_prompt_contract "$_runtime_mode" "$MODEL_ID" "$REASONING_EFFORT" ""
    local CODEX_PROVIDER_ID="${_cx_provider}"
    local _cx_pkey _cx_pvar
    _cx_pkey="$(_cfg_provider_key "${CODEX_PROVIDER_ID}")"
    _cx_pvar="_CFG_PROVIDERS_${_cx_pkey}_ENV_KEY"
    local CODEX_PROVIDER_ENV_KEY="${CODEX_PROVIDER_ENV_KEY:-${!_cx_pvar:-}}"
    _cx_pvar="_CFG_PROVIDERS_${_cx_pkey}_BASE_URL"
    local CODEX_PROVIDER_BASE_URL="${CODEX_PROVIDER_BASE_URL:-${!_cx_pvar:-}}"
    _cx_pvar="_CFG_PROVIDERS_${_cx_pkey}_WIRE_API"
    local CODEX_PROVIDER_WIRE_API="${CODEX_PROVIDER_WIRE_API:-${!_cx_pvar:-responses}}"
    _cx_pvar="_CFG_PROVIDERS_${_cx_pkey}_SUPPORTS_WEBSOCKETS"
    local CODEX_PROVIDER_SUPPORTS_WEBSOCKETS="${CODEX_PROVIDER_SUPPORTS_WEBSOCKETS:-${!_cx_pvar:-false}}"
    _cx_pvar="_CFG_PROVIDERS_${_cx_pkey}_CODEX_BRIDGE_AUTH"
    local CODEX_BRIDGE_AUTH="${CODEX_BRIDGE_AUTH:-${!_cx_pvar:-bearer}}"
    local CODEX_PROVIDER_NAME="${CODEX_PROVIDER_NAME:-${CODEX_PROVIDER_ID}}"
    if [[ -z "${CODEX_PROVIDER_BASE_URL}" ]]; then
        echo "###${_NAME}: warning: 途径 '${CODEX_PROVIDER_ID}' 未配置 base_url（见 agent-config.json / agent-custom.json）###" >&2
    fi
    if [[ -n "${AGENT_MODEL_RESOLVED_CODEX_BRIDGE_PROTOCOL}" ]]; then
        local _cx_bridge_upstream="${CODEX_BRIDGE_UPSTREAM_BASE:-${CODEX_PROVIDER_BASE_URL}}"
        _start_protocol_bridge \
            "${AGENT_MODEL_RESOLVED_CODEX_BRIDGE_PROTOCOL}" \
            "${_cx_bridge_upstream}" \
            "${CODEX_PROVIDER_ENV_KEY}" \
            "${CODEX_BRIDGE_AUTH}" || exit $?
        CODEX_PROVIDER_BASE_URL="http://127.0.0.1:${_BRIDGE_PORT}/v1"
    fi
    local CODEX_MODEL_CONTEXT_WINDOW="${CODEX_MODEL_CONTEXT_WINDOW:-${_CFG_AGENTS_CODEX_CONFIG_MODEL_CONTEXT_WINDOW:-1000000}}"
    local CODEX_CHECK_FOR_UPDATE_ON_STARTUP="${CODEX_CHECK_FOR_UPDATE_ON_STARTUP:-${_CFG_AGENTS_CODEX_CONFIG_CHECK_FOR_UPDATE_ON_STARTUP:-false}}"
    local CODEX_MODEL_AUTO_COMPACT_TOKEN_LIMIT="${CODEX_MODEL_AUTO_COMPACT_TOKEN_LIMIT:-${_CFG_AGENTS_CODEX_CONFIG_MODEL_AUTO_COMPACT_TOKEN_LIMIT:-900000}}"
    # 模型元数据目录：为内置目录之外的模型（deepseek 等）补齐元数据，消除启动告警
    local CODEX_MODEL_CATALOG="${CODEX_MODEL_CATALOG:-}"
    if [[ -z "${CODEX_MODEL_CATALOG}" && "${_CFG_AGENTS_CODEX_MODEL_CATALOG_ENABLED:-true}" != "false" ]]; then
        CODEX_MODEL_CATALOG="$(_codex_model_catalog \
            "${_CODEX_BIN}" "${MODEL_ID}" \
            "$(_cfg_codex_model_display_name "${MODEL_ID}")" \
            "${_CFG_AGENTS_CODEX_MODEL_CATALOG_CLONE_TEMPLATE:-gpt-5.4-mini}" \
            "${CODEX_MODEL_CONTEXT_WINDOW}" "${CODEX_MODEL_AUTO_COMPACT_TOKEN_LIMIT}")"
    fi
    local CODEX_SERVICE_TIER="${CODEX_SERVICE_TIER:-${_CFG_AGENTS_CODEX_CONFIG_SERVICE_TIER:-}}"
    local CODEX_FAST_MODE="${CODEX_FAST_MODE:-${_CFG_AGENTS_CODEX_CONFIG_FEATURES_FAST_MODE:-false}}"
    local CODEX_PERSONALITY="${CODEX_PERSONALITY:-${_CFG_AGENTS_CODEX_CONFIG_PERSONALITY:-pragmatic}}"
    local CODEX_APPROVALS_REVIEWER="${CODEX_APPROVALS_REVIEWER:-${_CFG_AGENTS_CODEX_CONFIG_APPROVALS_REVIEWER:-auto_review}}"
    local CODEX_FORCED_LOGIN_METHOD="${CODEX_FORCED_LOGIN_METHOD:-${_CFG_AGENTS_CODEX_CONFIG_FORCED_LOGIN_METHOD:-api}}"
    local CODEX_TUI_STATUS_LINE="${CODEX_TUI_STATUS_LINE:-${_CFG_AGENTS_CODEX_CONFIG_TUI_STATUS_LINE:-${_CFG_STATUSLINE_SEGMENTS:-[\"model-with-reasoning\",\"current-dir\",\"hostname\",\"branch-changes\",\"run-state\",\"permissions\",\"approval-mode\",\"context-used\",\"weekly-limit\",\"estimated-thread-cost\",\"thread-id\",\"fast-mode\",\"task-progress\"]}}}"
    local CODEX_TUI_STATUS_LINE_USE_COLORS="${CODEX_TUI_STATUS_LINE_USE_COLORS:-${_CFG_AGENTS_CODEX_CONFIG_TUI_STATUS_LINE_USE_COLORS:-${_CFG_STATUSLINE_USE_COLORS:-true}}}"
    # Codex ≥0.165 的 TUI 默认自动启动共享 daemon，而 daemon 需要完整本地包
    # （CODEX_HOME/packages/app-server-daemon）；standalone 安装只有单一二进制，
    # 会报 "this CLI has no complete local package"。co 在 run 目录自建 app-server
    # 并通过 --remote 连接，不需要共享 daemon，故默认关闭自动启动。
    # code-mode 宿主（codex-code-mode-host）同样不随 standalone 包发布，缺失时关闭
    # 对应 feature，避免 "Code Mode is unavailable ... fail closed" 告警。
    local CODEX_DAEMON_AUTO_START="${CODEX_DAEMON_AUTO_START:-false}"
    local CODEX_CODE_MODE_HOST="${CODEX_CODE_MODE_HOST:-auto}"
    local _cx_code_mode_host_enabled=true
    if [[ "${CODEX_CODE_MODE_HOST}" == "0" || "${CODEX_CODE_MODE_HOST}" == "false" ]]; then
        _cx_code_mode_host_enabled=false
    elif [[ "${CODEX_CODE_MODE_HOST}" == "auto" && ! -x "$(dirname "${_CODEX_BIN}")/codex-code-mode-host" ]]; then
        _cx_code_mode_host_enabled=false
    fi

    # 构造数组，避免工作目录、模型名和 prompt 中的空格/特殊字符被重新分词。
    local -a CODEX_COMMON_ARGS CODEX_EXEC_ARGS CODEX_AGENT_DIR_ARGS CODEX_INITIAL_ARGS
    CODEX_COMMON_ARGS=(
        --model "${MODEL_ID}"
        --config "forced_login_method=\"${CODEX_FORCED_LOGIN_METHOD}\""
        --config "model_provider=\"${CODEX_PROVIDER_ID}\""
        --config "model_context_window=${CODEX_MODEL_CONTEXT_WINDOW}"
        --config "check_for_update_on_startup=${CODEX_CHECK_FOR_UPDATE_ON_STARTUP}"
        --config "model_auto_compact_token_limit=${CODEX_MODEL_AUTO_COMPACT_TOKEN_LIMIT}"
        --config "personality=\"${CODEX_PERSONALITY}\""
        --config "approvals_reviewer=\"${CODEX_APPROVALS_REVIEWER}\""
        --config "model_providers.${CODEX_PROVIDER_ID}.name=\"${CODEX_PROVIDER_NAME}\""
        --config "model_providers.${CODEX_PROVIDER_ID}.base_url=\"${CODEX_PROVIDER_BASE_URL}\""
        --config "model_providers.${CODEX_PROVIDER_ID}.env_key=\"${CODEX_PROVIDER_ENV_KEY}\""
        --config "model_providers.${CODEX_PROVIDER_ID}.wire_api=\"${CODEX_PROVIDER_WIRE_API}\""
        --config "model_providers.${CODEX_PROVIDER_ID}.supports_websockets=${CODEX_PROVIDER_SUPPORTS_WEBSOCKETS}"
        --config "tui.status_line=${CODEX_TUI_STATUS_LINE}"
        --config "tui.status_line_use_colors=${CODEX_TUI_STATUS_LINE_USE_COLORS}"
        --config "features.fast_mode=${CODEX_FAST_MODE}"
        --config "features.daemon_auto_start=${CODEX_DAEMON_AUTO_START}"
        --config "features.code_mode_host=${_cx_code_mode_host_enabled}"
        --config "model_reasoning_effort=\"${REASONING_EFFORT}\""
        --config "approval_policy=\"${CODEX_APPROVAL_POLICY}\""
        --config "sandbox_mode=\"${CODEX_SANDBOX_MODE}\""
    )
    if [[ -n "${CODEX_SERVICE_TIER}" ]]; then
        CODEX_COMMON_ARGS+=(--config "service_tier=\"${CODEX_SERVICE_TIER}\"")
    fi
    if [[ -n "${CODEX_MODEL_CATALOG}" ]]; then
        CODEX_COMMON_ARGS+=(--config "model_catalog_json=\"${CODEX_MODEL_CATALOG}\"")
    fi
    for _agent_dir in "${_agent_config_dirs[@]}"; do
        [[ -d "${_agent_dir}" ]] || continue
        CODEX_AGENT_DIR_ARGS+=(--add-dir "${_agent_dir}")
    done
    # --add-dir 仅本地 TUI 支持；--remote 模式由服务端 cwd 决定工作区，
    # 组合使用会被 Codex 拒绝，故在 TUI 分支按是否连上 app-server 再追加。
    CODEX_INITIAL_ARGS=("${CODEX_COMMON_ARGS[@]}")
    CODEX_EXEC_ARGS=("${CODEX_COMMON_ARGS[@]}")
    if [[ -n "${AGENT_DISPATCH_TASK:-}" ]]; then
        CODEX_EXEC_ARGS+=(--skip-git-repo-check)
    fi
    unset _agent_dir

    echo "============================================================"
    echo "  Codex: ${MODEL_NAME} | reasoning=${REASONING_EFFORT}"
    echo "  provider: ${CODEX_PROVIDER_ID} | tier=${CODEX_SERVICE_TIER:-standard} | personality=${CODEX_PERSONALITY}"
    if [[ -n "${_BRIDGE_PORT}" ]]; then
        echo "  bridge: Responses -> ${AGENT_MODEL_RESOLVED_CODEX_BRIDGE_PROTOCOL} (127.0.0.1:${_BRIDGE_PORT})"
    fi
    if [[ -n "${CODEX_MODEL_CATALOG}" ]]; then
        echo "  catalog: 注入自定义模型元数据（${MODEL_ID}）"
    fi
    if [[ -n "${CODEX_PROVIDER_ENV_KEY}" && -z "${!CODEX_PROVIDER_ENV_KEY:-}" ]]; then
        echo "  auth: ${CODEX_PROVIDER_ENV_KEY} 未设置 —— 请先 export 该变量（缺失时请求会 401）"
    fi
    echo "  tui: status_line preset | colors=${CODEX_TUI_STATUS_LINE_USE_COLORS}"
    echo "  run: ${AGENT_RUN_ID}"
    echo "  log: ${LOG_FILE}"
    echo "  state: ${AGENT_MANIFEST_FILE}"
    echo "  context: ${AGENT_CONTEXT_COUNT} 层说明文件（清单：${AGENT_CONTEXT_FILE}）"
    echo "  agent config: ${_configure_agent_root}/{skills,tools,hooks,plugins}"
    if (( _SECURE )); then
        echo "  launcher: secure/HPC"
    fi
    if (( DRIVE_MODE )); then
        echo "  drive mode: ON | interval=${DRIVE_INTERVAL}s | max-turns=${AGENT_MAX_TURNS} | max-runtime=${AGENT_MAX_RUNTIME}s | prompt + 继续"
    elif [[ -n "${RESUME_RUN_ID}" ]]; then
        echo "  mode: TUI resume | run=${RESUME_RUN_ID} | thread=${AGENT_THREAD_ID:-<未绑定>}"
    else
        echo "  mode: TUI interactive"
    fi
    echo "  sandbox: ${CODEX_SANDBOX_MODE} | approval: ${CODEX_APPROVAL_POLICY}"
    echo "============================================================"

    # JSONL 活动监视器：Codex exec 的事件写入 LOG_FILE，筛出工具、权限、错误和最终消息。
    _codex_event_text() {
        command -v python3 >/dev/null 2>&1 || return 0
        python3 -c 'import json,sys; x=json.loads(sys.stdin.read()); i=x.get("item",{}); t=i.get("text",""); print(t if isinstance(t,str) else "")' <<<"${1}" 2>/dev/null
    }
    _live_log() {
        [[ -n "${AGENT_DISPATCH_TASK:-}" ]] && return 0
        [[ "${AGENT_LIVE_LOG:-1}" != 0 ]] || return 0
        [[ -t 1 ]] || return 0
        local -a _tail_args
        if tail --version 2>/dev/null | head -1 | grep -q GNU; then
            _tail_args=(-s 0.2 "--pid=$$")
        else
            _tail_args=(-s 0.2)
        fi
        (
            tail "${_tail_args[@]}" -n 0 -F "${LOG_FILE}" 2>/dev/null |
            while IFS= read -r _lt; do
                _now="$(date +%H:%M:%S)"
                if [[ "${_lt}" == *'"type":"item.completed"'* || "${_lt}" == *'"type": "item.completed"'* ]] &&
                   [[ "${_lt}" == *'agent_message'* ]]; then
                    _msg="$(_clip_text "$(_codex_event_text "${_lt}" | tr '\n' ' ')" 180)"
                    [[ -n "${_msg}" ]] && printf '[%s] [AGENT] %s\n' "${_now}" "${_msg}"
                    continue
                fi
                if [[ "${_lt}" == *'item.started'* || "${_lt}" == *'item.completed'* ]] &&
                   [[ "${_lt}" == *'command_execution'* || "${_lt}" == *'mcp_tool_call'* || "${_lt}" == *'file_change'* ]]; then
                    printf '[%s] [INFO] codex tool event\n' "${_now}"
                    continue
                fi
                if [[ "${_lt}" == *'approval'* || "${_lt}" == *'permission'* || "${_lt}" == *'exec_approval'* ]]; then
                    printf '[%s] [WARN] %s\n' "${_now}" "$(_clip_text "${_lt}" 180)"
                    continue
                fi
                if [[ "${_lt}" == *'turn.failed'* || "${_lt}" == *'"type":"error"'* || "${_lt}" == *'"type": "error"'* || "${_lt}" == *' ERROR '* ]]; then
                    printf '[%s] [ERROR] %s\n' "${_now}" "$(_clip_text "${_lt}" 180)"
                fi
            done
        ) &
        _LIVE_PID=$!
    }

    # 从 Codex JSONL 的 thread.started 事件提取会话 ID。
    _extract_thread_id() {
        local _log="$1"
        if command -v python3 >/dev/null 2>&1; then
            python3 - "${_log}" <<'PY'
import json, re, sys
path = sys.argv[1]
try:
    with open(path, encoding="utf-8", errors="replace") as stream:
        for line in stream:
            try:
                event = json.loads(line)
            except Exception:
                event = None
            if isinstance(event, dict) and event.get("type") == "thread.started":
                thread_id = event.get("thread_id")
                if thread_id:
                    print(thread_id)
                    break
            match = re.search(r'"thread_id"\s*:\s*"([^"]+)"', line)
            if match:
                print(match.group(1))
                break
except OSError:
    pass
PY
            return 0
        fi
        grep -m1 -o '"thread_id"[[:space:]]*:[[:space:]]*"[^"]*"' "${_log}" 2>/dev/null |
            sed 's/.*"thread_id"[[:space:]]*:[[:space:]]*"//; s/"$//'
    }

    if (( ! DRIVE_MODE )); then
        # 普通模式：保持 Codex TUI；只给模型旗标时不进入 exec 链。
        local -a _CODEX_TUI_ARGS _CODEX_TUI_RECOVERY
        local _codex_resume_python=""
        local _codex_resume_tool="${_configure_agent_root}/tools/agent-codex-resume.py"
        _codex_resume_python="$(command -v "${AGENT_STATE_PYTHON:-python3}" 2>/dev/null || true)"
        _CODEX_TUI_ARGS=()
        _CODEX_TUI_RECOVERY=()
        if [[ -n "$_codex_resume_python" && -r "$_codex_resume_tool" ]] &&
           _agent_runtime_start_codex_app_server "$_CODEX_BIN" "$AGENT_RUN_DIR" "${CODEX_COMMON_ARGS[@]}"; then
            if [[ -n "${RESUME_RUN_ID}" ]]; then
                _CODEX_TUI_ARGS=(
                    "${_CODEX_BIN}" resume "${CODEX_INITIAL_ARGS[@]}"
                    --remote "unix://${_TUI_APP_SERVER_SOCKET}"
                    "${AGENT_THREAD_ID:-}"
                )
            else
                _CODEX_TUI_ARGS=(
                    "${_CODEX_BIN}" "${CODEX_INITIAL_ARGS[@]}"
                    --remote "unix://${_TUI_APP_SERVER_SOCKET}"
                )
            fi
            _CODEX_TUI_RECOVERY=(
                "$_codex_resume_python" "$_codex_resume_tool"
                --remote "unix://${_TUI_APP_SERVER_SOCKET}"
                --thread "{thread_id}"
                --message "继续。上次回合因瞬时服务故障中断，请从原任务断点继续完成；不要重复已完成工作。"
            )
        else
            # 无 app-server 时回退本地 TUI，此时才支持 --add-dir。
            if [[ -n "${RESUME_RUN_ID}" ]]; then
                _CODEX_TUI_ARGS=(
                    "${_CODEX_BIN}" resume "${CODEX_INITIAL_ARGS[@]}"
                    "${CODEX_AGENT_DIR_ARGS[@]}" "${AGENT_THREAD_ID:-}"
                )
            else
                _CODEX_TUI_ARGS=(
                    "${_CODEX_BIN}" "${CODEX_INITIAL_ARGS[@]}"
                    "${CODEX_AGENT_DIR_ARGS[@]}"
                )
            fi
        fi
        if [[ -n "${RESUME_RUN_ID}" && -z "${AGENT_THREAD_ID:-}" ]]; then
            echo "###${_NAME}: ERROR: 可恢复会话没有 thread_id，无法进入 Codex TUI###" >&2
            _agent_runtime_stop_codex_app_server
            exit 1
        fi
        local _CODEX_RECOVERY_JSON='[]'
        if (( ${#_CODEX_TUI_RECOVERY[@]} > 0 )) && command -v python3 >/dev/null 2>&1; then
            _CODEX_RECOVERY_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' "${_CODEX_TUI_RECOVERY[@]}")"
        fi
        # 空闲注入复用同一 app-server 队列；无 app-server 时不注入（无法排队）。
        local -a _CODEX_TUI_IDLE=()
        if (( ${#_CODEX_TUI_RECOVERY[@]} > 0 )); then
            _CODEX_TUI_IDLE=(
                "$_codex_resume_python" "$_codex_resume_tool"
                --remote "unix://${_TUI_APP_SERVER_SOCKET}"
                --thread "{thread_id}"
                --message "{message}"
            )
        fi
        local _CODEX_IDLE_JSON='[]'
        if (( ${#_CODEX_TUI_IDLE[@]} > 0 )) && command -v python3 >/dev/null 2>&1; then
            _CODEX_IDLE_JSON="$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:], ensure_ascii=False, separators=(",", ":")))' "${_CODEX_TUI_IDLE[@]}")"
        fi
        unset _CODEX_TUI_RECOVERY _CODEX_TUI_IDLE
        _agent_runtime_turn_begin
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            AGENT_TUI_IDLE_COMMAND_JSON="$_CODEX_IDLE_JSON" \
                _agent_runtime_run_tui_watched codex "$_CODEX_RECOVERY_JSON" \
                "${_CODEX_TUI_ARGS[@]}" 2>>"${LOG_FILE}"
        else
            AGENT_TUI_IDLE_COMMAND_JSON="$_CODEX_IDLE_JSON" \
                _agent_runtime_run_tui_watched codex "$_CODEX_RECOVERY_JSON" \
                "${_CODEX_TUI_ARGS[@]}" -- "${PROMPT}" 2>"${LOG_FILE}"
        fi
        _run_rc=$?
        if (( _run_rc == 0 )); then
            _agent_runtime_turn_success
        else
            _agent_runtime_turn_failure
        fi
        _agent_runtime_stop_codex_app_server
        unset _CODEX_TUI_ARGS _CODEX_RECOVERY_JSON _codex_resume_python _codex_resume_tool
    else
        # ---- 驱动模式：headless codex exec → exec resume 链式驱动 ----
        # 回合1 prompt → thread.started → 每 N 秒发送固定的「继续」。
        if _agent_runtime_stop_file_requested; then
            echo "logs -> ${LOG_FILE}"
            return 0
        fi
        _live_log
        _drv_sid="${AGENT_THREAD_ID:-}"
        if [[ -n "${RESUME_RUN_ID}" ]]; then
            if [[ -z "${_drv_sid}" ]]; then
                echo "###${_NAME}: ERROR: 可恢复会话没有 thread_id，驱动终止###" >&2
                exit 1
            fi
            echo "---- drive: resume thread=${_drv_sid} interval=${DRIVE_INTERVAL}s ----"
        else
            echo "---- drive: prompt round start $(date "+%F-%T") ----"
            _agent_runtime_turn_begin
            if "${_CODEX_BIN}" exec "${CODEX_EXEC_ARGS[@]}" --json -- "${PROMPT}" >>"${LOG_FILE}" 2>&1; then
                _drv_rc=0
            else
                _drv_rc=$?
            fi
            if (( _drv_rc != 0 )); then
                _agent_runtime_turn_failure
                echo "###${_NAME}: ERROR: prompt 回合失败（退出码 ${_drv_rc}），驱动终止###" >&2
                exit "${_drv_rc}"
            fi
            _agent_runtime_turn_success
            _drv_sid="$(_extract_thread_id "${LOG_FILE}")"
            if [[ -z "${_drv_sid}" ]]; then
                echo "###${_NAME}: ERROR: 无法从 ${LOG_FILE} 提取 thread_id，驱动终止###" >&2
                exit 1
            fi
            _agent_runtime_set_session "${_drv_sid}" "${_drv_sid}"
        fi
        echo "---- drive: thread=${_drv_sid} interval=${DRIVE_INTERVAL}s ----"
        echo "---- drive: prompt 已完成，进入继续循环 ----"
        if (( ONCE_MODE )); then
            if [[ -n "${RESUME_RUN_ID}" ]]; then
                _agent_runtime_turn_begin
                if "${_CODEX_BIN}" exec resume "${CODEX_EXEC_ARGS[@]}" --json "${_drv_sid}" -- "继续" >>"${LOG_FILE}" 2>&1; then
                    _agent_runtime_turn_success
                    _agent_runtime_mark finished "resume once"
                    _run_rc=0
                else
                    _run_rc=$?
                    _agent_runtime_turn_failure
                    _agent_runtime_mark failed "resume once 失败" "${_run_rc}"
                fi
            else
                _agent_runtime_mark finished "once 模式"
                _run_rc=0
            fi
            echo "logs -> ${LOG_FILE}"
            return "${_run_rc}"
        fi
        _nudges=0
        _fails=0
        _loop_rc=0
        while :; do
            if _agent_runtime_should_stop "${_nudges}"; then
                break
            fi
            sleep "${DRIVE_INTERVAL}"
            if _agent_runtime_should_stop "${_nudges}"; then
                break
            fi
            _agent_runtime_turn_begin
            if "${_CODEX_BIN}" exec resume "${CODEX_EXEC_ARGS[@]}" --json "${_drv_sid}" -- "继续" >>"${LOG_FILE}" 2>&1; then
                _agent_runtime_turn_success
                _nudges=$((_nudges + 1))
                _fails=0
                echo "---- drive: 继续 #${_nudges} ok $(date "+%F-%T") ----"
            else
                _drv_rc=$?
                _agent_runtime_turn_failure
                _fails=$((_fails + 1))
                echo "###${_NAME}: warning: 继续发送失败 ${_fails}/3（退出码 ${_drv_rc}）###" >&2
                if (( _fails >= 3 )); then
                    echo "###${_NAME}: ERROR: 连续 3 次「继续」失败，驱动循环终止（累计成功 ${_nudges} 次）###" >&2
                    _agent_runtime_mark blocked "连续 3 次继续失败" "${_drv_rc}"
                    _loop_rc=1
                    break
                fi
            fi
        done
        _drive_result="${_loop_rc:-0}"
        unset _drv_sid _drv_rc _nudges _fails _loop_rc
        echo "logs -> ${LOG_FILE}"
        return "${_drive_result}"
    fi

    echo "logs -> ${LOG_FILE}"
    return "${_run_rc:-0}"
}

_migrate_legacy_keys
_migrate_opencode_keys
_agent_config_load
_ensure_utf8_locale || true
_ensure_screen_terminal || true

case "${_AGENT}" in
    claude)   run_claude "$@";;
    opencode) run_opencode "$@";;
    codex)    run_codex "$@";;
    commandcode) run_commandcode "$@";;
esac
_rc=$?
unset PROMPT _PWD
echo "###${_NAME} in ${_PATH} is done......:$(date "+%Y-%m-%d-%H-%M-%S")###"
exit "${_rc}"
