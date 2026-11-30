# VS Code Server 自定义 glibc 兼容层（由 vscode-sysroot-ursetto-env.sh 安装到 ~/.vscode-server）
#
# 本文件被新开 shell 以 `. ~/.vscode-server/sysroot.sh` 方式加载（非交互场景亦可）。
# 路径全部基于 $HOME 推导，避免绑定固定家目录路径；缺件时给出警告而不是让
# VS Code Server 在启动阶段以晦涩的动态链接器错误失败。

_snsc_sysroot_root=${HOME:+$HOME/.vscode-server/sysroot}

if [ -z "$_snsc_sysroot_root" ]; then
    printf '%s\n' "[snsc-sysroot] 警告: HOME 未设置，跳过自定义 glibc 环境变量设置" >&2
elif [ ! -d "$_snsc_sysroot_root" ]; then
    printf '%s\n' "[snsc-sysroot] 警告: 未找到 $_snsc_sysroot_root" >&2
    printf '%s\n' "[snsc-sysroot] 请先运行 lib/_snsc/vscode-sysroot-ursetto-env.sh（--check 可做只读预检）" >&2
else
    # patchelf --set-interpreter 使用的动态链接器
    VSCODE_SERVER_CUSTOM_GLIBC_LINKER=$_snsc_sysroot_root/lib/ld-linux-x86-64.so.2
    # patchelf --set-rpath 使用的库搜索路径
    VSCODE_SERVER_CUSTOM_GLIBC_PATH=$_snsc_sysroot_root/usr/lib:$_snsc_sysroot_root/lib
    # 远端主机上的 patchelf 可执行文件
    VSCODE_SERVER_PATCHELF_PATH=$_snsc_sysroot_root/usr/bin/patchelf

    export VSCODE_SERVER_CUSTOM_GLIBC_LINKER
    export VSCODE_SERVER_CUSTOM_GLIBC_PATH
    export VSCODE_SERVER_PATCHELF_PATH

    if [ ! -f "$VSCODE_SERVER_CUSTOM_GLIBC_LINKER" ]; then
        printf '%s\n' "[snsc-sysroot] 警告: 缺少动态链接器 $VSCODE_SERVER_CUSTOM_GLIBC_LINKER" >&2
    fi
    if [ ! -x "$VSCODE_SERVER_PATCHELF_PATH" ]; then
        printf '%s\n' "[snsc-sysroot] 警告: patchelf 不可执行 $VSCODE_SERVER_PATCHELF_PATH" >&2
    fi
fi

unset _snsc_sysroot_root
