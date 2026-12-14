# AGENTS.md — scnq-v20261214

SC 集群宿主机（login02，用户 `scnq0utpop`）环境配置 v2026-12-14（当前最新）。
目录由 `../ac9r-v20261202/` 派生后按 SC 实测重配置，含 3 个入库文件：

| 文件 | Git | 说明 |
|---|---|---|
| `env.sh` | 入库 | 主配置：模块根 `/public/software/modules`、DTK 25.04.2、CUDA 兼容层、OpenSSL 1.1、QUDA/PyQUDA、UCX/MPI 隔离、mamba 初始化 |
| `_bashrc` | 入库（目录内 `.gitignore` 放行） | 本机 `~/.bashrc` 快照：系统最简版 + `~/.local/bin` PATH，**不含**环境入口 |
| `_zshrc` | 入库（目录内 `.gitignore` 放行） | 本机 `~/.zshrc` 快照，与 `../_zshrc` 逐字节一致 |
| `setup.md` | 入库 | 本次重配置的完整经验手册：差异、前缀迁移、MPI/UCX、zsh/ncurses、PyQUDA/PyQCU、Slurm 模板、验证矩阵与排错速查 |

根 `.gitignore` 第 1 节 `*` 默认忽略一切，`_bashrc`/`_zshrc` 无扩展名因此被命中；
目录内 `.gitignore` 用 `!_bashrc`、`!_zshrc` 重新放行（与 `../ac9r-v20261202/` 同一策略）。

**本机部署是符号链接**（2026-12-14 实测）：`~/.bashrc`、`~/.zshrc`、`~/env.sh`
分别指向本目录的 `_bashrc`、`_zshrc`、`env.sh`。因此修改本目录文件即改变本机
生效配置；`diff -q` 三方核对见文末验证段。

## 与 AC9R 快照的差异

| 项 | AC9R（`../ac9r-v20261202`） | SC（本目录） |
|---|---|---|
| 模块根 | `/public/software/modules/base` | `/public/software/modules` |
| git 模块 | `git/2.30.2-gcc-7.3.1` | `apps/git/2.30.2` |
| 登录预置 DTK | `dtk/22.04.2`（文档记录） | `dtk-22.10.1`（`/etc/profile.d/rocm-gcc-mpi-default.sh` 实测） |
| DTKROOT | `/public/software/compiler/dtk-X` | `/public/software/compiler/rocm/dtk-X` |
| conda 环境 | 本机新建 | 从 ac9r 前缀复制，已重定位（见下节） |
| HPC-X MPI | 组件路径钉死 conda 目录有效 | 钉死会导致 pml 组件缺失崩溃，改为清理注入变量 |
| `_bashrc` | 仅 codex PATH | 仅 `~/.local/bin`（codex 未装，2026-12-14 删除失效的 `/work/home/ac9rhm6bgh` 路径） |

## env.sh

### 模块系统

1. `module` 不存在时 `. /etc/profile.d/modules.sh`；该脚本用 `ps` 探测当前 shell，
   zsh 下加载 `/usr/share/Modules/init/zsh`，得到可用的 module 函数（实测）。
2. `MODULEPATH` 缺少 `/public/software/modules` 时 `module use` 补齐（幂等）。
3. **直接 `unset LOADEDMODULES _LMFILES_` 清空状态**，再 `module load`：本机登录
   profile 预置 `compiler/devtoolset/7.3.1`、`mpi/hpcx/2.11.0/gcc-7.3.1`、
   `compiler/rocm/dtk-22.10.1`，且这套 Modules 实现的 `purge`/`unload` 不可靠
   （`LOADEDMODULES` 常残留），各 dtk 模块又互相 conflict。
4. `: "${DTKROOT:?...}"` 断言加载成功；`DTKROOT` 与期望版本不符时告警但不断开。
5. `module` 是函数，命令后不能接管道——管道会让它在子 shell 里执行而丢环境。

版本统一 `25.04.2`（`DTK_VERSION` 可覆盖）：只有该版本同时提供 `libhipblas`/
`librocblas` 的 `.so.0` 与 `.so.2`/`.so.4`；torch 需要 `.so.0`，按 25.04.2 编译的
PyQUDA 扩展需要 `.so.2`/`.so.4`（SC 的 `lib/` 下两套已实测存在）。

### CUDA 兼容层

