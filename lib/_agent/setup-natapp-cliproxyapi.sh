#!/usr/bin/env bash
# setup-natapp-cliproxyapi.sh — 检查并修复 natapp 隧道与 CLIProxyAPI 的本地协议匹配
#
# 背景：natapp 隧道的 LocalHttps=true 时，客户端会用 TLS 连接 LocalAddr（如 127.0.0.1:8317）；
# 若 CLIProxyAPI 仍是明文 HTTP，公网请求会在本地 TLS 握手阶段失败（curl 报 Empty reply from server）。
# 本脚本用自签证书为 CLIProxyAPI 的 server.tls 开启 HTTPS，并校验本地/公网管理入口。
#
# 用法：
#   bash lib/_agent/setup-natapp-cliproxyapi.sh --check   # 只读检查，不修改任何文件
#   bash lib/_agent/setup-natapp-cliproxyapi.sh           # 对齐 server.tls、按需生成证书、重启服务并校验
#   bash lib/_agent/setup-natapp-cliproxyapi.sh --rotate-management-key  # 轮换管理密钥并写入 ~/env-key.sh（不打印密钥值）
#   bash lib/_agent/setup-natapp-cliproxyapi.sh --help
#
# 环境变量（均有默认值）：
#   CLIPROXYAPI_DIR / CLIPROXYAPI_CONFIG / CLIPROXYAPI_CERT_DIR / CLIPROXYAPI_CERT / CLIPROXYAPI_KEY
#   CLIPROXYAPI_SERVICE（默认 cliproxyapi，用户级 systemd 单元）
#   NATAPP_SERVICE（默认 natapp，系统级 systemd 单元，只读检查状态）
#   NATAPP_DASHBOARD_URL（默认 http://127.0.0.1:4040）
#   NATAPP_PUBLIC_HOST（显式指定公网域名；缺省时从 natapp 本地控制台自动识别）
#   CLI_PROXY_ENV_KEY_FILE（默认 ~/env-key.sh，CLI_PROXY_MANAGEMENT_KEY 唯一保存位置）
#   CLIPROXYAPI_PYTHON（默认 python3）

set -euo pipefail

