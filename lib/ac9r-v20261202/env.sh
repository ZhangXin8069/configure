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
# DTK 的 CUDA 兼容层（nvcc/dcc + CUDA 12 头与库）。
# 上游 <DTKROOT>/cuda/env.sh 依赖 BASH_SOURCE 计算自身路径；zsh 里 BASH_SOURCE 为空，
# 它会把自己算成当前目录并 `source` 回自身，形成无限递归
# （报 job table full or recursion limit exceeded）。因此这里不执行上游脚本，
# 直接按 cuda-12/env.sh 的语义内联赋值，两种 shell 行为一致。
_CUDA_COMPAT=$DTKROOT/cuda/cuda
if [ -d "$_CUDA_COMPAT" ]; then
    export CUDA_PATH=$_CUDA_COMPAT
    export CUDA_HOME=$_CUDA_COMPAT
    export CUDA_BIN_PATH=$_CUDA_COMPAT/bin
    case ":${PATH:-}:" in
        *":$CUDA_BIN_PATH:"*) ;;
        *) export PATH=$CUDA_BIN_PATH${PATH:+:$PATH} ;;
    esac
    for _cuda_lib in "$_CUDA_COMPAT/lib64" "$_CUDA_COMPAT/extras/CUPTI/lib64"; do
        [ -d "$_cuda_lib" ] || continue
        case ":${LD_LIBRARY_PATH:-}:" in
            *":$_cuda_lib:"*) ;;
            *) export LD_LIBRARY_PATH=$_cuda_lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} ;;
        esac
        case ":${LIBRARY_PATH:-}:" in
            *":$_cuda_lib:"*) ;;
            *) export LIBRARY_PATH=$_cuda_lib${LIBRARY_PATH:+:$LIBRARY_PATH} ;;
        esac
    done
    for _cuda_inc in "$_CUDA_COMPAT/include" "$_CUDA_COMPAT/extras/CUPTI/include"; do
        [ -d "$_cuda_inc" ] || continue
        case ":${C_INCLUDE_PATH:-}:" in
            *":$_cuda_inc:"*) ;;
            *) export C_INCLUDE_PATH=$_cuda_inc${C_INCLUDE_PATH:+:$C_INCLUDE_PATH} ;;
        esac
        case ":${CPLUS_INCLUDE_PATH:-}:" in
            *":$_cuda_inc:"*) ;;
            *) export CPLUS_INCLUDE_PATH=$_cuda_inc${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH} ;;
        esac
    done
    unset _cuda_lib _cuda_inc
else
    echo "env.sh: 未找到 $DTKROOT/cuda/cuda，CUDA 兼容层可能不可用" >&2
fi
unset _CUDA_COMPAT
# 兜底：兼容层缺失时仍给出可用路径（保持旧行为）。
export CUDAROOT=${CUDA_PATH:-$DTKROOT/cuda}
export CUDA_PATH=${CUDA_PATH:-$CUDAROOT}
export CUDA_HOME=${CUDA_HOME:-$CUDAROOT}
export CUDA_BIN_PATH=${CUDA_BIN_PATH:-$CUDA_PATH/bin}
case ":$PATH:" in
    *":$CUDA_BIN_PATH:"*) ;;
    *) export PATH=$CUDA_BIN_PATH:$PATH ;;
esac
# 重复 source 时必须幂等：只在缺失时追加，避免路径无限累积。
case ":${LD_LIBRARY_PATH:-}:" in
    *":$CUDA_PATH/lib64:"*) ;;
    *) export LD_LIBRARY_PATH=$CUDA_PATH/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} ;;
esac
case ":${C_INCLUDE_PATH:-}:" in
    *":$CUDA_PATH/include:"*) ;;
    *) export C_INCLUDE_PATH=$CUDA_PATH/include${C_INCLUDE_PATH:+:$C_INCLUDE_PATH} ;;
esac
case ":${CPLUS_INCLUDE_PATH:-}:" in
    *":$CUDA_PATH/include:"*) ;;
    *) export CPLUS_INCLUDE_PATH=$CUDA_PATH/include${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH} ;;
