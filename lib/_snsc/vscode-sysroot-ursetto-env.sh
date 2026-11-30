#!/bin/sh
# SNSC VS Code Server sysroot 一键安装器
#
# 作用: 把预编译 sysroot 解压到 $HOME/.vscode-server，安装 sysroot.sh，
#       并以幂等方式把 source 行写入 $HOME/.bashrc，供 CentOS 7 等
#       旧 glibc 节点运行 VS Code Remote Server 使用。
# 参考:
#   https://code.visualstudio.com/docs/remote/faq#_can-i-run-vs-code-server-on-older-linux-distributions
#   https://github.com/ursetto/vscode-sysroot
#
# 用法: sh vscode-sysroot-ursetto-env.sh [选项]
#   --check       只做只读预检，不修改任何文件（通过返回 0，否则 1）
#   -f, --force   重新解压 sysroot 并覆盖已安装的 sysroot.sh
#   --no-bashrc   不改动 $HOME/.bashrc
#   -q, --quiet   只输出警告与错误
#   -h, --help    显示本帮助
#
# 资源按脚本所在目录定位，安装目标取自 $HOME，因此可从任意克隆位置执行；
# 重复执行是幂等的。

sourced=0
if [ -n "${BASH_SOURCE-}" ] && [ "$BASH_SOURCE" != "$0" ]; then
    sourced=1
fi
# 以脚本文件方式执行时 $0 必然指向真实文件；否则是被 source 或经 stdin 管道执行
[ -f "$0" ] || sourced=1
if [ "$sourced" -eq 1 ]; then
    printf '%s\n' "[snsc-sysroot] 请以脚本文件方式执行（不要 source，也不要从 stdin 管道执行）。" >&2
    printf '%s\n' "[snsc-sysroot]   sh /path/to/vscode-sysroot-ursetto-env.sh [--check|--force|--no-bashrc|-q]" >&2
    return 1 2>/dev/null || exit 1
fi

set -u

usage() {
    cat <<'USAGE'
用法: sh vscode-sysroot-ursetto-env.sh [选项]

选项:
  --check       只做只读预检，不修改任何文件（通过返回 0，否则 1）
  -f, --force   重新解压 sysroot 并覆盖已安装的 sysroot.sh
  --no-bashrc   不改动 $HOME/.bashrc
  -q, --quiet   只输出警告与错误
  -h, --help    显示本帮助

环境变量:
  SNSC_SYSROOT_TGZ  覆盖 sysroot 压缩包路径
USAGE
}

quiet=0
check_only=0
force=0
update_bashrc=1

while [ $# -gt 0 ]; do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --check) check_only=1 ;;
        -f|--force) force=1 ;;
        --no-bashrc) update_bashrc=0 ;;
        -q|--quiet) quiet=1 ;;
        --) shift; break ;;
        -*) printf '[snsc-sysroot] 未知选项: %s\n' "$1" >&2; usage >&2; exit 2 ;;
        *) printf '[snsc-sysroot] 多余参数: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

log() {
    [ "$quiet" -eq 1 ] || printf '[snsc-sysroot] %s\n' "$*"
}

warn() {
    printf '[snsc-sysroot] 警告: %s\n' "$*" >&2
}

die() {
    printf '[snsc-sysroot] 错误: %s\n' "$*" >&2
    exit 1
}