_CLIPROXYAPI_DIR=${CLIPROXYAPI_DIR:-${HOME}/cliproxyapi}
_CLIPROXYAPI_CONFIG=${CLIPROXYAPI_CONFIG:-${_CLIPROXYAPI_DIR}/config.yaml}
_CLIPROXYAPI_CERT_DIR=${CLIPROXYAPI_CERT_DIR:-${_CLIPROXYAPI_DIR}/certs}
_CLIPROXYAPI_CERT=${CLIPROXYAPI_CERT:-${_CLIPROXYAPI_CERT_DIR}/server.crt}
_CLIPROXYAPI_KEY=${CLIPROXYAPI_KEY:-${_CLIPROXYAPI_CERT_DIR}/server.key}
_CLIPROXYAPI_SERVICE=${CLIPROXYAPI_SERVICE:-cliproxyapi}
_NATAPP_SERVICE=${NATAPP_SERVICE:-natapp}
_NATAPP_DASHBOARD_URL=${NATAPP_DASHBOARD_URL:-http://127.0.0.1:4040}
_NATAPP_PUBLIC_HOST=${NATAPP_PUBLIC_HOST:-}
_PY=${CLIPROXYAPI_PYTHON:-python3}

# 检测结果（供 --check / apply 共用）
_PUBLIC_HOST=''
_LOCAL_PORT='8317'
_LOCAL_ADDR=''
_NATAPP_LOCAL_HTTPS=0
_NATAPP_TUNNELS_FOUND=0
_NATAPP_PUBLIC_URLS=''
_NATAPP_TUNNEL_ERROR=''
_FAIL_COUNT=0

_log() { printf 'ℹ️  %s\n' "$*"; }
_ok() { printf '✅ %s\n' "$*"; }
_warn() { printf '⚠️  %s\n' "$*" >&2; }
_err() { printf '❌ %s\n' "$*" >&2; }
_pass() { printf 'PASS  %s\n' "$*"; }
_fail() { printf 'FAIL  %s\n' "$*"; _FAIL_COUNT=$((_FAIL_COUNT + 1)); }

_usage() {
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

_ensure_deps() {
    if ! command -v "${_PY}" >/dev/null 2>&1; then
        _err "缺少 Python 解释器：${_PY}"
        return 1
    fi
    if ! command -v openssl >/dev/null 2>&1; then
        _err "缺少 openssl，无法生成或校验证书"
        return 1
    fi
    if ! command -v curl >/dev/null 2>&1; then
        _err "缺少 curl，无法探测 HTTP 端点"
        return 1
    fi
    if [[ ! -r "${_CLIPROXYAPI_CONFIG}" ]]; then
        _err "CLIProxyAPI 配置不可读：${_CLIPROXYAPI_CONFIG}"
        return 1
    fi
}

# 从 natapp 本地控制台读取隧道声明，输出 TSV：
#   tunnel <PublicUrl> <LocalAddr> <local_https:0|1>
#   error <message>
_detect_natapp_tunnels() {
    "${_PY}" - "${_NATAPP_DASHBOARD_URL}" <<'PY'
import json
import re
import sys
import urllib.request

url = sys.argv[1].rstrip("/") + "/http/in"
try:
    html = urllib.request.urlopen(url, timeout=5).read().decode("utf-8", "replace")
except Exception as exc:
    print("error " + str(exc).replace("\n", " "))
    raise SystemExit(0)
match = re.search(r'JSON\.parse\("(.*?)"\);', html, re.S)
if not match:
    print("error dashboard 页面未包含隧道数据")
    raise SystemExit(0)
try:
    encoded = match.group(1)
    data = json.loads(json.loads('"' + encoded + '"'))
except Exception as exc:
    print("error 无法解析隧道数据: " + str(exc).replace("\n", " "))
    raise SystemExit(0)
tunnels = (data.get("UiState") or {}).get("Tunnels") or []
for tunnel in tunnels:
    if not isinstance(tunnel, dict):
        continue
    public_url = str(tunnel.get("PublicUrl") or "")
    local_addr = str(tunnel.get("LocalAddr") or "")
    local_https = "1" if tunnel.get("LocalHttps") else "0"
    print("tunnel\t%s\t%s\t%s" % (public_url, local_addr, local_https))
PY
}

# 读取 config.yaml 的 server.port 与 server.tls 状态，输出 key=value
_config_tls_state() {
    "${_PY}" - "${_CLIPROXYAPI_CONFIG}" <<'PY'
import re
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    lines = handle.read().splitlines()

def find_block(name, start, end, parent_indent):
    for idx in range(start, end):
        line = lines[idx]
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip(" "))
        if indent <= parent_indent and line.strip():
            if indent < parent_indent:
                break
            if name and not re.match(r"^" + re.escape(name) + r"\s*:", line.strip()):
                break
        if name and indent == parent_indent + 2 and re.match(r"^" + re.escape(name) + r"\s*:", line.strip()):
            return idx
    return None

def block_end(start, indent):
    idx = start + 1
    while idx < len(lines):
        line = lines[idx]
        if line.strip() and not line.lstrip().startswith("#"):
            cur = len(line) - len(line.lstrip(" "))
            if cur <= indent:
                break
        idx += 1
    return idx

server_start = None
for i, line in enumerate(lines):
    if re.match(r"^server\s*:\s*(#.*)?$", line):
        server_start = i
        break
if server_start is None:
    print("enable=0\ncert=\nkey=\nport=8317\nfound=0")
    raise SystemExit(0)
server_end = block_end(server_start, 0)

port = "8317"
tls_line = None
tls_indent = 2
for i in range(server_start + 1, server_end):
    line = lines[i]
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        continue
    indent = len(line) - len(line.lstrip(" "))
    m = re.match(r"^port\s*:\s*([^#]+)", stripped)
    if m and indent == 2:
        port = m.group(1).strip().strip('"\'')
    m = re.match(r"^tls\s*:\s*(#.*)?$", stripped)
    if m and indent == 2:
        tls_line = i
        tls_indent = indent

enable = "0"
cert = ""
key = ""
if tls_line is not None:
    tls_end = block_end(tls_line, tls_indent)
    for i in range(tls_line + 1, tls_end):
        stripped = lines[i].strip()
        if not stripped or stripped.startswith("#"):
            continue
        m = re.match(r"^(enable|cert|key)\s*:\s*(.*)$", stripped)
        if not m:
            continue
        raw = m.group(2).split("#", 1)[0].strip().strip('"\'')
        if m.group(1) == "enable":
            enable = "1" if raw.lower() in ("true", "yes", "on", "1") else "0"
        elif m.group(1) == "cert":
            cert = raw
        elif m.group(1) == "key":
            key = raw
print("found=1")
print("port=" + port)
print("enable=" + enable)
print("cert=" + cert)
print("key=" + key)
PY
}

# 幂等更新 server.tls 三项；已一致时退出码 3（不修改文件），否则备份并原子写回
_patch_config_tls() {
    "${_PY}" - "${_CLIPROXYAPI_CONFIG}" "${1:-0}" "${_CLIPROXYAPI_CERT}" "${_CLIPROXYAPI_KEY}" <<'PY'
import os
import re
import shutil
import sys
import tempfile
import time

path, enable_flag, cert_path, key_path = sys.argv[1:5]
enable_on = enable_flag == "1"
with open(path, encoding="utf-8") as handle:
    lines = handle.read().splitlines()
original = list(lines)

server_start = None
for i, line in enumerate(lines):
    if re.match(r"^server\s*:\s*(#.*)?$", line):
        server_start = i
        break
if server_start is None:
    raise SystemExit("config.yaml 缺少 server: 顶层段")

def block_end(start, indent):
    idx = start + 1
    while idx < len(lines):
        line = lines[idx]
        if line.strip() and not line.lstrip().startswith("#"):
            cur = len(line) - len(line.lstrip(" "))
            if cur <= indent:
                break
        idx += 1
    return idx

server_end = block_end(server_start, 0)
tls_line = None
tls_indent = 2
for i in range(server_start + 1, server_end):
    stripped = lines[i].strip()
    if not stripped or stripped.startswith("#"):
        continue
    indent = len(lines[i]) - len(lines[i].lstrip(" "))
    if indent == 2 and re.match(r"^tls\s*:\s*(#.*)?$", stripped):
        tls_line = i
        tls_indent = indent
        break
wanted = {
    "enable": "true" if enable_on else "false",
    "cert": ('"' + cert_path + '"') if enable_on else '""',
    "key": ('"' + key_path + '"') if enable_on else '""',
}
if tls_line is None:
    block = ["  tls:", "    enable: " + wanted["enable"], "    cert: " + wanted["cert"], "    key: " + wanted["key"]]
    lines[server_start + 1:server_start + 1] = block
else:
    tls_end = block_end(tls_line, tls_indent)
    seen = set()
    child_indent = "    "
    for i in range(tls_line + 1, tls_end):
        stripped = lines[i].strip()
        if not stripped or stripped.startswith("#"):
            continue
        m = re.match(r"^(\s*)(enable|cert|key)\s*:\s*(.*)$", lines[i])
        if not m:
            continue
        name = m.group(2)
        child_indent = m.group(1)
        seen.add(name)
        tail = ""
        if "#" in m.group(3):
            tail = " #" + m.group(3).split("#", 1)[1].rstrip()
        lines[i] = "%s%s: %s%s" % (m.group(1), name, wanted[name], tail)
    insert_at = tls_end
    for name in ("enable", "cert", "key"):
        if name not in seen:
            lines.insert(insert_at, "%s%s: %s" % (child_indent, name, wanted[name]))
            insert_at += 1

def normalize(text):
    return re.sub(r"\s+", " ", text)

if [normalize(line) for line in lines] == [normalize(line) for line in original]:
    raise SystemExit(3)

parent = os.path.dirname(os.path.abspath(path))
backup = "%s.bak.%s-%s" % (path, time.strftime("%Y%m%d-%H%M%S"), os.getpid())
shutil.copy2(path, backup)
try:
    os.chmod(backup, 0o600)
except OSError:
    pass
mode = os.stat(path).st_mode & 0o777
fd, tmp_path = tempfile.mkstemp(prefix=".config.", dir=parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")
    os.chmod(tmp_path, mode)
    os.replace(tmp_path, path)
finally:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
print("changed=1")
print("backup=" + backup)
PY
}

_cert_matches() {
    [[ -s "${_CLIPROXYAPI_CERT}" && -s "${_CLIPROXYAPI_KEY}" ]] || return 1
    openssl x509 -in "${_CLIPROXYAPI_CERT}" -noout -checkend 604800 >/dev/null 2>&1 || return 1
    local san cert_pub key_pub
    san="$(openssl x509 -in "${_CLIPROXYAPI_CERT}" -noout -ext subjectAltName 2>/dev/null || true)"
    [[ "${san}" == *"IP Address:127.0.0.1"* ]] || return 1
    if [[ -n "${_PUBLIC_HOST}" ]]; then
        [[ "${san}" == *"DNS:${_PUBLIC_HOST}"* ]] || return 1
    fi
    cert_pub="$(openssl x509 -in "${_CLIPROXYAPI_CERT}" -noout -pubkey 2>/dev/null | openssl sha256 2>/dev/null || true)"
    key_pub="$(openssl pkey -in "${_CLIPROXYAPI_KEY}" -pubout 2>/dev/null | openssl sha256 2>/dev/null || true)"
    [[ -n "${cert_pub}" && "${cert_pub}" == "${key_pub}" ]]
}

_ensure_cert() {
    if _cert_matches; then
        _ok "自签证书已可用：${_CLIPROXYAPI_CERT}"
        return 0
    fi
    local cn="${_PUBLIC_HOST:-localhost}"
    local san="DNS:localhost,IP:127.0.0.1"
    if [[ -n "${_PUBLIC_HOST}" ]]; then
        san="DNS:${_PUBLIC_HOST},${san}"
    fi
    mkdir -p "${_CLIPROXYAPI_CERT_DIR}"
    chmod 700 "${_CLIPROXYAPI_CERT_DIR}" 2>/dev/null || true
    if [[ -e "${_CLIPROXYAPI_CERT}" || -e "${_CLIPROXYAPI_KEY}" ]]; then
        local ts
        ts="$(date +%Y%m%d-%H%M%S)"
        [[ -e "${_CLIPROXYAPI_CERT}" ]] && cp -p "${_CLIPROXYAPI_CERT}" "${_CLIPROXYAPI_CERT}.bak.${ts}"
        [[ -e "${_CLIPROXYAPI_KEY}" ]] && cp -p "${_CLIPROXYAPI_KEY}" "${_CLIPROXYAPI_KEY}.bak.${ts}"
    fi
    (
        umask 077
        openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
            -keyout "${_CLIPROXYAPI_KEY}" -out "${_CLIPROXYAPI_CERT}" \
            -subj "/CN=${cn}" -addext "subjectAltName=${san}" >/dev/null 2>&1
    ) || {
        _err "生成自签证书失败"
        return 1
    }
    chmod 600 "${_CLIPROXYAPI_KEY}"
    chmod 644 "${_CLIPROXYAPI_CERT}"
    _ok "已生成自签证书：${_CLIPROXYAPI_CERT}（SAN: ${san}）"
}

_local_curl_args() {
    if [[ "${_CONFIG_TLS_ENABLE}" == "1" ]]; then
        _LOCAL_SCHEME="https"
        _LOCAL_CURL_ARGS=(-ksS)
    else
        _LOCAL_SCHEME="http"
        _LOCAL_CURL_ARGS=(-sS)
    fi
}

_local_manage_page_code() {
    _local_curl_args
    curl "${_LOCAL_CURL_ARGS[@]}" -m 5 -o /dev/null -w '%{http_code}' \
        "${_LOCAL_SCHEME}://127.0.0.1:${_LOCAL_PORT}/management.html" 2>/dev/null || true
}

_local_manage_page_sha256() {
    _local_curl_args
    curl "${_LOCAL_CURL_ARGS[@]}" --compressed -m 10 \
        "${_LOCAL_SCHEME}://127.0.0.1:${_LOCAL_PORT}/management.html" 2>/dev/null |
        sha256sum | awk '{print $1}'
}

_probe_target_ready() {
    local enable=${1:-0} scheme="http"
    local -a args=(-sS)
    if [[ "${enable}" == "1" ]]; then
        scheme="https"
        args=(-ksS)
    fi
    [[ "$(curl "${args[@]}" -m 5 -o /dev/null -w '%{http_code}' \
        "${scheme}://127.0.0.1:${_LOCAL_PORT}/management.html" 2>/dev/null || true)" == "200" ]]
}

_desired_tls_enable() {
    if [[ "${_NATAPP_TUNNELS_FOUND}" == "1" ]]; then
        printf '%s\n' "${_NATAPP_LOCAL_HTTPS}"
        return 0
    fi
    case "${CLIPROXYAPI_TLS_ENABLE:-}" in
        0|1)
            printf '%s\n' "${CLIPROXYAPI_TLS_ENABLE}"
            return 0
            ;;
    esac
    return 1
}

_restart_cliproxyapi() {
    local target_tls=${1:-0}
    local runtime_dir=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
    if [[ -d "${runtime_dir}" ]]; then
        export XDG_RUNTIME_DIR="${runtime_dir}"
    fi
    if ! systemctl --user restart "${_CLIPROXYAPI_SERVICE}"; then
        _err "重启用户服务 ${_CLIPROXYAPI_SERVICE} 失败（确认 systemd user bus 与 XDG_RUNTIME_DIR）"
        return 1
    fi
    local i proto="HTTP"
    [[ "${target_tls}" == "1" ]] && proto="HTTPS"
    for i in $(seq 1 20); do
        if _probe_target_ready "${target_tls}"; then
            _ok "CLIProxyAPI 已以 ${proto} 启动（127.0.0.1:${_LOCAL_PORT}）"
            return 0
        fi
        sleep 0.5
    done
    _err "等待本地 ${proto} 管理页超时；最近日志："
    journalctl --user -u "${_CLIPROXYAPI_SERVICE}" -n 20 --no-pager 2>/dev/null || true
    return 1
}

# 读取并缓存配置与 natapp 隧道信息
_load_state() {
    local state found enable cert key port
    state="$(_config_tls_state)"
    found="$(printf '%s\n' "${state}" | sed -n 's/^found=//p')"
    port="$(printf '%s\n' "${state}" | sed -n 's/^port=//p')"
    enable="$(printf '%s\n' "${state}" | sed -n 's/^enable=//p')"
    cert="$(printf '%s\n' "${state}" | sed -n 's/^cert=//p')"
    key="$(printf '%s\n' "${state}" | sed -n 's/^key=//p')"
    _CONFIG_FOUND="${found:-0}"
    _CONFIG_PORT="${port:-8317}"
    _CONFIG_TLS_ENABLE="${enable:-0}"
    _CONFIG_TLS_CERT="${cert:-}"
    _CONFIG_TLS_KEY="${key:-}"
    _LOCAL_PORT="${_CONFIG_PORT}"
    _NATAPP_TUNNELS_FOUND=0
    _NATAPP_LOCAL_HTTPS=0
    _NATAPP_PUBLIC_URLS=''
    _NATAPP_LOCAL_ADDR=''
    _NATAPP_TUNNEL_ERROR=''
    local line kind a b c
    while IFS=$'\t' read -r kind a b c; do
        case "${kind}" in
            tunnel)
                _NATAPP_TUNNELS_FOUND=1
                _NATAPP_PUBLIC_URLS="${_NATAPP_PUBLIC_URLS} ${a}"
                [[ -n "${_NATAPP_LOCAL_ADDR}" ]] || _NATAPP_LOCAL_ADDR="${b}"
                [[ "${c}" == "1" ]] && _NATAPP_LOCAL_HTTPS=1
                ;;
            error) _NATAPP_TUNNEL_ERROR="${a}" ;;
        esac
    done < <(_detect_natapp_tunnels || true)
    _PUBLIC_HOST="${_NATAPP_PUBLIC_HOST}"
    if [[ -z "${_PUBLIC_HOST}" && -n "${_NATAPP_PUBLIC_URLS}" ]]; then
        local url host
        for url in ${_NATAPP_PUBLIC_URLS}; do
            case "${url}" in
                https://*)
                    host="${url#https://}"
                    host="${host%%/*}"
                    _PUBLIC_HOST="${host}"
                    break
                    ;;
            esac
        done
    fi
}

_run_checks() {
    _FAIL_COUNT=0
    local state_port="${_LOCAL_PORT}"

    if [[ "${_CONFIG_FOUND:-0}" != "1" ]]; then
        _fail "config.yaml 缺少 server: 段（${_CLIPROXYAPI_CONFIG}）"
        _err "共 ${_FAIL_COUNT} 项检查失败"
        return 1
    fi
    _pass "config.yaml 存在 server 段，监听端口 ${state_port}"

    if [[ "${_CONFIG_TLS_ENABLE}" == "1" ]]; then
        _pass "server.tls.enable=true（本地 HTTPS）"
    else
        _pass "server.tls.enable=false（本地 HTTP）"
    fi
    if [[ "${_CONFIG_TLS_ENABLE}" == "1" ]]; then
        if [[ "${_CONFIG_TLS_CERT}" == "${_CLIPROXYAPI_CERT}" && "${_CONFIG_TLS_KEY}" == "${_CLIPROXYAPI_KEY}" ]]; then
            _pass "证书路径与脚本一致：${_CLIPROXYAPI_CERT}"
        else
            _fail "server.tls 证书路径不一致：cert=${_CONFIG_TLS_CERT:-<空>} key=${_CONFIG_TLS_KEY:-<空>}"
        fi
        if _cert_matches; then
            _pass "证书有效且 SAN 覆盖 127.0.0.1 / ${_PUBLIC_HOST:-localhost}"
        else
            _fail "证书缺失、过期、SAN 不匹配或与私钥不配对"
        fi
    fi

    if [[ "${_NATAPP_TUNNELS_FOUND}" == "1" ]]; then
        _pass "natapp 本地控制台可读：LocalAddr=${_NATAPP_LOCAL_ADDR} LocalHttps=${_NATAPP_LOCAL_HTTPS}"
        if [[ "${_NATAPP_LOCAL_HTTPS}" == "1" && "${_CONFIG_TLS_ENABLE}" != "1" ]]; then
            _fail "natapp 隧道要求本地 HTTPS，但 CLIProxyAPI 未开启 TLS"
        fi
        if [[ "${_NATAPP_LOCAL_HTTPS}" == "0" && "${_CONFIG_TLS_ENABLE}" == "1" ]]; then
            _fail "natapp 隧道使用本地 HTTP，但 CLIProxyAPI 已开启 TLS，两者不匹配"
        fi
        local tunnel_port="${_NATAPP_LOCAL_ADDR##*:}"
        if [[ -n "${tunnel_port}" && "${tunnel_port}" != "${state_port}" ]]; then
            _fail "natapp 隧道 LocalAddr 端口 ${tunnel_port} 与 CLIProxyAPI 端口 ${state_port} 不一致"
        fi
    else
        _warn "未能读取 natapp 本地控制台（${_NATAPP_TUNNEL_ERROR:-无响应}），跳过隧道协议比对"
    fi

    _local_curl_args
    local local_code local_sha local_proto="HTTP"
    [[ "${_LOCAL_SCHEME}" == "https" ]] && local_proto="HTTPS"
    local_code="$(_local_manage_page_code)"
    if [[ "${local_code}" == "200" ]]; then
        local_sha="$(_local_manage_page_sha256 || true)"
        _pass "本地 ${local_proto} 管理页 200（sha256 ${local_sha:0:12}…）"
    else
        _fail "本地 ${local_proto} 管理页探测失败（HTTP ${local_code:-000}）：${_LOCAL_SCHEME}://127.0.0.1:${state_port}/management.html"
        local_sha=""
    fi

    if systemctl is-active --quiet "${_NATAPP_SERVICE}" 2>/dev/null; then
        _pass "natapp 服务 ${_NATAPP_SERVICE} 正在运行"
    else
        _fail "natapp 服务 ${_NATAPP_SERVICE} 未运行（需 root 查看：systemctl status ${_NATAPP_SERVICE}）"
    fi

    if [[ -z "${_PUBLIC_HOST}" ]]; then
        _fail "未识别公网域名；请设置 NATAPP_PUBLIC_HOST 或确认 natapp 控制台可访问"
    else
        local pub_code pub_err pub_sha=""
        pub_code="$(curl -sS -m 30 -o /dev/null -w '%{http_code}' "https://${_PUBLIC_HOST}/management.html" 2>/dev/null || true)"
        if [[ "${pub_code}" == "200" ]]; then
            if pub_sha="$(curl -sS --compressed -m 90 "https://${_PUBLIC_HOST}/management.html" 2>/dev/null |
                sha256sum | awk '{print $1}')"; then
                _pass "公网管理页 200：https://${_PUBLIC_HOST}/management.html（sha256 ${pub_sha:0:12}…）"
                if [[ -n "${local_sha}" && "${pub_sha}" != "${local_sha}" ]]; then
                    _fail "公网与本地 management.html 内容哈希不一致（本地 ${local_sha:0:12}…，公网 ${pub_sha:0:12}…）"
                fi
            else
                pub_sha=""
                _warn "公网管理页返回 200，但下载内容哈希失败（隧道带宽较慢或超时）"
                _pass "公网管理页 200：https://${_PUBLIC_HOST}/management.html（内容哈希未取得）"
            fi
        else
            pub_err="$(curl -sS -m 30 -o /dev/null -w '%{errormsg}' "https://${_PUBLIC_HOST}/management.html" 2>&1 | tail -n 1 || true)"
            _fail "公网管理页失败：https://${_PUBLIC_HOST}/management.html（HTTP ${pub_code:-000}，${pub_err}）"
        fi
        local api_code
        api_code="$(curl -sS -m 30 -o /dev/null -w '%{http_code}' "https://${_PUBLIC_HOST}/v0/management/config" 2>/dev/null || true)"
        case "${api_code}" in
            401|403) _pass "公网管理 API 未带密钥返回 ${api_code}（鉴权门生效）" ;;
            200) _fail "公网管理 API 未带密钥返回 200，管理密钥未生效！" ;;
            *) _fail "公网管理 API 探测返回 HTTP ${api_code:-000}" ;;
        esac
    fi

    if (( _FAIL_COUNT == 0 )); then
        _ok "全部检查通过"
        return 0
    fi
    _err "共 ${_FAIL_COUNT} 项检查失败"
    return 1
}

