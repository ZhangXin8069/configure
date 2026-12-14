# setup.md — scnq-v20261214 环境重配置经验手册

适用机器：SC 集群（Slurm 集群名 `cancon`）登录节点 `login02`，用户 `scnq0utpop`，
DCU（gfx906 / Hygon C86 7185）。
时间：2026-12-14。
定位：本目录 `env.sh` 是生效配置；本文件记录从 `../ac9r-v20261202/` 粗移植到本机
可用环境的**全部经验**（差异、根因、修复命令、验证与排错），供后续复用与排障。

> 本机部署是符号链接：`~/.bashrc`、`~/.zshrc`、`~/env.sh` 均指向本目录文件，
> 修改本目录即改变本机生效配置。改动后用文末「验证矩阵」回归。

## 1. 环境差异（SC vs AC9R）

| 项 | AC9R（`../ac9r-v20261202`） | SC（本目录） |
|---|---|---|
| 模块根 | `/public/software/modules/base` | `/public/software/modules` |
| git 模块 | `git/2.30.2-gcc-7.3.1` | `apps/git/2.30.2` |
| 登录预置 DTK | 文档记录 `dtk/22.04.2` | `/etc/profile.d/rocm-gcc-mpi-default.sh` 实测预置 `compiler/rocm/dtk-22.10.1` + `mpi/hpcx/2.11.0/gcc-7.3.1` |
| DTKROOT | `/public/software/compiler/dtk-X` | `/public/software/compiler/rocm/dtk-X` |
| DTK 25.04.2 路径 | 同左（双 soname） | `/public/software/compiler/rocm/dtk-25.04.2`，`lib/` 下 `.so.0` 与 `.so.2/.so.4` 齐全 |
| conda 环境 | 本机新建 | 从 ac9r 前缀整体复制，需重定位（见 §2.3） |
| HPC-X MPI 处理 | 组件路径钉死 conda 目录有效 | 钉死会导致 pml 组件缺失崩溃，改为清理注入变量（见 §2.4） |
| Slurm | `xahdtest` 分区 | `kshdtest01`（DCU）/ `kshctest`（CPU）；旧脚本分区名已失效 |
| `_bashrc` | codex PATH | `~/.local/bin`（codex 未装，已删失效 ac9r 路径） |

## 2. 从 ac9r 迁移的经验（按问题域）

### 2.1 模块系统与 DTK

- `module` 是 shell 函数：登录 bash 由 `/etc/profile.d/modules.sh` 定义，zsh 不继承；
  env.sh 用 `. /etc/profile.d/modules.sh` 兜底（该脚本用 `ps` 探测 shell，zsh 下加载
  `/usr/share/Modules/init/zsh`，实测可用）。
- SC 的模块根是 `/public/software/modules`；`MODULEPATH` 缺少时 `module use` 补齐（幂等）。
- 本机 Modules 的 `purge`/`unload` 不可靠（`LOADEDMODULES` 残留），各 dtk 模块互 conflict：
  **先 `unset LOADEDMODULES _LMFILES_` 再 `module load`**，`module` 命令后不能接管道。
- DTK 统一 `25.04.2`：只有它同时提供 `libhipblas`/`librocblas` 的 `.so.0` 与 `.so.2/.so.4`，
  torch 与 PyQUDA 扩展可共存；`quda_use_dtk` 的 SC 路径是
  `/public/software/compiler/rocm/dtk-$ver`（ac9r 快照里写的是 `compiler/dtk-$ver`，需按机器改）。

### 2.2 CUDA 兼容层与 zsh 递归

- 不执行 `<DTKROOT>/cuda/env.sh`：它依赖 `BASH_SOURCE`，zsh 下把路径算成当前目录并
  source 回自身，报 `job table full or recursion limit exceeded`。env.sh 按
  `cuda/cuda-12/env.sh` 语义内联设置 `CUDA_PATH`/`CUDA_HOME`/`CUDA_BIN_PATH`/`PATH`/
  `LD_LIBRARY_PATH`/`LIBRARY_PATH`/`C_INCLUDE_PATH`/`CPLUS_INCLUDE_PATH`，每项存在性判断
  与前缀去重；`nvcc` 解析到 `<DTKROOT>/cuda/cuda/bin/nvcc`，`CUDAARCHS=75`。

