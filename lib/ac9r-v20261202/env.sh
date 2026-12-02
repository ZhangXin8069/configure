# ------------------------------------------------------------
# DTK 环境
#
# 统一使用 25.04.2（不用 24.04.3）：见文件末尾 QUDA/PyQUDA 段落——
# 只有 25.04.2 同时提供 libhipblas/librocblas 的 .so.0 与 .so.2 两套 soname，
# torch（要 .so.0）与 PyQUDA 扩展（要 .so.2）才能共存于同一进程。
#
# 本机 /etc/profile.d/rocm-gcc-mpi-default.sh 会在登录时预置 dtk/22.04.2，
# 且该 Modules 实现的 purge/unload 不可靠（LOADEDMODULES 常残留），各 dtk
# 模块又互相 conflict。因此必须清空模块状态再 load，否则静默失败。
# 注意：module 是 bash 函数，勿接管道（管道会让它在子 shell 里执行而丢环境）。
# ------------------------------------------------------------
if ! command -v module >/dev/null 2>&1; then
    . /etc/profile.d/modules.sh 2>/dev/null || true
fi
case ":${MODULEPATH:-}:" in
    *:/public/software/modules/base:*) ;;
    *) module use /public/software/modules/base ;;
esac
unset LOADEDMODULES _LMFILES_
module load git/2.30.2-gcc-7.3.1
export DTK_VERSION="${DTK_VERSION:-25.04.2}"
module load "compiler/dtk/$DTK_VERSION"
: "${DTKROOT:?env.sh: DTK 模块加载失败}"
case "$DTKROOT" in
    *"dtk-$DTK_VERSION") ;;
    *) echo "env.sh: DTKROOT=$DTKROOT 与期望 $DTK_VERSION 不符" >&2 ;;
esac
export CUDAROOT=$DTKROOT/cuda
export CUDA_PATH=$CUDAROOT
export CUDA_HOME=$CUDAROOT
export CUDA_BIN_PATH=$CUDA_PATH/bin
export PATH=$CUDA_BIN_PATH:$PATH
export LD_LIBRARY_PATH=$LD_LIBRARY_PATH:$CUDA_PATH/lib64
export C_INCLUDE_PATH=$CUDA_PATH/include${C_INCLUDE_PATH:+:${C_INCLUDE_PATH}}
export CPLUS_INCLUDE_PATH=$CUDA_PATH/include${CPLUS_INCLUDE_PATH:+:${CPLUS_INCLUDE_PATH}}
export CUDAARCHS=52

# ------------------------------------------------------------
# OpenSSL 1.1（DTK torch 2.1.0 wheel 的硬依赖）
#
# 那个 wheel 链接 libssl.so.1.1，而系统只有 libssl.so.1.0.2k 与 libssl.so.3，
# 直接 import 会报：
#   ImportError: libssl.so.1.1: cannot open shared object file
# 用独立前缀装 openssl=1.1 并前置到 LD_LIBRARY_PATH 即可：
#   mamba create -y -p ~/quda-build/openssl11 "openssl=1.1"
# 该前缀不影响系统 openssl（其它程序仍走系统默认搜索顺序）。
# ------------------------------------------------------------
export OPENSSL11_PREFIX="${OPENSSL11_PREFIX:-$HOME/quda-build/openssl11}"
if [ -f "$OPENSSL11_PREFIX/lib/libssl.so.1.1" ]; then
    export LD_LIBRARY_PATH="$OPENSSL11_PREFIX/lib:${LD_LIBRARY_PATH:-}"
else
    echo "env.sh: 缺少 $OPENSSL11_PREFIX/lib/libssl.so.1.1（DTK torch 将无法导入）" >&2
    echo "env.sh: 修复: mamba create -y -p $OPENSSL11_PREFIX \"openssl=1.1\"" >&2
