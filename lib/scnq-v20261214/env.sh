# ------------------------------------------------------------
# SC 集群宿主机（login02）环境入口 —— 2026-12-14 重配置
#
# 本文件由 ../ac9r-v20261202/env.sh 派生。SC 与 AC9R 同属 DTK/DCU
# 环境，但模块根、登录预置版本、conda 环境来源和 MPI 栈细节不同，
# 本版按 SC 实测逐项修正（不再直接沿用 ac9r 的路径假设）。
#
# 2026-12-14 实测结论（login02）：
#   * module 根是 /public/software/modules（ac9r 的 .../modules/base
#     在 SC 不存在）；git 模块名是 apps/git/2.30.2，dtk 模块名是
#     compiler/dtk/25.04.2，两者均已实测可 load。
#   * /etc/profile.d/rocm-gcc-mpi-default.sh 登录预置 dtk-22.10.1 与
#     mpi/hpcx/2.11.0/gcc-7.3.1；本 Modules 实现的 purge/unload 不可靠
#     （LOADEDMODULES 常残留），必须清空状态再 load，否则静默失败。
#   * DTK 25.04.2 同时提供 libhipblas/librocblas 的 .so.0 与 .so.2/
#     .so.4：torch（要 .so.0）与 PyQUDA 扩展（要 .so.2/.so.4）可共存。
#   * $HOME/miniforge3 与 $HOME/quda-build/venv-torch 是从 ac9r 前缀
#     复制来的迁移环境。openmpi/rdma-core/libcurl 已用 conda --copy 在
#     当前前缀重装；bin/ 与 etc/ 下 88 个文本脚本（conda、pip、activate
#     等）的 /work/home/ac9rhm6bgh 前缀已重定位为本机路径。
#   * HPC-X 注入的 OMPI_MCA_*/OPAL_PREFIX/UCX_* 会与 conda OpenMPI 5
#     混搭，导致 import mpi4py/pyquda 在登录节点 SIGSEGV；本文件统一
#     清理（见下方 MPI 段），实测导入恢复。
# ------------------------------------------------------------

# ------------------------------------------------------------
# 模块系统初始化
#
# module 是 shell 函数：登录 bash 由 /etc/profile.d/modules.sh 定义，
# zsh 不继承 bash 函数；modules.sh 用 ps 探测当前 shell 并 source
# /usr/share/Modules/init/<shell>（zsh 下得到可用的 module 函数，
# 已实测）。注意 module 命令后不能接管道——管道会让它在子 shell 里
# 执行，环境变量全部丢失。
# ------------------------------------------------------------
if ! command -v module >/dev/null 2>&1; then
    . /etc/profile.d/modules.sh 2>/dev/null || true
fi
case ":${MODULEPATH:-}:" in
    *:/public/software/modules:*) ;;
    *) module use /public/software/modules ;;
esac
unset LOADEDMODULES _LMFILES_
module load apps/git/2.30.2
export DTK_VERSION="${DTK_VERSION:-25.04.2}"
module load "compiler/dtk/$DTK_VERSION"
: "${DTKROOT:?env.sh: DTK 模块加载失败}"
case "$DTKROOT" in
    *"dtk-$DTK_VERSION") ;;
    *) echo "env.sh: DTKROOT=$DTKROOT 与期望 $DTK_VERSION 不符" >&2 ;;
esac

