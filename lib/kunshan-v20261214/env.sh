# ------------------------------------------------------------
# 昆山超算（SCNet 华东一区）DCU 环境入口 —— 2026-12-14 重配置
#
# 机器：登录节点 login01-log10；DCU 分区 kshdnormal（dcu:Hygon ×4，
#       32 CPU / 126500 MB / 960 节点）；CPU 分区 kshcnormal。
# 用户：sunpeng_1
# 派生：../dcu-v20261027/env.sh 的模板，按本机实测与 refer.md
#       （huzhch_p/env_pyquda.sh、C2_Pion 示例）重新配置。
# 部署：~/env.sh 为本文件的符号链接；~/configure/env.sh 先加载仓库公共环境，
#       再由 ~/.zshrc、~/.bashrc 的 @ENV@ 段 source 本文件。
#
# 2026-12-14 实测要点：
#   * 模块根 /public/software/modules；module 是 shell 函数，zsh 下先
#     source /etc/profile.d/modules.sh；本机 purge/unload 不彻底，统一
#     unset LOADEDMODULES _LMFILES_ 后重新 load。module 命令后不能接管道。
#   * QUDA 由 jiangxy_1 构建（2026-04-01），其 RUNPATH 钉住 DTK 25.04.4 的
#     HIP/BLAS 库；PyQUDA 0.10.51 扩展（huzhch_p 的 .39Pyquda venv）RPATH
#     指向该 QUDA。故 DTK 统一为 25.04.4（DTK_VERSION 可覆盖）。
#   * PyQUDA 需要 python3.9：$PYQUDA_VENV（huzhch_p 的只读 venv）。jiangxy_1
#     的 ~/.venv 是 python3.8 + DTK torch 2.1.0，其中没有 pyquda；把它的
#     site-packages 塞进 PYTHONPATH 会让 py3.9 加载 cp38 numpy 而崩溃
#     （numpy.core._multiarray_umath 缺失），本文件主动清除这两个历史条目。
#   * cupy 12.3.0（ROCm wheel）需要 libgfortran.so.4；系统只有 .so.3/.so.5，
#     从 anaconda3/2021.05 建最小符号链接前缀（$PYQUDA_DEPS/lib）。
#   * 登录节点无 DCU：libhyhal 打印 "get hyhal driver version error!" 属正常；
#     pyquda.init() 必须在 DCU 计算节点运行。
# ------------------------------------------------------------

# ------------------------------------------------------------
# 小型路径工具：幂等前置/删除；供本文件与后续函数（pyquda_use_dtk 等）使用。
# ------------------------------------------------------------
_prepend_path() {
    _pp_var=$1
    _pp_dir=$2
    [ -n "$_pp_dir" ] || return 0
    eval "_pp_cur=\${$_pp_var:-}"
    case ":$_pp_cur:" in
        *":$_pp_dir:"*) ;;
        *) eval "export $_pp_var=\"\$_pp_dir\${_pp_cur:+:\$_pp_cur}\"" ;;
    esac
    unset _pp_var _pp_dir _pp_cur
}

_remove_path_entry() {
    _rpe_var=$1
    _rpe_drop=$2
    eval "_rpe_cur=\${$_rpe_var:-}"
    _rpe_out=
    _rpe_rest=$_rpe_cur
    while [ -n "$_rpe_rest" ]; do
        case "$_rpe_rest" in
            *:*) _rpe_entry=${_rpe_rest%%:*}; _rpe_rest=${_rpe_rest#*:} ;;
            *)   _rpe_entry=$_rpe_rest; _rpe_rest= ;;
        esac
        [ -n "$_rpe_entry" ] || continue
        [ "$_rpe_entry" = "$_rpe_drop" ] && continue
        case ":$_rpe_out:" in
            *":$_rpe_entry:"*) continue ;;
        esac
        _rpe_out=${_rpe_out:+$_rpe_out:}$_rpe_entry
    done
    eval "export $_rpe_var=\"\$_rpe_out\""
    unset _rpe_cur _rpe_out _rpe_rest _rpe_entry _rpe_var _rpe_drop
}