不执行上游 `<DTKROOT>/cuda/env.sh`：它用 `BASH_SOURCE` 计算路径，zsh 下为空并
无限递归（`job table full or recursion limit exceeded`）。本文件按 `cuda/cuda-12/env.sh`
语义内联设置 `CUDA_PATH`/`CUDA_HOME`/`CUDA_BIN_PATH`/`PATH`/`LD_LIBRARY_PATH`/
`LIBRARY_PATH`/`C_INCLUDE_PATH`/`CPLUS_INCLUDE_PATH`，每项做存在性判断与前缀去重。
`CUDAARCHS=75`（DTK Z100SM 是 gfx906，官方 env.sh 设 75，由调用方按需覆盖）。
实测 `nvcc` 解析到 `<DTKROOT>/cuda/cuda/bin/nvcc`。

### OpenSSL 1.1 前缀

DTK torch 2.1.0 wheel 链接 `libssl.so.1.1`，系统只有 `libssl.so.1.0.2k` 与
`libssl.so.3`。独立前缀 `OPENSSL11_PREFIX`（默认 `$HOME/quda-build/openssl11`，
`mamba create -y -p ... "openssl=1.1"`）幂等前置到 `LD_LIBRARY_PATH`；缺失时打印
修复命令但不中断。SC 上该前缀存在，`venv-torch` 的 torch 2.1.0 已实测可导入。

### 安装命令留档（`: <<'EOF'` 块）

heredoc 内命令仅作可复现记录，source 不执行（`:` 空命令 + heredoc 丢弃）。
内容：git 身份/密钥 → clone configure → `vim_init.sh`/`sh_init.sh -z` → Miniforge3 →
清华 conda-forge 镜像 → mamba 装基础工具（含 `python=3.10.11`、`hdf5=2.2.0=mpi_openmpi*`）
→ pip 科学栈 → mpi4py/h5py 源码编译 → DTK torch 2.1.0 wheel 经本地软链接 `--no-index`
安装。SC 与 AC9R 共用 `/public/software/apps/DeepLearning/whl/dtk-24.04/...` 路径（实测存在）。

**注意**：`$HOME/miniforge3` 的 base 另装有 `torch 2.6.0+cu124`（NVIDIA CUDA 版，
与 DCU 无关）；PyQUDA 必须用 `venv-torch` 的 DTK torch 2.1.0。

### QUDA / PyQUDA

`QUDA_PATH=$HOME/quda-build/quda-install`、`PYQUDA_VENV=$HOME/quda-build/venv-torch`、
`PYCPARSER_FAKE_LIBC`、`PYQUDA_CSTUB`。构建不在本文件执行，必须在带 DCU 的计算节点
用 `sbatch`（`build-quda.sh`、`build-pyquda-ext.sh`、`final-full.sh`）；SC 上另有
c128mg 系列脚本与日志（`build-quda-c128mg*.sh`、`venv-pyquda-c128mg`、`pyquda-src-*`）。

不用 `/public/software/apps/quda`（2020-11-20 产物）：其 `libquda.so` 依赖已被
DTK 24.04.3 移除的 `libhip_hcc.so.3`，且 `quda.h` 缺 `QudaFFTSymmType` 而 PyQUDA
的 `.pxd` 需要该类型。PyQUDA 的 DCU 后端走 torch（`backend='torch',
backend_target='hip'`），因为 CuPy 的 ROCm wheel 要求 `hip_4.3` 符号版本，DTK 不提供。

### 函数

| 函数 | 作用 |
|---|---|
| `quda_use_dtk [ver]` | 切到指定 DTK；先试 `module load`，`DTKROOT` 未变则清空 `LOADEDMODULES`/`_LMFILES_` 重载，再把 `lib/lib64/hip/lib` 前置到 `LD_LIBRARY_PATH`；SC 的路径前缀是 `/public/software/compiler/rocm/dtk-$ver` |
| `quda_activate_pyquda` | `quda_use_dtk` + 幂等前置 OpenSSL 1.1 + 导出 `QUDA_PATH`，打印解释器与 `init()` 用法 |
| `quda_install_pyqcu [backend]` | `PYQCU_BUILD_BACKEND`（默认 `kupl`）+ `MAKEFLAGS=-j2` 调 `pip install --no-cache-dir pyqcu` |

之后是 `mamba shell init` 生成块（`MAMBA_EXE`/`MAMBA_ROOT_PREFIX`/`shell hook`，
失败回退 alias），并以 `mamba activate base` 结尾。

### UCX 禁用 cuda 传输层