# ------------------------------------------------------------
# DTK 的 CUDA 兼容层（nvcc/dcc + CUDA 12 头与库）
#
# 上游 <DTKROOT>/cuda/env.sh 依赖 BASH_SOURCE 计算自身路径；zsh 里
# BASH_SOURCE 为空，它会把自己算成当前目录并 source 回自身，形成无限
# 递归（报 job table full or recursion limit exceeded）。因此这里不执行
# 上游脚本，直接按 cuda/cuda-12/env.sh 的语义内联赋值，两种 shell 行为
# 一致。SC 上实测 CUDA_PATH 指向 <DTKROOT>/cuda/cuda，nvcc 可用。
# ------------------------------------------------------------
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
# SC 上该前缀存在且 libssl.so.1.1 已实测可用（venv-torch 的 torch 2.1.0
# 可正常 import）。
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
# ------------------------------------------------------------
# 安装命令留档（SC 实测，2026-12-14 更新）
#
# 以下命令仅作可复现记录，source 时不执行。SC 与 AC9R 共用
# /public/software/apps/DeepLearning 的 DTK wheel 仓库；PyQUDA 使用
# venv-torch 中的 DTK torch 2.1.0：
#   ~/quda-build/venv-torch/bin/python -c 'import torch; print(torch.__version__)'
#   # 2.1.0（DTK wheel，需 OPENSSL11_PREFIX）
# 注意：$HOME/miniforge3 的 base 里另有一个 torch 2.6.0+cu124，它是
# NVIDIA CUDA 版，与 DCU/PyQUDA 无关，不要用于 backend='torch'。
#
# conda 环境是从 ac9r 前缀复制的迁移环境；在 SC 上的重定位记录：
#   conda install -y --force-reinstall --copy openmpi=5.0.11
#   conda install -y --force-reinstall --copy rdma-core=66.0
#   conda install -y --copy curl
#   conda install -y --force-reinstall --copy ca-certificates openssl libcurl
#   conda install -y --force-reinstall --copy zsh ncurses
#   #   zsh：修复 zle/parameter/regex 模块与 functions 路径（ac9r 前缀）
#   #   ncurses：修复 clear/terminfo 路径（ac9r 前缀）
#   # bin/、etc/ 下 88 个文本脚本的 ac9r 前缀批量重定位：
#   grep -rIl 'ac9rhm6bgh' "$HOME/miniforge3/bin" "$HOME/miniforge3/etc" |
#     xargs sed -i 's|/work/home/ac9rhm6bgh/miniforge3|'"$HOME"'/miniforge3|g'
#   # venv-torch：pyvenv.cfg 的 home 改为本机 miniforge3，bin/ 脚本同样重定位
# ------------------------------------------------------------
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
# QUDA + PyQUDA（SC 已构建，2026-12-14 实测路径存在）
#
# 构建不在本文件跑：必须在带 DCU 的计算节点完成。
#   sbatch ~/quda-build/build-quda.sh       # 首次构建（约 60-90 分钟）
#   sbatch ~/quda-build/build-pyquda-ext.sh # 生成 PyQUDA 的 Cython 扩展
#   sbatch ~/quda-build/final-full.sh       # 端到端验证
# SC 上另有 c128mg 系列构建脚本与日志（build-quda-c128mg*.sh、
# venv-pyquda-c128mg、pyquda-src-20261211-*），按需使用。
#
# 为何不用 /public/software/apps/quda：那是 2020-11-20 产物，
#   - libquda.so 依赖 libhip_hcc.so.3，DTK 24.04.3 起已移除；
#   - 其 quda.h 没有 QudaFFTSymmType，而 PyQUDA 的 .pxd 需要该类型。
#
# 为何统一用 DTK 25.04.2（本文件开头已统一）：
#   torch 依赖 libhipblas.so.0 / librocblas.so.0；
#   PyQUDA 的 quda 扩展（按 25.04.2 编译）依赖 .so.2 / .so.4。
#   只有 25.04.2 同时提供这两套 soname，因此 torch 与 PyQUDA 可共存。
#   SC 的 25.04.2 已实测 lib/ 下同时存在 .so.0 与 .so.2/.so.4。
#
# PyQUDA 的 DCU 后端走 torch（backend='torch', backend_target='hip'）：
#   CuPy 的 ROCm wheel 要求符号版本 hip_4.3，DTK 不提供，故不可用。
#   DTK torch 2.1.0 wheel 还缺 libssl.so.1.1，已由上面的 OPENSSL11_PREFIX 解决。
# ------------------------------------------------------------
export QUDA_PATH="$HOME/quda-build/quda-install"
export PYQUDA_VENV="$HOME/quda-build/venv-torch"
# PyQUDA 的 quda 扩展（site-packages/pyquda/quda*.so）RPATH 是迁移前
# ac9r 的路径（/work/home/ac9rhm6bgh/quda-build/quda-install/lib），运行时
# 必须把本机 QUDA_PATH/lib 前置到 LD_LIBRARY_PATH，否则 pyquda.init()
# 报 ImportError: libquda.so: cannot open shared object file（2026-12-14
# 在 kshdtest01 实测）。幂等前置。
if [ -d "$QUDA_PATH/lib" ]; then
    case ":${LD_LIBRARY_PATH:-}:" in
        *":$QUDA_PATH/lib:"*) ;;
        *) export LD_LIBRARY_PATH="$QUDA_PATH/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ;;
    esac