### 2.3 conda 环境前缀迁移（重点）

`$HOME/miniforge3` 与 `$HOME/quda-build/venv-torch` 是从 ac9r 前缀整体复制来的，
大量文件内嵌 `/work/home/ac9rhm6bgh/...`。识别与修复：

1. **识别**：`strings <lib> | grep ac9rhm6bgh` 或直接运行报错（如 `pyvenv.cfg` 的
   `No module named 'encodings'`、`libibverbs` 的 `couldn't open config directory`）。
2. **文本脚本重定位**（88 个 `bin/`、`etc/` 文件 + 13 个 venv `bin/` 文件）：
   ```bash
   grep -rIl 'ac9rhm6bgh' "$HOME/miniforge3/bin" "$HOME/miniforge3/etc" |
     xargs sed -i 's|/work/home/ac9rhm6bgh/miniforge3|'"$HOME"'/miniforge3|g'
   grep -rIl 'ac9rhm6bgh' "$HOME/quda-build/venv-torch/bin" |
     xargs sed -i 's|/work/home/ac9rhm6bgh/quda-build|'"$HOME"'/quda-build|g'
   ```
   备份保存在 `data/tmp/conda-prefix-backup/`（临时目录，不入库）。
3. **包重装**（二进制前缀无法 sed；`conda --copy` 在当前前缀重新解包并替换前缀）：
   ```bash
   conda install -y --force-reinstall --copy openmpi=5.0.11
   conda install -y --force-reinstall --copy rdma-core=66.0
   conda install -y --copy curl
   conda install -y --force-reinstall --copy ca-certificates openssl libcurl
   conda install -y --force-reinstall --copy zsh ncurses
   ```
   典型症状：`prterun-exec-failed`、`libibverbs` ac9r 配置目录、`curl: (77)` CA 路径、
   `zle/parameter/regex` 模块加载失败、`clear: terminals database is inaccessible`。
4. **旧包缓存损坏**：从 ac9r 复制来的 `$HOME/miniforge3/pkgs` 中有 softlink 被解引用成
   普通文件（`info/paths.json` 声明 `softlink`，实际是普通文件），libmamba 报
   `cannot copy symlink: Invalid argument`。**不要复用旧缓存**；用独立目录下载：
   ```bash
   export CONDA_PKGS_DIRS=$HOME/configure/data/tmp/conda-pkgs
   ```
5. **venv 修复**：`venv-torch/pyvenv.cfg` 的 `home` 改为 `$HOME/miniforge3/bin`；
   venv 的 `bin/` 脚本 shebang 同样重定位；修复后 `torch 2.1.0`、`pip 23.0.1` 正常。
6. **遗留**：更深的二进制前缀可能仍有残留（已抽查 `libucm`/`libmpi`/`pyquda` 无命中）；
   再出现时按上表 `conda install --force-reinstall --copy <包>` 处理，或整体重建 miniforge3。
   `conda-meta/*.json` 的旧 prefix 记录未改写（不影响运行）。

### 2.4 MPI 与 UCX

登录 profile 的 hpcx 模块注入 HPC-X 4.x 的 `OMPI_MCA_*`/`OPAL_PREFIX`/`UCX_*`，
与 conda OpenMPI 5.0.11 混搭时 `import mpi4py`/`pyquda` 在登录节点 SIGSEGV。三条根因
（2026-12-14 逐项实测）：

1. **不能**把 `OMPI_MCA_mca_base_component_path` 钉到 `$HOME/miniforge3/lib/openmpi`：
   conda-forge openmpi 5 在该目录只放 5 个 GPU 附加组件，核心 pml/btl 组件静态编译在
   `libmpi` 内；钉死后找不到 pml 组件 → 段错误（ac9r 的这条修复在 SC 不适用）。