# ------------------------------------------------------------
# 模块系统
# ------------------------------------------------------------
if ! command -v module >/dev/null 2>&1; then
    . /etc/profile.d/modules.sh 2>/dev/null || true
fi
case ":${MODULEPATH:-}:" in
    *:/public/software/modules:*) ;;
    *) module use /public/software/modules ;;
esac
# 登录 profile 预置 devtoolset/hpcx/dtk-23.10；本机 purge/unload 不可靠，
# 直接清空加载状态再按本文件顺序加载（2026-12-14 实测）。
unset LOADEDMODULES _LMFILES_
module load apps/git/2.30.2
module load compiler/cmake/3.25.0
module load compiler/devtoolset/7.3.1
module load mpi/hpcx/2.11.0/gcc-7.3.1
module load compiler/gcc/13.3.0
export DTK_VERSION="${DTK_VERSION:-25.04.4}"
module load "compiler/dtk/$DTK_VERSION"
: "${ROCM_PATH:?env.sh: DTK 模块加载失败（ROCM_PATH 为空）}"
case "$ROCM_PATH" in
    *"dtk-$DTK_VERSION") ;;
    *) echo "env.sh: ROCM_PATH=$ROCM_PATH 与期望 $DTK_VERSION 不符" >&2 ;;
esac
export ROCM_HOME="${ROCM_HOME:-$ROCM_PATH}"

# ------------------------------------------------------------
# DTK 的 CUDA 兼容层（nvcc + CUDA 12 头/库）
#
# 不执行 $ROCM_PATH/cuda/env.sh：该脚本用 BASH_SOURCE 计算自身路径，
# zsh 下 BASH_SOURCE 为空，结果依赖当前目录（旧模板先 pushd 才能工作）；
# 这里按 cuda/cuda/env.sh 的语义内联赋值，bash/zsh 行为一致且不依赖 cwd。
# ------------------------------------------------------------
_CUDA_COMPAT="$ROCM_PATH/cuda/cuda"
if [ -d "$_CUDA_COMPAT" ]; then
    export CUDA_PATH=$_CUDA_COMPAT
    export CUDA_HOME=$_CUDA_COMPAT
    export CUDA_BIN_PATH=$_CUDA_COMPAT/bin
    _prepend_path PATH "$CUDA_BIN_PATH"
    _prepend_path LD_LIBRARY_PATH "$_CUDA_COMPAT/lib64"
    _prepend_path LD_LIBRARY_PATH "$_CUDA_COMPAT/extras/CUPTI/lib64"
    _prepend_path LIBRARY_PATH "$_CUDA_COMPAT/lib64"
    _prepend_path LIBRARY_PATH "$_CUDA_COMPAT/extras/CUPTI/lib64"
    _prepend_path C_INCLUDE_PATH "$_CUDA_COMPAT/include"
    _prepend_path C_INCLUDE_PATH "$_CUDA_COMPAT/extras/CUPTI/include"
    _prepend_path CPLUS_INCLUDE_PATH "$_CUDA_COMPAT/include"
    _prepend_path CPLUS_INCLUDE_PATH "$_CUDA_COMPAT/extras/CUPTI/include"
    export CUDAARCHS="${CUDAARCHS:-75}"
else
    echo "env.sh: 未找到 $ROCM_PATH/cuda/cuda，CUDA 兼容层不可用" >&2
fi
unset _CUDA_COMPAT

# ------------------------------------------------------------
# 编译期变量（沿用 dcu 模板；构建 QUDA/PyQUDA/PyQCU 时使用）
# ------------------------------------------------------------
export CC="${CC:-clang}"
export CXX="${CXX:-clang++}"
export HIPCXX="${HIPCXX:-dcc}"
export CUPY_INSTALL_USE_HIP=1
export GPU_TARGET="${GPU_TARGET:-gfx906}"
export HCC_AMDGPU_TARGET="${HCC_AMDGPU_TARGET:-gfx906}"
export AMDGPU_TARGETS="${AMDGPU_TARGETS:-gfx906}"
export CFLAGS="${CFLAGS:--Wno-return-type -Wno-inconsistent-missing-override}"
export CXXFLAGS="${CXXFLAGS:--Wno-return-type -Wno-inconsistent-missing-override}"
export HIPFLAGS="${HIPFLAGS:--Wno-return-type -Wno-inconsistent-missing-override}"
export HDF5_MPI="${HDF5_MPI:-ON}"
export HDF5_DIR="${HDF5_DIR:-/public/software/mathlib/hdf5/1.12.2/gnu_fortran_parallel}"