fi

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
    if [ "${DTKROOT:-}" != "/public/software/compiler/rocm/dtk-$ver" ]; then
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
    if [ -d "$QUDA_PATH/lib" ]; then
        case ":${LD_LIBRARY_PATH:-}:" in
            *":$QUDA_PATH/lib:"*) ;;
            *) export LD_LIBRARY_PATH="$QUDA_PATH/lib:$LD_LIBRARY_PATH" ;;
        esac
    fi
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
# UCX：禁用 cuda 传输层模块（2026-12-14 SC 复核）
#
# 为什么：conda UCX 1.23 的 libuct_cuda.so.0 的 DT_NEEDED 里含
# libcuda.so.1，而全机唯一的 libcuda.so.1 在 DTK 的 CUDA 兼容层里
# （<DTKROOT>/cuda/cuda/lib64/libcuda.so.1）。本文件上面把 CUDA 兼容层
# 放进运行期 LD_LIBRARY_PATH，于是 libuct_cuda 能被 dlopen；
# MPI_Init 时 pml_ucx -> ucp_init -> uct_md_open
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
# MPI 环境隔离（SC 实测重写，2026-12-14）
# ------------------------------------------------------------
# 本机登录 profile 会 `module load mpi/hpcx/2.11.0/gcc-7.3.1`，向环境
# 注入 HPC-X 4.x 的 OMPI_MCA_* / OPAL_PREFIX / UCX_* 变量。conda 的
# OpenMPI 5.0.11 与这些变量混搭时，import mpi4py / pyquda 在登录节点
# 直接 SIGSEGV（ac9r 记录过同类 ABI 混载问题，但 SC 的触发条件不同）：
#
#   [login02] Signal: Segmentation fault (11), Address not mapped
#   （或）No components were able to be opened in the pml framework
#
# 2026-12-14 在 SC 上逐项实测的根因：
#   1. 不能把 OMPI_MCA_mca_base_component_path 钉到
#      $HOME/miniforge3/lib/openmpi：conda-forge openmpi 5 在该目录只放
#      5 个 GPU 附加组件（mca_btl_smcuda 等），核心 pml/btl 组件静态
#      编译在 libmpi 内；钉死后 OpenMPI 找不到 pml 组件 -> 段错误。
#      （ac9r 上的这条修复依赖其环境组件布局，SC 不适用。）
#   2. HPC-X 注入的 OMPI_MCA_pml=ucx 指定的 ucx pml 在 conda 构建中
#      不可用 -> 报 "No components were able to be opened in the pml
#      framework"；清掉后 OpenMPI 自动选择内置组件，导入恢复。
#   3. OPAL_PREFIX 指向 HPC-X，conda 的 mpirun/prterun 会去 HPC-X 目录
#      找 help/数据文件 -> prterun-exec-failed；清掉后
#      `mpirun --version` 正常（Open MPI 5.0.11 / PRRTE 3.0.14）。
#
# 修复方式：清掉 HPC-X 注入的变量，不设置 component_path，让 conda
# OpenMPI 5 用内置静态组件与自己的前缀。实测（2026-12-14）：
#   python -c "import mpi4py.MPI"            -> OK
#   venv-torch/bin/python -c "import pyquda" -> OK
#   mpirun --version                         -> Open MPI 5.0.11
#
# 注意：srun --mpi=pmix 会在子进程里重新注入一批 PMIx 变量（由 Slurm
# 管理），本段只清理交互 shell；计算节点上的 srun 组合需按作业实测。
# ------------------------------------------------------------
unset OPAL_PREFIX OMPI_HOME MPI_HOME PMIX_HOME
unset OMPI_MCA_pml OMPI_MCA_btl OMPI_MCA_coll_hcoll_enable OMPI_MCA_coll_hcoll_np \
      OMPI_MCA_btl_openib_allow_ib OMPI_MCA_btl_openib_warn_default_gid_prefix \
      OMPI_MCA_btl_openib_warn_no_device_params_found \
      OMPI_MCA_mca_base_component_path PMIX_MCA_mca_base_component_path
unset UCX_NET_DEVICES UCX_IB_PCI_BW UCX_IB_ADDR_TYPE UCX_RC_MLX5_TIMEOUT UCX_DC_MLX5_TIMEOUT \
      UCX_MAX_EAGER_LANES UCX_MAX_RNDV_LANES UCX_RNDV_THRESH UCX_ZCOPY_THRESH UCX_WARN_UNUSED_ENV_VARS
