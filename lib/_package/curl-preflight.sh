#!/usr/bin/env bash
# curl 可用性预检：识别系统 curl 前端与 conda libcurl 的 ABI 混搭。
# 用法: bash lib/_package/curl-preflight.sh [安装脚本名]
# 退出: 0 可用；1 不可用（已向 stderr 打印原因与修复方式）
# 原理: LD_LIBRARY_PATH 前置 conda 的 libcurl 后，系统 curl（如 7.29.0）按旧 ABI
#       调用新库，所有请求返回 CURLE_UNSUPPORTED_PROTOCOL(4)，文案是
#       "A requested feature, protocol or option was not found built-in in this libcurl"。

probe_url=${CURL_PREFLIGHT_URL:-https://api.github.com/}
curl_status=0
curl -fsS --max-time 10 -o /dev/null "$probe_url" 2>/dev/null || curl_status=$?

case "$curl_status" in
0) exit 0 ;;
4)
    cat >&2 <<'EOF'
Error: curl 返回状态 4，通常是 LD_LIBRARY_PATH 中的 conda libcurl 遮蔽了系统库，
       导致 curl 前端与 libcurl 版本不匹配（老前端 + 新库，ABI 对不上）。
       可用以下任一方式重试：
         env -u LD_LIBRARY_PATH bash <安装脚本>
         mamba install curl      # 安装与 conda libcurl 匹配的 curl
       诊断：curl --version 若显示前端版本与 libcurl/ 版本不一致即为此问题。
EOF
    exit 1
    ;;
*)
    printf 'Error: curl 预检失败（状态 %s）。请检查网络或代理设置。\n' "$curl_status" >&2
    exit 1
    ;;
esac