# ------------------------------------------------------------
# QUDA / PyQUDA
#
# QUDA 安装：jiangxy_1 构建，libquda.so 的 RUNPATH 含
#   /public/software/compiler/rocm/dtk-25.04.4/{lib,hip/lib}
# 因此运行期必须加载 DTK 25.04.4（本文件默认）。
# PyQUDA 0.10.51 的 quda 扩展 RPATH 指向该 QUDA 的 lib 目录。
# ------------------------------------------------------------
export QUDA_PATH="${QUDA_PATH:-/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906}"
if [ -f "$QUDA_PATH/lib/libquda.so" ]; then
    _prepend_path LD_LIBRARY_PATH "$QUDA_PATH/lib"
else
    echo "env.sh: 缺少 $QUDA_PATH/lib/libquda.so（PyQUDA 无法 init）" >&2
fi

# ------------------------------------------------------------
# QUDA tuning 缓存（生产配置）
#
# QUDA_ENABLE_TUNING 默认开启；QUDA_RESOURCE_PATH 指定 tuned 参数的持久化
# 目录：首次运行对实际使用的 kernel 调优并写盘，后续运行直接复用，避免每次
# 重调。PyQUDA 的 init(resource_path=...) 最终也映射到该环境变量
# （pyquda._setEnviron: resource_path -> QUDA_RESOURCE_PATH），因此这里设置后
# 用户脚本无需再传 resource_path。
#
# 目录必须存在且可写；每用户独占。QUDA 以原子方式写 tuning 文件，同一用户
# 的并发作业共享同一目录是官方支持用法（首次并行运行时可能重复调优）。
# ------------------------------------------------------------
export QUDA_RESOURCE_PATH="${QUDA_RESOURCE_PATH:-$HOME/quda-build/quda-resource/quda-mpi-gfx906}"
if [ ! -d "$QUDA_RESOURCE_PATH" ]; then
    mkdir -p "$QUDA_RESOURCE_PATH" 2>/dev/null || true
fi
if [ -d "$QUDA_RESOURCE_PATH" ] && [ -w "$QUDA_RESOURCE_PATH" ]; then
    export QUDA_ENABLE_TUNING="${QUDA_ENABLE_TUNING:-1}"
else
    echo "env.sh: QUDA_RESOURCE_PATH=$QUDA_RESOURCE_PATH 不可写，tuning 缓存将被禁用" >&2
fi

# PyQUDA 解释器：huzhch_p 的 python3.9 venv（PyQUDA 0.10.51 + pyquda_utils）。
# 说明：这是跨用户只读环境；不要在其中 pip install。需要自建时见文末记录。
export PYQUDA_VENV="${PYQUDA_VENV:-/public/home/huzhch_p/.39Pyquda}"
export PYQUDA_PYTHON="$PYQUDA_VENV/bin/python"

# cupy 12.3.0（ROCm）依赖 libgfortran.so.4；系统仅提供 .so.3/.so.5。
# 从 anaconda3/2021.05 建最小符号链接前缀，避免把整个 anaconda lib 目录
# 前置而遮蔽系统 libstdc++/libcurl 等（与 scnq 的 curl ABI 教训同类）。
export PYQUDA_DEPS="${PYQUDA_DEPS:-$HOME/quda-build/deps}"
if [ -f "$PYQUDA_DEPS/lib/libgfortran.so.4" ]; then
    _prepend_path LD_LIBRARY_PATH "$PYQUDA_DEPS/lib"
else
    _gfortran4=/public/software/apps/anaconda3/2021.05/lib/libgfortran.so.4
    echo "env.sh: 缺少 $PYQUDA_DEPS/lib/libgfortran.so.4（cupy 无法导入）" >&2
    if [ -f "$_gfortran4" ]; then
        echo "env.sh: 修复: mkdir -p $PYQUDA_DEPS/lib && ln -sf $_gfortran4 $PYQUDA_DEPS/lib/libgfortran.so.4" >&2
    fi
    unset _gfortran4