case $0 in
    */*) script_dir=$(CDPATH= cd -P -- "${0%/*}" 2>/dev/null && pwd -P) ;;
    *) script_dir=$(pwd -P) ;;
esac
[ -n "$script_dir" ] || die "无法定位脚本所在目录"

tgz=${SNSC_SYSROOT_TGZ:-$script_dir/vscode-sysroot-x86_64-linux-gnu.tgz}
conf=$script_dir/sysroot.sh
[ -n "${HOME:-}" ] || die "HOME 未设置，无法确定安装目标"

dest=$HOME/.vscode-server
linker=$dest/sysroot/lib/ld-linux-x86-64.so.2
patchelf=$dest/sysroot/usr/bin/patchelf
target_conf=$dest/sysroot.sh
bashrc=$HOME/.bashrc
bashrc_line='if [ -f "$HOME/.vscode-server/sysroot.sh" ]; then . "$HOME/.vscode-server/sysroot.sh"; fi'
bashrc_legacy='source ~/.vscode-server/sysroot.sh'

if [ "$check_only" -eq 1 ]; then
    ok=0
    bad=0
    pass() { ok=$((ok + 1)); printf '[snsc-sysroot] [通过] %s\n' "$1"; }
    fail() { bad=$((bad + 1)); printf '[snsc-sysroot] [失败] %s\n' "$1" >&2; }

    printf '[snsc-sysroot] 预检开始（只读，无写入）\n'

    if [ -r "$tgz" ]; then
        pass "压缩包可读: $tgz"
    else
        fail "压缩包不可读: $tgz"
    fi

    if [ -r "$conf" ]; then
        pass "配置文件可读: $conf"
    else
        fail "配置文件不可读: $conf"
    fi

    if command -v tar >/dev/null 2>&1 && tar -tzf "$tgz" >/dev/null 2>&1; then
        pass "压缩包结构可解析"
    else
        fail "压缩包无法解析，可能已损坏: $tgz"
    fi

    if [ -f "$linker" ] && [ -x "$patchelf" ]; then
        pass "sysroot 已安装且完整: $dest/sysroot"
    else
        fail "sysroot 未安装或缺少关键文件: $dest/sysroot"
    fi

    if [ -f "$target_conf" ]; then
        pass "已安装 sysroot.sh: $target_conf"
    else
        fail "未安装 sysroot.sh: $target_conf"
    fi

    if [ -f "$bashrc" ] && { grep -Fqx "$bashrc_line" "$bashrc" 2>/dev/null || grep -Fqx "$bashrc_legacy" "$bashrc" 2>/dev/null; }; then
        pass "~/.bashrc 已包含 source 行"
    else
        fail "~/.bashrc 缺少 source 行（或文件不存在）"
    fi

    printf '[snsc-sysroot] 预检结束: 通过 %s 项，失败 %s 项\n' "$ok" "$bad"
    [ "$bad" -eq 0 ] || exit 1
    exit 0
fi

if [ ! -d "$dest" ]; then
    mkdir -p "$dest" || die "无法创建目录: $dest"
    log "已创建目录: $dest"
fi
[ -w "$dest" ] || die "目标目录不可写: $dest（请检查权限）"

if [ "$force" -eq 0 ] && [ -f "$linker" ] && [ -x "$patchelf" ]; then
    log "sysroot 已安装且完整，跳过解压: $dest/sysroot（--force 可强制重装）"
else
    log "校验压缩包: $tgz"
    tar -tzf "$tgz" >/dev/null 2>&1 || die "压缩包无法读取，可能已损坏: $tgz"

    tar_opts=
    if tar --help 2>/dev/null | grep -q -- '--no-same-owner'; then
        tar_opts=--no-same-owner
    fi

    # sysroot 内目录为只读权限，不能原地覆盖解压；先解压到同目录暂存区再整体替换
    staging=
    cleanup_staging() {
        if [ -n "$staging" ] && [ -d "$staging" ]; then
            chmod -R u+rwX "$staging" 2>/dev/null
            rm -rf "$staging" 2>/dev/null
        fi
    }
    trap cleanup_staging 0
    trap 'cleanup_staging; exit 130' HUP INT TERM

    staging=$dest/.sysroot.staging.$$
    log "解压 sysroot 到暂存区: $staging"
    mkdir "$staging" || die "无法创建暂存目录: $staging（请检查磁盘空间与目录权限）"
    # shellcheck disable=SC2086
    tar -xzf "$tgz" -C "$staging" $tar_opts || die "解压失败: $tgz（请检查磁盘空间与目录权限）"
    [ -f "$staging/sysroot/lib/ld-linux-x86-64.so.2" ] ||
        die "解压结果缺少动态链接器: $staging/sysroot/lib/ld-linux-x86-64.so.2"

    if [ -e "$dest/sysroot" ]; then
        backup=$dest/sysroot.bak.$(date +%Y%m%d-%H%M%S)
        # 只读目录跨父目录 rename 需要临时写权限（EACCES 的常见来源）
        chmod u+w "$dest/sysroot" 2>/dev/null || true
        mv "$dest/sysroot" "$backup" || die "无法备份旧 sysroot: $dest/sysroot"
        chmod u-w "$backup" 2>/dev/null || true
        log "旧 sysroot 已备份: $backup（确认新版可用后可自行删除）"
    fi

    chmod u+w "$staging/sysroot" 2>/dev/null || true
    mv "$staging/sysroot" "$dest/sysroot" || die "无法安装 sysroot 到 $dest/sysroot"
    chmod u-w "$dest/sysroot" 2>/dev/null || true
    trap - 0 HUP INT TERM
    cleanup_staging
    log "解压完成: $dest/sysroot"
fi

same_conf=0
if [ -f "$target_conf" ] && command -v cmp >/dev/null 2>&1 && cmp -s "$conf" "$target_conf"; then
    same_conf=1
fi

if [ "$force" -eq 0 ] && [ "$same_conf" -eq 1 ]; then
    log "sysroot.sh 已是最新，跳过: $target_conf"
else
    if command -v install >/dev/null 2>&1; then
        install -m 0644 "$conf" "$target_conf" || die "安装失败: $target_conf"
    else
        cp "$conf" "$target_conf" || die "安装失败: $target_conf"
        chmod 0644 "$target_conf" || die "设置权限失败: $target_conf"
    fi
    log "已安装: $target_conf"
fi

if [ "$update_bashrc" -eq 1 ]; then
    if [ -f "$bashrc" ] && { grep -Fqx "$bashrc_line" "$bashrc" 2>/dev/null || grep -Fqx "$bashrc_legacy" "$bashrc" 2>/dev/null; }; then
        log "~/.bashrc 已包含 source 行，跳过追加"
    else
        touch "$bashrc" 2>/dev/null || true
        printf '%s\n' "$bashrc_line" >>"$bashrc" || die "无法写入 $bashrc"
        log "已向 ~/.bashrc 追加 source 行"
    fi
else
    log "按 --no-bashrc 跳过 ~/.bashrc 修改"
fi

if [ -x "$patchelf" ]; then
    log "patchelf 就绪: $patchelf"
else
    warn "patchelf 不可执行: $patchelf（请检查解压结果）"
fi

log "完成。新开远程终端即生效，或在当前 shell 执行: . $dest/sysroot.sh"