_rotate_management_secret() {
    "${_PY}" - "${_CLIPROXYAPI_CONFIG}" "${1}" <<'PY'
import os
import re
import secrets
import shlex
import shutil
import sys
import tempfile
import time

path, env_key_file = sys.argv[1:3]
with open(path, encoding="utf-8") as handle:
    lines = handle.read().splitlines()

mgmt_start = None
for i, line in enumerate(lines):
    if re.match(r"^management\s*:\s*(#.*)?$", line):
        mgmt_start = i
        break
if mgmt_start is None:
    raise SystemExit("config.yaml 缺少 management: 顶层段")
mgmt_end = len(lines)
for i in range(mgmt_start + 1, len(lines)):
    line = lines[i]
    if line.strip() and not line.lstrip().startswith("#"):
        indent = len(line) - len(line.lstrip(" "))
        if indent == 0:
            mgmt_end = i
            break
target = None
for i in range(mgmt_start + 1, mgmt_end):
    match = re.match(r"^(\s*)secret-key\s*:\s*(.*)$", lines[i])
    if match:
        target = (i, match.group(1))
        break
if target is None:
    raise SystemExit("config.yaml 的 management 段缺少 secret-key 行")

secret = secrets.token_urlsafe(36)
idx, indent = target
tail = ""
value_part = lines[idx].split(":", 1)[1]
if "#" in value_part:
    tail = " #" + value_part.split("#", 1)[1].strip()
lines[idx] = "%ssecret-key: \"%s\"%s" % (indent, secret, tail)

# 同步 ~/env-key.sh 的 CLI_PROXY_MANAGEMENT_KEY（唯一密钥保存位置）
try:
    env_original = open(env_key_file, encoding="utf-8").read()
    env_mode = os.stat(env_key_file).st_mode & 0o777
except OSError:
    env_original = ""
    env_mode = 0o600
env_lines = env_original.splitlines()
new_export = "export CLI_PROXY_MANAGEMENT_KEY=" + shlex.quote(secret)
active_idx = []
for i, line in enumerate(env_lines):
    match = re.match(r"^\s*export\s+CLI_PROXY_MANAGEMENT_KEY\s*=", line)
    if match:
        active_idx.append(i)
if active_idx:
    env_lines[active_idx[0]] = new_export
    for i in reversed(active_idx[1:]):
        del env_lines[i]
else:
    insert_at = None
    for i, line in enumerate(env_lines):
        if re.match(r"^\s*#\s*export\s+CLI_PROXY_MANAGEMENT_KEY\s*=", line):
            insert_at = i + 1
    if insert_at is not None:
        env_lines.insert(insert_at, new_export)
    else:
        if env_lines and env_lines[-1].strip():
            env_lines.append("")
        if "# CLIProxyAPI (cpa)" not in [line.strip() for line in env_lines]:
            env_lines.append("# CLIProxyAPI (cpa)")
        env_lines.append(new_export)
new_env_text = "\n".join(env_lines) + "\n"

parent = os.path.dirname(os.path.abspath(path))
backup = "%s.bak.%s-%s" % (path, time.strftime("%Y%m%d-%H%M%S"), os.getpid())
shutil.copy2(path, backup)
try:
    os.chmod(backup, 0o600)
except OSError:
    pass
mode = os.stat(path).st_mode & 0o777

def atomic_write(target_path, text, target_mode):
    target_dir = os.path.dirname(os.path.abspath(target_path)) or "."
    fd, tmp_path = tempfile.mkstemp(prefix="." + os.path.basename(target_path) + ".", dir=target_dir)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(tmp_path, target_mode)
        os.replace(tmp_path, target_path)
    finally:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)