fi

# 清除历史配置注入的跨版本 PYTHONPATH（cp38 site-packages 会污染 py3.9）。
_remove_path_entry PYTHONPATH /public/home/jiangxy_1/.venv/lib/python3.8/site-packages
_remove_path_entry PYTHONPATH /public/home/sunpeng_1/.local/lib/python3.8/site-packages

# 默认激活 PyQUDA venv；PYQUDA_AUTO_ACTIVATE=0 可关闭（保留系统 python）。
if [ "${PYQUDA_AUTO_ACTIVATE:-1}" = "1" ] && [ -r "$PYQUDA_VENV/bin/activate" ]; then
    if [ -n "${VIRTUAL_ENV:-}" ] && [ "$VIRTUAL_ENV" != "$PYQUDA_VENV" ]; then
        if command -v deactivate >/dev/null 2>&1; then
            deactivate
        fi
    fi
    if [ "${VIRTUAL_ENV:-}" != "$PYQUDA_VENV" ]; then
        . "$PYQUDA_VENV/bin/activate"
    fi
elif [ ! -r "$PYQUDA_VENV/bin/activate" ]; then
    echo "env.sh: 缺少 $PYQUDA_VENV/bin/activate（PyQUDA 不可用）" >&2
fi

# ------------------------------------------------------------
# 函数
# ------------------------------------------------------------

# 切换 DTK：本机 Modules 的 purge/unload 不生效，必要时清空状态重载。
pyquda_use_dtk() {
    _pud_ver="${1:-$DTK_VERSION}"
    _pud_root=/public/software/compiler/rocm/dtk-$_pud_ver
    module load "compiler/dtk/$_pud_ver" 2>/dev/null
    if [ "${ROCM_PATH:-}" != "$_pud_root" ]; then
        unset LOADEDMODULES _LMFILES_
        module load "compiler/dtk/$_pud_ver"
    fi
    if [ "${ROCM_PATH:-}" != "$_pud_root" ]; then
        echo "pyquda_use_dtk: DTK 切换失败（ROCM_PATH=${ROCM_PATH:-<空>}）" >&2
        unset _pud_ver _pud_root
        return 1
    fi
    _prepend_path LD_LIBRARY_PATH "$_pud_root/lib"
    _prepend_path LD_LIBRARY_PATH "$_pud_root/lib64"
    _prepend_path LD_LIBRARY_PATH "$_pud_root/hip/lib"
    echo "DTK: $_pud_root"
    unset _pud_ver _pud_root
}

# 重新激活 PyQUDA venv（从其他 venv 切回时使用）。
pyquda_activate() {
    if [ -n "${VIRTUAL_ENV:-}" ] && [ "$VIRTUAL_ENV" != "$PYQUDA_VENV" ]; then
        if command -v deactivate >/dev/null 2>&1; then
            deactivate
        fi
    fi
    if [ "${VIRTUAL_ENV:-}" != "$PYQUDA_VENV" ]; then
        . "$PYQUDA_VENV/bin/activate"
    fi
    echo "PyQUDA: $PYQUDA_PYTHON"
    echo "PyQUDA: init(grid_size=[...], backend='cupy', backend_target='hip')"
}

# 切到 jiangxy_1 的 python3.8 + DTK torch 2.1.0 环境（torch 相关任务）。
# 注意：该 venv 没有 pyquda，PyQUDA 的 torch 后端需要另行构建。
pyquda_use_torch() {
    _put_venv=/public/home/jiangxy_1/.venv
    if [ "${VIRTUAL_ENV:-}" != "$_put_venv" ]; then
        if command -v deactivate >/dev/null 2>&1; then
            deactivate
        fi
        . "$_put_venv/bin/activate"
    fi
    echo "torch venv: $(python -V 2>&1)（DTK torch 2.1.0；不含 pyquda）"
    unset _put_venv
}