2. HPC-X 注入的 `OMPI_MCA_pml=ucx` 指定的 ucx pml 在 conda 构建中不可用 → 报
   `No components were able to be opened in the pml framework`。
3. `OPAL_PREFIX` 指向 HPC-X → conda 的 `mpirun`/`prterun` 去 HPC-X 目录找 help/数据 →
   `prterun-exec-failed`。

修复：env.sh 统一 `unset` HPC-X 相关变量（`OPAL_PREFIX`、`OMPI_HOME`、`MPI_HOME`、
`PMIX_HOME`、`OMPI_MCA_pml/btl/coll_*/btl_openib_*`、`mca_base_component_path`、
`PMIX_MCA_mca_base_component_path`、`UCX_NET_DEVICES/IB_*/RC_*/MAX_*/RNDV_*/ZCOPY_*`），
不设置 component_path。实测：登录节点与计算节点 `mpi4py`/`pyquda` 导入 OK，
`mpirun --version` = Open MPI 5.0.11，`srun --mpi=pmix_v3 -n 2` 正常。

UCX 保留 `UCX_MODULES=-cuda`：conda UCX 的 `libuct_cuda.so.0` 依赖 DTK 的 `libcuda.so.1`
桩，`cuDeviceGetAttribute(124)` 不支持 → abort(6)；负项列表等于只加载编译进 `libucs`
的模块（sm/self/tcp/sysv/posix）。要保留 IB 又要禁 cuda 用 `UCX_MODULES=cma,ib,rdmacm`。

### 2.5 zsh 启动链

- conda zsh 5.9.2（`$HOME/miniforge3/bin/zsh`，PATH 中最先）曾内嵌 ac9r 模块/functions
  路径，报 `failed to load module zsh/zle|parameter|regex`、`compinit: function
  definition file not found`；重装 zsh 后恢复。
- `clc` 是 oh-my-zsh 的 alias（`clc=clear`）。曾报 `terminals database is inaccessible`：
  conda ncurses 的 `libtinfo` 内嵌 ac9r terminfo 路径；重装 ncurses 后恢复
  （系统 `/usr/bin/clear` 一直正常）。
- 非登录交互 zsh 仍会打印一次 `/etc/profile.d/rocm-gcc-mpi-default.sh:6: parse error
  near '|'`：该文件 root 所有，第 6 行是 bash 正则语法（`[[ "$USER" =~ root|ksadmin ]]`），
  `/etc/zshrc` 在非登录交互 shell 中 source `profile.d` 时无法解析。env.sh 的模块初始化
  不依赖它；消除需管理员修改系统脚本，或用户级在 `~/.zshenv` 设 `setopt no_global_rcs`
  （会跳过全部全局 rc，改 shell 启动文件前需用户确认）。

### 2.6 PyQUDA（单进程与多进程）

- 路径：`QUDA_PATH=$HOME/quda-build/quda-install`、`PYQUDA_VENV=$HOME/quda-build/venv-torch`；
  构建在计算节点用 `sbatch`（`build-quda.sh`、`build-pyquda-ext.sh`、`final-full.sh`）。
- **libquda 查找**：`site-packages/pyquda/quda*.so` 的 RPATH 是迁移前 ac9r 的
  `/work/home/ac9rhm6bgh/quda-build/quda-install/lib`，不处理会报
  `ImportError: libquda.so: cannot open shared object file`。env.sh 的 QUDA 段与
  `quda_activate_pyquda` 已把 `$QUDA_PATH/lib` 幂等前置到 `LD_LIBRARY_PATH`。
- 单进程：`pyquda.init([1,1,1,1], backend='torch', backend_target='hip')` 成功
  （initQuda 约 10 s）。
- 多进程：`srun --mpi=pmix_v3 -n 2` 下 grid `[2,1,1,1]`，P2P 启用（rank0 gpu0 ↔
  rank1 gpu1），两 rank init/barrier OK（作业 131260464，1:43）。
- `libquda.so` 已启用 MPI（`-DQUDA_MPI=ON`，链接 conda `libmpi.so.40`）。

### 2.7 PyQCU