try:
    atomic_write(path, "\n".join(lines) + "\n", mode)
    atomic_write(env_key_file, new_env_text, 0o600)
except Exception:
    shutil.copy2(backup, path)
    if env_original:
        try:
            atomic_write(env_key_file, env_original, env_mode)
        except OSError:
            pass
    raise
print("backup=" + backup)
print("env_key_file=" + env_key_file)
PY
}

_env_key_active_value() {
    "${_PY}" - "$1" "$2" <<'PY'
import re
import shlex
import sys

path, name = sys.argv[1:3]
value = ""
try:
    lines = open(path, encoding="utf-8").read().splitlines()
except OSError:
    lines = []
for line in lines:
    stripped = line.strip()
    if not stripped or stripped.startswith("#"):
        continue
    match = re.match(r"^export\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$", stripped)
    if match and match.group(1) == name:
        raw = match.group(2).strip()
        try:
            parts = shlex.split(raw, posix=True)
        except ValueError:
            parts = []
        value = parts[0] if parts else raw.strip("'\"")
print(value)
PY
}

_run_management_key_checks() {
    local env_key_file=$1
    local key
    key="$(_env_key_active_value "${env_key_file}" CLI_PROXY_MANAGEMENT_KEY)"
    if [[ -z "${key}" ]]; then
        _err "未在 ${env_key_file} 中找到有效的 CLI_PROXY_MANAGEMENT_KEY"
        return 1
    fi
    local scheme="http" code
    local -a args=(-sS)
    if [[ "${_CONFIG_TLS_ENABLE}" == "1" ]]; then
        scheme="https"
        args=(-ksS)
    fi
    local base="${scheme}://127.0.0.1:${_LOCAL_PORT}"
    code="$(curl "${args[@]}" -m 10 -o /dev/null -w '%{http_code}' "${base}/v0/management/config" 2>/dev/null || true)"
    case "${code}" in
        401|403) _pass "本地管理 API 未带密钥返回 ${code}" ;;
        *) _fail "本地管理 API 未带密钥探测异常：HTTP ${code:-000}" ;;
    esac
    code="$(printf 'header = "Authorization: Bearer %s"\n' "${key}" |
        curl "${args[@]}" -K - -m 10 -o /dev/null -w '%{http_code}' "${base}/v0/management/config" 2>/dev/null || true)"
    if [[ "${code}" == "200" ]]; then
        _pass "本地管理 API 使用新密钥返回 200"
    else
        _fail "本地管理 API 使用新密钥失败：HTTP ${code:-000}"
    fi
    if [[ -n "${_PUBLIC_HOST}" ]]; then
        local pub_base="https://${_PUBLIC_HOST}"
        code="$(curl -sS -m 30 -o /dev/null -w '%{http_code}' "${pub_base}/v0/management/config" 2>/dev/null || true)"
        case "${code}" in
            401|403) _pass "公网管理 API 未带密钥返回 ${code}" ;;
            *) _fail "公网管理 API 未带密钥探测异常：HTTP ${code:-000}" ;;
        esac
        code="$(printf 'header = "Authorization: Bearer %s"\n' "${key}" |
            curl -sS -K - -m 30 -o /dev/null -w '%{http_code}' "${pub_base}/v0/management/config" 2>/dev/null || true)"
        if [[ "${code}" == "200" ]]; then
            _pass "公网管理 API 使用新密钥返回 200"
        else
            _fail "公网管理 API 使用新密钥失败：HTTP ${code:-000}"
        fi
    fi
    if (( _FAIL_COUNT == 0 )); then
        _ok "管理密钥已轮换；新密钥明文保存在 ${env_key_file} 的 CLI_PROXY_MANAGEMENT_KEY（权限 600），config.yaml 中为哈希（重启后）"
        _warn "脚本未打印新密钥；需要查看时请在本机终端执行 source ${env_key_file} 后 printenv CLI_PROXY_MANAGEMENT_KEY"
        return 0
    fi
    _err "管理密钥校验失败"
    return 1
}