# 打印 PyQUDA 栈版本（导入级验证，不需要 DCU）。
pyquda_info() {
    "$PYQUDA_PYTHON" -c 'import pyquda, pyquda_utils, cupy, mpi4py; print("pyquda", pyquda.__version__, "| pyquda_utils", pyquda_utils.__version__, "| cupy", cupy.__version__, "| mpi4py", mpi4py.__version__)'
}

# ------------------------------------------------------------
# PyQCU（sunpeng 自有项目）
#
# 保留原有 source 行为：设置 PYQCU_ROOT/PYTHONPATH 与 QCU 库路径。
# 注意其扩展按 python3.8 构建，与上面的 py3.9 PyQUDA venv 不兼容；
# 需要 PyQCU 时用 pyquda_use_torch 切到 3.8 环境（或显式 3.8 解释器）。
# ------------------------------------------------------------
if [ -r "$HOME/PyQCU/env.sh" ]; then
    . "$HOME/PyQCU/env.sh"
fi

# ------------------------------------------------------------
# 安装记录（只读参考，source 不执行；本机实测 2026-12-14）
#
# 模块组合（顺序敏感，先清 LOADEDMODULES）：
#   apps/git/2.30.2 compiler/cmake/3.25.0 compiler/devtoolset/7.3.1
#   mpi/hpcx/2.11.0/gcc-7.3.1 compiler/gcc/13.3.0 compiler/dtk/25.04.4
#
# QUDA 来源（jiangxy_1，2026-04-01 构建）：
#   QUDA_PATH=/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906
#
# PyQUDA 环境（huzhch_p，只读复用）：
#   /public/home/huzhch_p/.39Pyquda  python 3.9.18
#   PyQUDA 0.10.51 + pyquda_utils 0.10.51.post26 + cupy 12.3.0 + mpi4py 4.1.1
#   其 quda.cpython-39 扩展 RPATH 指向上面的 jiangxy QUDA 安装。
#   自建 venv 的官方脚本见：
#   /public/home/huzhch_p/application/Build-USQCD-SciDAC/dtk/pyquda/pyvenv/pyvenv.sh
#   构建方式（QUDA_PATH 必填）：
#     export QUDA_PATH=<quda 安装前缀>
#     python3 -m venv --system-site-packages ~/.venv-pyquda
#     source ~/.venv-pyquda/bin/activate
#     pip install --no-build-isolation mpi4py numpy cupy opt_einsum
#     pip install --no-build-isolation PyQUDA-<ver>.tar.gz
#
# libgfortran.so.4 最小前缀（cupy 运行时依赖）：
#   mkdir -p ~/quda-build/deps/lib
#   ln -sf /public/software/apps/anaconda3/2021.05/lib/libgfortran.so.4 \
#          ~/quda-build/deps/lib/libgfortran.so.4
#
# 导入级验证（登录节点即可）：
#   pyquda_info
# DCU 节点验证（kshdnormal，1 卡 10 分钟）：
#   sbatch --partition=kshdnormal --nodes=1 --ntasks=1 \
#     --gres=dcu:1 --time=00:10:00 -o data/tmp/pyquda-test-%j.log \
#     <脚本>   # 脚本内 source ~/env.sh && python -c '...pyquda.init...'
# ------------------------------------------------------------
: <<'EOF'
# 本块仅作可复现记录，source 时不执行。
# DCU 冒烟测试（2026-12-14 已执行，作业 131284860，kshdnormal，节点 b13r2n08）：
#   pyquda.init(grid_size=[1,1,1,1], backend="cupy", backend_target="hip")
#   -> init OK 35.7s（QUDA init 9.16s），PY_RC=0
# 注意：必须在 DCU 计算节点运行；登录节点无设备，只能做 import 级验证。
#
# tuning 缓存（生产配置）：
#   QUDA_RESOURCE_PATH=$HOME/quda-build/quda-resource/quda-mpi-gfx906
#   QUDA_ENABLE_TUNING=1
# 首次运行写入 tuned 参数，后续运行复用；多进程/多作业共享同一目录。
EOF

# _prepend_path / _remove_path_entry 保留为内部工具函数：pyquda_use_dtk 等在
# 交互期仍会调用；重复 source 时重新定义即可，不影响幂等性。