`UCX_MODULES=-cuda`。原因：conda UCX 1.23 的 `libuct_cuda.so.0` 依赖全机唯一的
`libcuda.so.1`（在 DTK CUDA 兼容层里）；MPI_Init 时 `uct_cuda_copy_md_is_dmabuf_supported`
调 `cuDeviceGetAttribute(124)`，DTK 桩不支持该枚举 → abort(6)，`srun rc=134`。
负项列表等于只加载编译进 `libucs` 的模块（sm/self/tcp/sysv/posix）。要保留 IB 又要
禁 cuda 用 `UCX_MODULES=cma,ib,rdmacm`；`all,-cuda` 的减法不生效。恢复原状：
删掉该段或 `export UCX_MODULES=all`。

### conda libstdc++ 前置

`$HOME/miniforge3/lib` 幂等前置到 `LD_LIBRARY_PATH`：系统 `/usr/lib64/libstdc++.so.6`
是 RHEL7 旧版（最高 GLIBCXX_3.4.19），PyQCU 的 `libqcu.so` 需 3.4.20+；前置后
`python -m pyqcu --json` 的 kupl/cuda 均为 `available=true`（ac9r 记录，SC 沿用）。
副作用：系统 `/usr/bin/curl`（7.29.0 前端）会加载 conda libcurl 8.23.0，报
`curl: (4)` ABI 混搭错误；用 conda 的 `curl` 8.23.0 前端或 `wget`/`python3` 替代。

### MPI 环境隔离（SC 关键差异）

登录 profile 的 `mpi/hpcx/2.11.0/gcc-7.3.1` 向环境注入 HPC-X 4.x 的
`OMPI_MCA_*`/`OPAL_PREFIX`/`UCX_*`。conda OpenMPI 5.0.11 混搭时 `import mpi4py`/
`pyquda` 在登录节点 SIGSEGV（或报 `No components were able to be opened in the
pml framework`）。2026-12-14 逐项实测的三条根因：

1. **不能**把 `OMPI_MCA_mca_base_component_path` 钉到 `$HOME/miniforge3/lib/openmpi`：
   conda-forge openmpi 5 在该目录只放 5 个 GPU 附加组件，核心 pml/btl 组件静态编译在
   `libmpi` 内；钉死后 OpenMPI 找不到 pml 组件即段错误（ac9r 的这条修复依赖其组件
   布局，SC 不适用）。
2. HPC-X 注入的 `OMPI_MCA_pml=ucx` 指定的 ucx pml 在 conda 构建中不可用 → pml 框架
   无组件错误；清掉后自动选择内置组件。
3. `OPAL_PREFIX` 指向 HPC-X，conda 的 `mpirun`/`prterun` 去 HPC-X 目录找 help/数据
   文件 → `prterun-exec-failed`；清掉后 `mpirun --version` 正常（Open MPI 5.0.11 /
   PRRTE 3.0.14）。

因此本文件 `unset` 全部 HPC-X 相关变量（`OPAL_PREFIX`、`OMPI_HOME`、`MPI_HOME`、
`PMIX_HOME`、`OMPI_MCA_pml/btl/coll_*/btl_openib_*`、`mca_base_component_path`、
`PMIX_MCA_mca_base_component_path`、`UCX_NET_DEVICES/IB_*/RC_*/MAX_*/RNDV_*/ZCOPY_*`），
不设置 component_path。实测（2026-12-14）：`mpi4py`、base/venv 的 `pyquda` 导入均 OK。

注意：`srun --mpi=pmix` 会在子进程重新注入 PMIx 变量（由 Slurm 管理），本段只清理
交互 shell；计算节点上 srun + PyQUDA 的组合需按作业实测，未在登录节点验证。

## conda 环境迁移与重定位（2026-12-14）

`$HOME/miniforge3` 与 `$HOME/quda-build/venv-torch` 是从 ac9r 前缀整体复制来的，
大量文件内嵌 `/work/home/ac9rhm6bgh/...`。本轮处理与实测：