- 本地源码 `$HOME/PyQCU`（0.1.33）是权威开发源；`install.sh [kupl|cuda|dcu]` 中
  `dcu` = DTK/ROCm 兼容 GPU 库 + Cython 扩展（SC 的正确后端）。
- **计算节点无外网 DNS**（`pypi.org` 解析失败），pip 构建必须离线：
  ```bash
  cd "$HOME/PyQCU"
  PYQCU_BUILD_BACKEND=dcu PYQCU_BUILD_JOBS=8 \
    pip install --no-index --no-build-isolation --no-deps \
      --no-cache-dir --force-reinstall .
  ```
  构建依赖（setuptools 84 / Cython 3.3.2 / numpy 2.2.6 / wheel 0.48）已在 base；
  `install.sh dcu` 只做 inplace 构建，安装到 site-packages 需用 `pip install .`。
- 构建可在 CPU 分区（`kshctest`）完成，不需要 DCU 设备；本轮 0.1.19 → 0.1.33（9:36）。
- 结果：`--json` 显示 kupl 与 cuda 后端均 `available=true`
  （`pyqcu/cuda/qcu.cpython-*.so` + 19.5 MB `libqcu.so`）。
- **运行时必须用 venv-torch 的 python**（DTK torch 2.1.0）：selftest 三层全部 PASS
  （torch 72 iter / kupl 17 iter / cuda Device 66a1，overall PASS）。base 的
  torch 2.6.0+cu124（NVIDIA 版）在 DCU 上调用 `torch.cuda` 会经 NVIDIA libcudart
  触发 DTK libcuda 桩 `cuGetProcAddress_v2` 段错误，勿用。

## 3. Slurm 作业模板与资源

SC 分区：

| 分区 | 资源 | 用途 |
|---|---|---|
| `kshdtest01` | `dcu:Hygon:4(S:0-3)`，199 节点 | DCU 计算与运行验证 |
| `kshctest` | 无 GRES，1760 空闲 CPU | 纯 CPU 编译/构建（pyqcu、日志处理） |

模板（显式资源）：

```bash
# DCU 运行验证
sbatch --partition=kshdtest01 --nodes=1 --ntasks=2 --cpus-per-task=2 \
  --gres=dcu:1 --time=00:15:00 -o data/tmp/<name>-%j.log <脚本>

# CPU 离线构建
sbatch --partition=kshctest --nodes=1 --ntasks=1 --cpus-per-task=8 \
  --time=00:40:00 -o data/tmp/<name>-%j.log <脚本>
```

作业脚本内先 `source ~/configure/env.sh && source ~/env.sh`，再运行 Python/编译。
经验：

- DCU 资源常被占满，作业按 `Priority` 排队，`StartTime` 可能为 Unknown 并反复后移；
  短作业耐心等待，构建类作业改投 `kshctest` 可立即运行。
- 作业日志与临时脚本放 `data/tmp/`（仓库 data 边界，不入库）。
- 计算节点无外网：作业内不要依赖 pip/conda 在线安装，使用本地源码或预下载包。
- `srun --mpi=list` 支持 `pmix_v3`/`pmi2`；PyQUDA 多进程用 `--mpi=pmix_v3`。
- `hipinfo` 在部分节点 Permission denied（非关键）；`rocminfo` 可确认 gfx906。

## 4. 验证矩阵