_rotate_management_key() {
    _load_state
    local env_key_file=${CLI_PROXY_ENV_KEY_FILE:-${HOME}/env-key.sh}
    local out
    if ! out="$(_rotate_management_secret "${env_key_file}")"; then
        _err "更新管理密钥失败"
        return 1
    fi
    printf '%s\n' "${out}" | sed 's/^/ℹ️  /'
    env_key_file="$(printf '%s\n' "${out}" | sed -n 's/^env_key_file=//p')"
    _restart_cliproxyapi "${_CONFIG_TLS_ENABLE}" || return 1
    _load_state
    _FAIL_COUNT=0
    _run_management_key_checks "${env_key_file}"
}

_apply() {
    _load_state
    local desired patch_rc=0 patch_out
    if ! desired="$(_desired_tls_enable)"; then
        _err "无法从 natapp 本地控制台识别隧道本地协议；请设置 CLIPROXYAPI_TLS_ENABLE=0|1"
        return 1
    fi
    if [[ "${desired}" == "1" ]]; then
        _ensure_cert || return 1
    fi

    patch_out="$(_patch_config_tls "${desired}")" || patch_rc=$?
    case "${patch_rc}" in
        0)
            _ok "已更新 ${_CLIPROXYAPI_CONFIG} 的 server.tls（enable=${desired}）"
            printf '%s\n' "${patch_out}" | sed 's/^/ℹ️  /'
            ;;
        3) _ok "config.yaml 的 server.tls 已是目标配置（enable=${desired}），无需修改" ;;
        *)
            _err "更新 config.yaml 失败"
            return 1
            ;;
    esac

    if [[ "${patch_rc}" == "0" ]] || ! _probe_target_ready "${desired}"; then
        _restart_cliproxyapi "${desired}" || return 1
    fi

    _load_state
    _run_checks
}

main() {
    local mode="apply"
    while (( $# )); do
        case "$1" in
            --check) mode="check" ;;
            --apply) mode="apply" ;;
            --rotate-management-key) mode="rotate" ;;
            --help | -h)
                _usage
                return 0
                ;;
            *)
                _err "未知参数：$1"
                _usage >&2
                return 2
                ;;
        esac
        shift
    done

    _ensure_deps || return 1
    _load_state
    if [[ "${mode}" == "check" ]]; then
        _run_checks
        return $?
    fi
    if [[ "${mode}" == "rotate" ]]; then
        _rotate_management_key
        return $?
    fi
    _apply
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" ]]; then
    main "$@"
fi