| 问题 | 处理 | 验证 |
|---|---|---|
| `bin/`、`etc/` 88 个文本脚本 shebang/内容指向 ac9r（`conda`、`pip`、`activate` 等） | 备份后在当前前缀批量 `sed` 重定位 | `conda --version` = 26.7.1 |
| venv `pyvenv.cfg` 的 `home` 指向 ac9r，venv Python 报 `No module named 'encodings'` | `home` 改为本机 `miniforge3/bin`；`venv/bin` 13 个文本脚本重定位 | venv `torch 2.1.0`、`pip 23.0.1` 正常 |
| openmpi 5.0.11 的 `prterun` help 路径指向 ac9r，`mpirun` 报 `prterun-exec-failed` | `conda install --force-reinstall --copy openmpi=5.0.11`（build 更新为 `hae23742_4`） | `mpirun --version`、`prterun --version` 正常 |
| rdma-core 的 `libibverbs.so.1` 内嵌 ac9r 配置目录 | `conda install --force-reinstall --copy rdma-core=66.0` | `strings` 显示 `$HOME/miniforge3/etc/libibverbs.d` |
| `libcurl` 的 CA 路径指向 ac9r（`curl: (77)`） | `conda install --force-reinstall --copy ca-certificates openssl libcurl` + 安装 `curl` 8.23.0 前端 | conda curl 请求 rc=0、Python urllib HTTPS OK |
| conda zsh 5.9.2 的模块/functions 路径指向 ac9r，`zle/parameter/regex` 加载失败 | `conda install --force-reinstall --copy zsh` | `strings zsh` 显示本机 `lib/zsh/5.9.2`；交互启动无模块错误 |
| conda ncurses 的 terminfo 路径指向 ac9r，`clear` 报 `terminals database is inaccessible` | `conda install --force-reinstall --copy ncurses` | `libtinfo` 路径为本机；`clear` 正常输出转义序列 |

遗留与限制：
- 更深层的二进制前缀可能仍有 ac9r 残留（已抽查 `libucm`/`libmpi`/`pyquda` 无命中）；
  若再看到 `/work/home/ac9rhm6bgh` 警告，按上表方法 `conda install --force-reinstall
  --copy <包名>` 处理，或整体重建 miniforge3。
- `conda-meta/*.json` 中旧包的 prefix 记录未改写（不影响运行）。
- 从 ac9r 复制来的旧包缓存（`$HOME/miniforge3/pkgs`）中有 softlink 被解引用成普通
  文件的损坏包，重装时用独立 `CONDA_PKGS_DIRS` 下载，不要直接复用旧缓存。
- base 的 `torch 2.6.0+cu124` 与 DCU/PyQUDA 无关，不要混用。

## _bashrc（入库）

系统默认最简版：`/etc/bashrc`、注释掉的 `SYSTEMD_PAGER`、按存在性加载
`$HOME/.vscode-server/sysroot.sh`，以及 `~/.local/bin` 的 PATH（opencode/claude 所在；
2026-12-14 删除失效的 `/work/home/ac9rhm6bgh/.local/bin`——SC 的 `/work/home` 无该
路径且本机未装 codex）。**不 source** `~/configure/env.sh`、`~/env-key.sh`、`~/env.sh`：
bash 交互会话不自动加载仓库环境，需依赖 zsh 入口或会话内手工 source。这与 ac9r 的
选择一致；需要 bash 也加载时再在 `@ENV@` 段手动追加。

`sysroot.sh` 由 `lib/_snsc` 的 sysroot 安装器生成（幂等、带存在性判断），缺失是正常状态。

## _zshrc（入库）

与 `../_zshrc` 逐字节一致（`diff` 无输出），即 `bin/sh_init.sh -z` 的标准部署版本：
p10k instant prompt、`ZSH_THEME="robbyrussell"`、插件 `git`/`you-should-use`/
`zsh-syntax-highlighting`/`zsh-autosuggestions`、按 `SSH_CONNECTION` 选择 `EDITOR`、
全内置展开的 PS1、`unsetopt complete_in_word`；末尾 `@ENV@` 段依次 source
`~/configure/env.sh`、`~/env-key.sh`、`~/env.sh`（均带 `-r` 判断）。

实际启动链：`zsh` → `~/.zshrc`（符号链接到本目录 `_zshrc`）→ `~/configure/env.sh`
→ `~/env.sh`（符号链接到本目录 `env.sh`）。

## 已知环境陷阱

### DTK 的 `cuda/env.sh` 在 zsh 下无限递归

见「CUDA 兼容层」：上游脚本依赖 `BASH_SOURCE`，zsh 下把路径算成当前目录并递归
source 自身；本文件已内联规避，bash/zsh 结果一致。

### conda/HPC-X MPI 混搭

见「MPI 环境隔离」：三条根因与清理清单；登录节点导入已恢复，srun 组合待计算节点实测。

### conda libcurl 遮蔽系统 libcurl（curl 退出码 4）