fi
: <<'EOF'
git config --global user.name "zhangxin"
git config --global user.email "zhangxin8069@qq.com"
ssh-keygen -t ed25519 -C "zhangxin8069@qq.com"
git clone git@gitlab.itp.ac.cn:ZhangXin8069/configure.git
source ~/configure/env.sh
vim_init.sh
sh_init.sh -z
wget https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash Miniforge3-Linux-x86_64.sh
bash
conda config --remove channels conda-forge
conda config --add channels https://mirrors.tuna.tsinghua.edu.cn/anaconda/cloud/conda-forge/
conda config --set show_channel_urls yes
conda clean -i
mamba update -n base -c conda-forge conda
mamba install conda-self zsh gfortran gxx make cmake pkg-config htop btop nvtop netwatch tree nodejs "python=3.10.11" "hdf5=2.2.0=mpi_openmpi*"
pip install scipy cython seaborn opt_einsum sympy
pip install mpi4py --no-binary=mpi4py --no-cache-dir
export HDF5_MPI="ON"
export HDF5_DIR="${CONDA_PREFIX}"
pip install h5py --no-binary=h5py --no-cache-dir
ln -s "/public/software/apps/DeepLearning/whl/dtk-24.04/pytorch/torch2.1/py310/torch-2.1.0+das1.0+git00661e0.abi0.dtk2404-cp310-cp310-manylinux2014_x86_64.whl" "torch-2.1.0+git00661e0.abi0.dtk2404-cp310-cp310-manylinux2014_x86_64.whl"
pip install --no-index --find-links . "torch==2.1.0+git00661e0.abi0.dtk2404"
EOF
# ------------------------------------------------------------
# QUDA + PyQUDA（已实测可用）
#
# 构建不在本文件跑：必须在带 DCU 的计算节点完成。
#   sbatch ~/quda-build/build-quda.sh       # 首次构建（约 60-90 分钟）
#   sbatch ~/quda-build/build-pyquda-ext.sh # 生成 PyQUDA 的 Cython 扩展
#   sbatch ~/quda-build/final-full.sh       # 端到端验证
#
# 为何不用 /public/software/apps/quda：那是 2020-11-20 产物，
#   - libquda.so 依赖 libhip_hcc.so.3，DTK 24.04.3 起已移除；
#   - 其 quda.h 没有 QudaFFTSymmType，而 PyQUDA 的 .pxd 需要该类型。
#
# 为何统一用 DTK 25.04.2（本文件开头已统一）：
#   torch 依赖 libhipblas.so.0 / librocblas.so.0；
#   PyQUDA 的 quda 扩展（按 25.04.2 编译）依赖 .so.2 / .so.4。
#   只有 25.04.2 同时提供这两套 soname，因此 torch 与 PyQUDA 可共存。
#   24.04.3 只有 .so.0，无法同时满足。
#
# PyQUDA 的 DCU 后端走 torch（backend='torch', backend_target='hip'）：
#   CuPy 的 ROCm wheel 要求符号版本 hip_4.3，DTK 不提供，故不可用。
#   DTK torch 2.1.0 wheel 还缺 libssl.so.1.1，已由上面的 OPENSSL11_PREFIX 解决。
# ------------------------------------------------------------
export QUDA_PATH="$HOME/quda-build/quda-install"
export PYQUDA_VENV="$HOME/quda-build/venv-torch"

# PyQUDA 用 pycparser（纯 C 语法）解析 C++ 的 quda.h，需预处理规整
export PYCPARSER_FAKE_LIBC="$(
    python -c 'import pycparser, os; print(os.path.join(os.path.dirname(pycparser.__file__), "utils", "fake_libc_include"))' 2>/dev/null
)"
export PYQUDA_CSTUB="$HOME/quda-build/include-stub"

# 切换到指定 DTK 版本（默认沿用本文件开头的 DTK_VERSION）。
# 本机 Modules 的 purge/unload 不生效，必须清空 LOADEDMODULES/_LMFILES_ 再 load。
quda_use_dtk() {
    local ver="${1:-$DTK_VERSION}" root
    module load "compiler/dtk/$ver" 2>/dev/null
    if [ "${DTKROOT:-}" != "/public/software/compiler/dtk-$ver" ]; then
        unset LOADEDMODULES _LMFILES_
        module load "compiler/dtk/$ver"
    fi
    root="${DTKROOT:?DTK 切换失败}"
    export LD_LIBRARY_PATH="$root/lib:$root/lib64:$root/hip/lib:${LD_LIBRARY_PATH:-}"
    echo "DTK: $root"
}

# 在 DCU 上运行 PyQUDA 的完整环境
quda_activate_pyquda() {
    quda_use_dtk "$DTK_VERSION" || return 1
    if [ -f "$OPENSSL11_PREFIX/lib/libssl.so.1.1" ]; then
        # 防重复前置
        case ":${LD_LIBRARY_PATH:-}:" in
            *":$OPENSSL11_PREFIX/lib:"*) ;;
            *) export LD_LIBRARY_PATH="$OPENSSL11_PREFIX/lib:$LD_LIBRARY_PATH" ;;
        esac
    fi
    export QUDA_PATH
    echo "PyQUDA: 解释器 $PYQUDA_VENV/bin/python"
    echo "PyQUDA: 用法 init([1,1,1,1], backend='torch', backend_target='hip')"
}

# PyQCU：dcu 后端同样需在计算节点编译
quda_install_pyqcu() {
    PYQCU_BUILD_BACKEND="${1:-kupl}" MAKEFLAGS=-j2 \
        pip install --no-cache-dir pyqcu
}


# !! Contents within this block are managed by 'mamba shell init' !!
export MAMBA_EXE="${HOME}/miniforge3/bin/mamba";
export MAMBA_ROOT_PREFIX="${HOME}/miniforge3";
__mamba_setup="$("$MAMBA_EXE" shell hook --shell bash --root-prefix "$MAMBA_ROOT_PREFIX" 2> /dev/null)"
if [ $? -eq 0 ]; then
    eval "$__mamba_setup"
else
    alias mamba="$MAMBA_EXE"  # Fallback on help from mamba activate
fi
unset __mamba_setup
# <<< mamba initialize <<<
mamba activate base