esac
# DTK Z100SM 是 gfx906；官方 env.sh 设 CUDAARCHS=75，这里由调用方按需覆盖。
export CUDAARCHS=${CUDAARCHS:-75}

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
    # 幂等前置：重复 source 不应让该前缀在 LD_LIBRARY_PATH 中累积。
    case ":${LD_LIBRARY_PATH:-}:" in
        *":$OPENSSL11_PREFIX/lib:"*) ;;
        *) export LD_LIBRARY_PATH="$OPENSSL11_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ;;
    esac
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
# ------------------------------------------------------------
# UCX：禁用 cuda 传输层模块（2026-12-03 加）
#
# 为什么：conda UCX 1.22 的 libuct_cuda.so.0 的 DT_NEEDED 里含 libcuda.so.1，
# 而全机唯一的 libcuda.so.1 在 DTK 的 CUDA 兼容层里
# （/public/software/compiler/dtk-25.04.2/cuda/cuda/lib64/libcuda.so.1）。
# 本文件上面 source $DTKROOT/cuda/env.sh 会把它放进运行期 LD_LIBRARY_PATH，
# 于是 libuct_cuda 能被 dlopen；MPI_Init 时 pml_ucx -> ucp_init -> uct_md_open
# -> uct_cuda_copy_md_is_dmabuf_supported 调 cuDeviceGetAttribute(124)，
# DTK 桩不支持该枚举值 -> abort(6)，整个进程死掉（srun rc=134）。
#
# 症状（修复前）：任何 `import mpi4py` / `pyquda.init()` 在 DCU 计算节点上：
#   [ERROR] The enumeration passed in is invalid ... para: 124
#   libcuda.so.1(cuDeviceGetAttribute+0xca)
#   libuct_cuda.so.0(uct_cuda_copy_md_is_dmabuf_supported+0x3f)
#   libuct.so.0(uct_md_open) / libucp.so.0(ucp_init_version)
#   libmpi.so.40(mca_pml_ucx_open)
#   Aborted (core dumped)
#
# UCX_MODULES 的语法是「基线+减法」，但只有负项时正项列表为空，等于全部可选
# 模块都不加载（sm/self/tcp/sysv/posix 编译在 libucs 里，不受影响）。
# 要保留 IB 又要禁 cuda，改成 `export UCX_MODULES=cma,ib,rdmacm`。
# 注意 `UCX_MODULES=all,-cuda` 的减法**不生效**，cuda 仍会加载。
#
# 恢复原状：删掉本段，或 `export UCX_MODULES=all`。
# ------------------------------------------------------------
export UCX_MODULES="${UCX_MODULES:--cuda}"

# ------------------------------------------------------------
# conda libstdc++ 前置（KUPL/CUDA 后端必需，2026-12-03）
# ------------------------------------------------------------
# 症状：`python -m pyqcu --json` 报
#   kupl: {"available": false,
#          "error": "OSError: /usr/lib64/libstdc++.so.6:
#                    version `GLIBCXX_3.4.20' not found
#                    (required by .../pyqcu/kupl/libqcu.so)"}
#
# 根因：系统 /usr/lib64/libstdc++.so.6 是 RHEL7 的旧版，
#       最高只到 GLIBCXX_3.4.19；而 libqcu.so 用 conda-forge
#       gcc 16.2.0 编译，需要 3.4.20+。
#       ~/miniforge3/lib/libstdc++.so.6.0.36 是新的，但运行时
#       默认解析到 /usr/lib64，不会自动用 conda 的。
#
# 解法：把 conda 的 lib 目录前置到 LD_LIBRARY_PATH。
#       验证：前置后 kupl 与 cuda 都变 available=true。
# ------------------------------------------------------------
case ":${LD_LIBRARY_PATH:-}:" in
    *":$HOME/miniforge3/lib:"*) ;;
    *) export LD_LIBRARY_PATH="$HOME/miniforge3/lib:${LD_LIBRARY_PATH:-}" ;;
esac

# ------------------------------------------------------------
# MPI 组件路径隔离（关键！2026-12-03）
# ------------------------------------------------------------
# 症状：在 DCU 计算节点上，只要当前 shell 里先跑过 `srun --mpi=pmix`，
#       之后任何 `import mpi4py.MPI` / `python -m pyqcu --selftest` /
#       `laplacian_matvec(backend='cuda')` 全部 SIGSEGV：
#
#   Signal: Segmentation fault (11), Address not mapped
#   [ 1] libc.so.6(_IO_vfprintf)
#   [ 2] libc.so.6(vasprintf)
#   [ 3] libc.so.6(asprintf)
#   [ 4] /opt/hpc/software/mpi/hpcx/v2.11.0/gcc-7.3.1/lib/openmpi/mca_btl_vader.so
#   [ 5] ~/miniforge3/lib/libopen-pal.so.80(mca_btl_base_select)
#   [ 6] ~/miniforge3/lib/libmpi.so.40(mca_bml_r2_component_init)
#
# 根因：**HPC-X 2.11 的 MCA 组件被 conda OpenMPI 5.0.11 加载**。
#       srun --mpi=pmix 会把 /opt/hpc/.../openmpi 塞进 MCA 搜索路径，
#       而这些 .so 是 OpenMPI 4.x ABI 编译的，与 5.0.11 的结构体布局
#       不兼容 -> btl_vader 在 asprintf 时访问越界 -> 段错误。
#
# 解法：把 MCA 组件搜索路径**钉死**在 conda 自己的目录。
#       实测：设置后 --selftest 三层全 PASS（torch/kupl/cuda），
#       laplacian_matvec(backend='cuda') 也恢复正常。
#
# 注意：这个变量只影响 MCA 组件搜索，不影响 libmpi 本身的解析，
#       所以 srun --mpi=pmix 仍能正常工作（走 PMIx 而非 MCA）。
# ------------------------------------------------------------
export OMPI_MCA_mca_base_component_path="$HOME/miniforge3/lib/openmpi"
# PMIx 会读同一个变量名并尝试按 pmix_mca_ 前缀解析，产生大量
# "bad prefix - expected: pmix_mca_" 噪声。给 PMIx 单独指向它自己的目录。
export PMIX_MCA_mca_base_component_path="$HOME/miniforge3/lib/pmix"