`$HOME/miniforge3/lib` 前置后，`/usr/bin/curl`（7.29.0 前端）加载 conda libcurl 8.23.0，
报 `curl: (4) ...build-time decision`。判断：`curl --version` 前端与 `libcurl/` 版本
不一致。修复：PATH 中 conda 的 `curl` 8.23.0（`$HOME/miniforge3/bin/curl`）优先；
或单次 `env -u LD_LIBRARY_PATH /usr/bin/curl`；Python `urllib` 不受影响（实测 HTTPS OK）。

### zsh 启动错误（2026-12-14 修复）

- `clc` 是 oh-my-zsh 的 alias（`clc=clear`）。曾报 `terminals database is inaccessible`：
  conda ncurses 的 `libtinfo` 内嵌 ac9r terminfo 路径；`conda install --force-reinstall
  --copy ncurses` 后恢复（系统 `/usr/bin/clear` 一直正常）。
- conda zsh 5.9.2（`$HOME/miniforge3/bin/zsh`，PATH 中最先）曾因内嵌 ac9r 模块路径报
  `failed to load module zsh/zle|parameter|regex`、`compinit: function definition file
  not found`；重装 zsh 后恢复。
- 非登录交互 zsh 仍会打印一次 `/etc/profile.d/rocm-gcc-mpi-default.sh:6: parse error
  near '|'`：该文件由 root 所有，第 6 行是 bash 正则语法（`[[ "$USER" =~ root|ksadmin ]]`），
  zsh 的 `/etc/zshrc` 在非登录交互 shell 中 source `/etc/profile.d/*.sh` 时无法解析。
  env.sh 的模块初始化不依赖它，功能无影响；消除需管理员修改系统脚本，或用户级在
  `~/.zshenv` 设 `setopt no_global_rcs`（会跳过全部全局 rc，改 shell 启动文件前需用户确认）。

### 旧版 zsh 的 `local -a x=(glob)`

SC 的 `/usr/bin/zsh` 是 5.0.2，声明+赋值写法会被排序限定符解析器误读。本目录
`env.sh` 不含该写法；修改含 glob 的数组代码时先 `local -a` 声明再赋值并加 `[ -d ]`。

## DCU 计算节点实测（kshdtest01，2026-12-14）

SC 的 DCU 分区是 `kshdtest01`（199 节点、796 DCU；旧构建脚本里的 `xahdtest` 分区已不存在）。
提交模板（显式资源，短测试）：

```bash
sbatch --partition=kshdtest01 --nodes=1 --ntasks=2 --cpus-per-task=2 \
  --gres=dcu:1 --time=00:15:00 -o data/tmp/dcu-env-test-%j.log <脚本>
```

实测结果（作业 131228964 / 131229728，节点 e06r4n05，DCU gfx906）：

| 项 | 结果 |
|---|---|
| env.sh（根 + scnq）source | rc=0；DTKROOT/CUDA_PATH/CUDAARCHS 正确；HPC-X 变量清理生效（`OMPI_MCA_pml`/`OPAL_PREFIX` 均 unset） |
| rocminfo | Hygon C86 7185 平台，`gfx906` 可见（`hipinfo` 在该节点 Permission denied，非关键） |
| venv torch | `torch 2.1.0 hip 5.7.24164`，`cuda_available True` |
| mpi4py（base） | Open MPI 5.0.11，导入正常 |
| PyQUDA init | `init([1,1,1,1], backend='torch', backend_target='hip')` 成功（initQuda 10.4 s，rc=0） |
| PyQCU | kupl `available=true`；cuda 后端 `Cython bridge is not built in this installation` |
| srun --mpi=pmix_v3 -n 2 | rank 0/1 正常输出，无崩溃（`srun --mpi=list` 支持 pmix_v3/pmi2） |
| srun + 多进程 PyQUDA | `srun --mpi=pmix_v3 -n 2` 下 grid [2,1,1,1]，P2P 启用（rank0 gpu0 ↔ rank1 gpu1），两 rank `pyquda init OK` + barrier OK（作业 131260464，1:43） |
| PyQCU 0.1.33 GPU 后端 | 本地源码 `$HOME/PyQCU` 离线构建（`PYQCU_BUILD_BACKEND=dcu`），`cuda` 键 `available=true`（`pyqcu/cuda/qcu.cpython-*.so` + 19.5 MB `libqcu.so`），kupl 同时可用（作业 131262361，9:36） |
| PyQCU selftest | venv-torch python：torch/kupl/cuda 三层 PASS（cuda 层 Device 66a1），overall PASS（作业 131264791）；base 的 torch 2.6.0+cu124 会在 `cudaGetDeviceCount` 崩溃，勿用 |