```bash
# 语法
bash -n lib/scnq-v20261214/env.sh
zsh -n  lib/scnq-v20261214/env.sh

# 干净环境 source（不依赖登录 profile）
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin bash -c \
  'source lib/scnq-v20261214/env.sh; echo $DTKROOT; python -c "import mpi4py.MPI"'
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin zsh -f -c \
  'source lib/scnq-v20261214/env.sh; echo $DTKROOT; python -c "import mpi4py.MPI"'

# 幂等（重复 source 后各前缀计数应为 1）
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin bash -c \
  'source lib/scnq-v20261214/env.sh >/dev/null 2>&1; source lib/scnq-v20261214/env.sh >/dev/null 2>&1;
   printf %s "$PATH" | tr : "\n" | grep -c "dtk-25.04.2/cuda/cuda/bin$"'

# 部署一致性（三处符号链接）
diff -q ~/.bashrc lib/scnq-v20261214/_bashrc
diff -q ~/.zshrc  lib/scnq-v20261214/_zshrc
diff -q ~/env.sh  lib/scnq-v20261214/env.sh

# PyQUDA
$HOME/quda-build/venv-torch/bin/python -c 'import torch; print(torch.__version__)'
$HOME/quda-build/venv-torch/bin/python -c 'import pyquda; print("ok")'

# PyQCU（venv python）
$HOME/quda-build/venv-torch/bin/python -m pyqcu --json
$HOME/quda-build/venv-torch/bin/python -m pyqcu --selftest
```

2026-12-14 实测：语法 0；干净 bash/zsh source 后 `DTKROOT=.../rocm/dtk-25.04.2`、
`CUDAARCHS=75`、git/nvcc 正确、mpi4py/pyquda 导入 OK；幂等计数 1；部署 diff 一致；
PyQCU selftest overall PASS。

## 5. 排错速查（症状 → 根因 → 修复）

| 症状 | 根因 | 修复 |
|---|---|---|
| `failed to load module zsh/zle`、`compinit: function definition file not found` | conda zsh 内嵌 ac9r 模块/functions 路径 | `conda install --force-reinstall --copy zsh` |
| `clc`/`clear` 报 `terminals database is inaccessible` | conda ncurses 的 libtinfo 内嵌 ac9r terminfo | `conda install --force-reinstall --copy ncurses` |
| `conda: Permission denied` | `bin/conda` shebang 指向 ac9r python | 批量 sed 重定位 `bin/`、`etc/` 文本脚本 |
| `No module named 'encodings'`（venv） | `pyvenv.cfg` 的 `home` 指向 ac9r | 改 `home=$HOME/miniforge3/bin` |
| `libibverbs: couldn't open config directory '/work/...'` | rdma-core 内嵌 ac9r 前缀 | `conda install --force-reinstall --copy rdma-core` |
| `curl: (77)` / `curl: (4)` | libcurl CA 路径 ac9r / 系统 curl 与 conda libcurl ABI 混搭 | 重装 libcurl/ca-certificates/openssl；用 conda curl 8.23.0 |
| `prterun-exec-failed` | OPAL_PREFIX 指向 HPC-X | env.sh 清理 OPAL_PREFIX |
| `No components ... pml framework` | HPC-X `OMPI_MCA_pml=ucx` 与 conda openmpi 5 不兼容 | 清理 `OMPI_MCA_pml/btl` |
| mpi4py/pyquda 段错误 | component_path 钉死 conda 目录（缺 pml 组件） | 不设置 component_path |
| `ImportError: libquda.so` | pyquda 扩展 RPATH 指向 ac9r quda-install | env.sh 前置 `$QUDA_PATH/lib` |
| pyqcu selftest 在 `cudaGetDeviceCount` 崩溃 | base torch 2.6.0+cu124 的 NVIDIA libcudart 与 DTK 桩冲突 | 用 venv-torch 的 DTK torch 2.1.0 运行 |
| `pip: No matching distribution`（计算节点） | 计算节点无外网 DNS | `--no-index --no-build-isolation --no-deps` + 本地源码 |
| 作业 PENDING `Priority`、StartTime Unknown | DCU 资源被占 | 等待或构建类作业改投 `kshctest` |

## 6. 已知限制与后续

- `/etc/profile.d/rocm-gcc-mpi-default.sh` 的 zsh parse error 需管理员处理（或用户级
  `no_global_rcs`，需确认）。
- 更深层 conda 二进制前缀可能残留（已抽查关键库无命中）；再出现按 §2.3 处理。
- `conda-meta` 旧 prefix 记录未改写；base 的 torch 2.6.0+cu124 与 DCU 无关。
- PyQCU 的 cuda 层依赖 DTK CUDA 兼容层；`srun` 下多进程 pyqcu 尚未单独实测。