**PyQUDA 的 libquda 修复**：`site-packages/pyquda/quda*.so` 的 RPATH 是迁移前 ac9r 的
`/work/home/ac9rhm6bgh/quda-build/quda-install/lib`，不处理会报
`ImportError: libquda.so: cannot open shared object file`。env.sh 的 QUDA 段已把
`$QUDA_PATH/lib` 幂等前置到 `LD_LIBRARY_PATH`（`quda_activate_pyquda` 同样处理），
重测 `pyquda.init` 成功。

**PyQCU 后端（2026-12-14 实测）**：计算节点无外网 DNS（`pypi.org` 解析失败），pip 构建必须
离线：`PYQCU_BUILD_BACKEND=dcu pip install --no-index --no-build-isolation --no-deps
--no-cache-dir --force-reinstall ~/PyQCU`。构建依赖（setuptools 84/Cython 3.3.2/numpy 2.2.6/
wheel 0.48）已在 base 环境；本地源码 `$HOME/PyQCU`（0.1.33）是权威开发源。构建可在 CPU 分区
（kshctest）完成，不需要 DCU 设备；安装后 `pyqcu/cuda/`（DTK/ROCm 兼容 GPU 后端）与
`pyqcu/kupl/` 同时 available。`install.sh dcu` 只做 inplace 构建，安装到 site-packages 需用
`pip install .`（本轮即如此，0.1.19 → 0.1.33）。

**PyQCU 运行时必须用 venv-torch 的 python**：venv 的 DTK torch 2.1.0 下 selftest
`torch/kupl/cuda` 三层全部 PASS（cuda 层 `Device 66a1`，overall PASS）；base 的
torch 2.6.0+cu124（NVIDIA 版）在 DCU 上调用 `torch.cuda` 会经 NVIDIA libcudart 触发
DTK libcuda 桩 `cuGetProcAddress_v2` 段错误（2026-12-14 实测）。

完整的环境差异、前缀迁移、MPI/UCX、zsh/ncurses、PyQUDA/PyQCU、Slurm 作业模板、
验证矩阵与排错速查见 [`setup.md`](setup.md)。

## 验证

```bash
bash -n lib/scnq-v20261214/env.sh
zsh -n lib/scnq-v20261214/env.sh
git check-ignore -v lib/scnq-v20261214/_bashrc lib/scnq-v20261214/_zshrc   # 应显示 ! 否定规则（未被忽略）
diff -q lib/_zshrc lib/scnq-v20261214/_zshrc                               # 应无输出
grep -c 'configure/env.sh' lib/scnq-v20261214/_bashrc                      # 应为 0
# 本机部署一致性（三者均为指向本目录的符号链接）
diff -q ~/.bashrc lib/scnq-v20261214/_bashrc
diff -q ~/.zshrc  lib/scnq-v20261214/_zshrc
diff -q ~/env.sh  lib/scnq-v20261214/env.sh
# 干净环境 source（不依赖登录 profile；bash 与 zsh 各一次）
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin bash -c \
  'source lib/scnq-v20261214/env.sh; echo $DTKROOT; python -c "import mpi4py.MPI"'
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin zsh -f -c \
  'source lib/scnq-v20261214/env.sh; echo $DTKROOT; python -c "import mpi4py.MPI"'
# PyQUDA（venv）
$HOME/quda-build/venv-torch/bin/python -c 'import pyquda; print("ok")'
```

2026-12-14 实测结果：`bash -n`/`zsh -n` 均 0；干净 bash/zsh source 后
`DTKROOT=/public/software/compiler/rocm/dtk-25.04.2`、`CUDAARCHS=75`、
git=`/public/software/apps/git/2.30.2/bin/git`、nvcc 可用；`mpi4py` 与 `pyquda`
导入 OK；重复 source 后 PATH/LD_LIBRARY_PATH 各前缀计数为 1（幂等）。

本机专属内容（`/public/software` 路径、`dtk-25.04.2`、`$HOME/quda-build`、DCU 构建
脚本、conda 迁移修复记录）不能直接跨机器复用；复用时新建 `{name}-vYYYYMMDD` 目录
并逐项替换。分节/版本约定见 `../AGENTS.md`。
