# setup.md — kunshan-v20261214 环境重配置经验手册

适用机器：昆山超算（SCNet 华东一区，登录横幅「超算互联网华东一区【昆山】」）
登录节点 `login01`–`login10`，用户 `sunpeng_1`，DCU 分区 `kshdnormal`
（`dcu:Hygon:4`，gfx906）。
时间：2026-12-14。
定位：本目录 `env.sh` 是生效配置；本文件记录从 `../dcu-v20261027/` 模板到本机可用
环境的**全部经验**（差异、根因、修复命令、验证与排错），并覆盖两起本机问题：

1. zsh Tab 补全报 `_directory_stack` / `_ignored` 找不到定义文件；
2. PyQUDA 环境配置（QUDA、解释器、cupy 的运行库依赖）。

> 本机部署是符号链接：`~/.bashrc`、`~/.zshrc`、`~/env.sh` 均指向本目录文件，
> 修改本目录即改变本机生效配置。改动后用文末「验证矩阵」回归。

## 1. 环境差异（昆山 vs dcu-v20261027 模板）

| 项 | dcu-v20261027（模板） | 昆山（本目录） |
|---|---|---|
| 模块根 | `/public/software/modules`（同） | `/public/software/modules` |
| DTK | `compiler/dtk/23.10` | `compiler/dtk/25.04.4`（QUDA 构建版本） |
| QUDA | `$HOME/quda-build` 假设 | `/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906` |
| Python | `jiangxy_1/.venv`（python3.8，无 pyquda） | `huzhch_p/.39Pyquda`（python3.9，PyQUDA 0.10.51） |
| CUDA 兼容层 | 先 `pushd $ROCM_PATH/cuda` 再 `source ./env.sh` | 内联赋值，不依赖 cwd/BASH_SOURCE |
| PyQCU | source `$HOME/PyQCU/env.sh` | 保留（python3.8 专用，与 py3.9 分离） |
| 分区 | `kshdnormal` / `kshcnormal` | 同（`kshdnormal` 960 节点，`kshcnormal` 4097 节点） |

本机可用的 DTK 模块（`module avail compiler/dtk`）：
`21.04`…`23.10`、`24.04.x`、`25.04`/`25.04.01`/`25.04.1`/`25.04.2`/`25.04.4`、`26.04`/`26.10`。

**为什么默认 25.04.4**：`libquda.so` 的 RUNPATH 钉住
`/public/software/compiler/rocm/dtk-25.04.4/{lib,hip/lib}`，且它同时依赖
`libhipblas.so.2`/`librocblas.so.4`（旧 DTK 没有）；而 25.04.4 又同时提供
torch 需要的 `libhipblas.so.0`/`librocblas.so.0`（2026-12-14 实测 `lib/` 下两套齐全），
因此 torch 与 PyQUDA 可共存。

## 2. zsh Tab 补全报错（已修复）

### 2.1 症状

```text
➜ /public/home/sunpeng_1/configure/lib git:(main) ✗ cd k
_cd:51: _directory_stack: function definition file not found

➜ /public/home/sunpeng_1/configure/lib git:(main) ✗ cd kunshan-v20261214/
_main_complete:173: _ignored: function definition file not found
_main_complete:173: _ignored: function definition file not found
```

### 2.2 诊断过程与证据（2026-12-14）

1. 本机 `zsh 5.0.2`（`/usr/bin/zsh`），函数库为 RHEL7 扁平布局：
   `/usr/share/zsh/5.0.2/functions/`。
2. 两个函数文件**都存在且可读**：

   ```text
   -rw-r--r-- 1 root root 1418 Apr  7  2020 /usr/share/zsh/5.0.2/functions/_directory_stack
   -rw-r--r-- 1 root root 1647 Apr  7  2020 /usr/share/zsh/5.0.2/functions/_ignored
   ```

   `login07`、`login09`、`login10` 三个节点均各 903 个函数文件，内容一致
   （排除节点镜像差异）。
3. 干净会话的 `fpath` 末尾包含 `/usr/share/zsh/5.0.2/functions`；
   `autoload -Uz _directory_stack; _directory_stack` 不报「找不到定义文件」。
4. 旧 `compdump`（`~/.zcompdump-login07-5.0.2`，2026-10-13）中 `_comps` 映射
   `'popd' '_directory_stack'` 正常；`#omz fpath:` 行与当前 fpath 一致。
5. 真实 Tab 复现（伪终端）：在 `login07`/`login10` 的**新会话**中
   `cd kunshan-v<TAB>` 正常补全为 `kunshan-v20261214/`，无报错。

### 2.3 根因

`_directory_stack`、`_ignored` 是 zsh 标准补全库中的**惰性 autoload** 函数：
`_cd`/`_main_complete` 本身已加载进内存，但其依赖函数在**调用时**才按当前 `fpath`
查找。旧会话中 `fpath` 被改写（或会话启动早于配置修复、源于另一套启动文件）后，
系统函数目录不在 fpath，于是调用时报「function definition file not found」。
新会话的 fpath 完整，故不能再现——不是系统缺文件，也不是节点差异。

### 2.4 修复

`_zshrc` 在 `source "$ZSH/oh-my-zsh.sh"`（compinit）之前幂等补齐系统函数目录：

```zsh
for _zsh_fn_dir in "/usr/share/zsh/$ZSH_VERSION/functions" /usr/share/zsh/site-functions; do
  [[ -d $_zsh_fn_dir ]] || continue
  (( ${fpath[(Ie)$_zsh_fn_dir]} )) || fpath+=($_zsh_fn_dir)
done
unset _zsh_fn_dir
```

已加载的旧会话执行 `exec zsh` 或 `source ~/.zshrc` 即可恢复（后者会重新执行本段）。
无需删除 `~/.zcompdump-*`；oh-my-zsh 的 `#omz fpath:` 校验会在 fpath 变化时自动重建缓存。

### 2.5 仍在的系统告警（非本配置问题）

非登录交互 zsh 启动打印：

```text
/etc/profile.d/rocm-gcc-mpi-default.sh:5: parse error near `|'
```

该文件 root 所有，第 5 行是 bash 正则语法（`[[ "$USER" =~ root|ksadmin ]]`），
`/etc/zshrc` 在非登录交互 shell 中 source `profile.d` 时无法解析。`env.sh` 的模块
初始化不依赖它，功能无影响；消除需管理员修改，或用户级在 `~/.zshenv` 设
`setopt no_global_rcs`（会跳过全部全局 rc，改 shell 启动文件前需用户确认）。

## 3. PyQUDA 配置（已修复 import 级，DCU init 见 §7）

### 3.1 问题与发现过程

模板 `env.sh` 激活 `jiangxy_1/.venv` 并把其 `site-packages` 注入 `PYTHONPATH`，
但该 venv 是 **python3.8 + DTK torch 2.1.0**，**没有 pyquda**：

```text
$ /public/home/jiangxy_1/.venv/bin/python -c 'import pyquda'
ModuleNotFoundError: No module named 'pyquda'
```

`refer.md` 指向 `huzhch_p/env_pyquda.sh` 与 `C2_Pion/main_pion_C2.py`。实际可用环境：

| 路径 | 内容 | 用途 |
|---|---|---|
| `/public/home/huzhch_p/.39Pyquda` | python 3.9.18；PyQUDA 0.10.51、pyquda_utils 0.10.51.post26、cupy 12.3.0、mpi4py 4.1.1、numpy 1.26.4、opt_einsum 3.4.0 | **本配置默认**（只读复用） |
| `/public/home/huzhch_p/.local/lib/python3.10/site-packages` | PyQUDA 0.6.34（cp310） | 另一套旧环境，不使用 |
| `/public/home/jiangxy_1/.venv` | python 3.8、torch 2.1.0+dtk2310、cupy 12.3.0、mpi4py 4.1.1 | torch 任务；无 pyquda |

`.39Pyquda` 的 `quda.cpython-39-x86_64-linux-gnu.so` RPATH 为：

```text
/opt/rh/devtoolset-7/root/usr/lib64
/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906/lib
```

即它正是针对 jiangxy 的 QUDA 安装构建的，二者配套。

### 3.2 正确配方（env.sh 已固化）

```bash
# 1) 模块（顺序敏感，先清空加载状态）
unset LOADEDMODULES _LMFILES_
module load apps/git/2.30.2 compiler/cmake/3.25.0 compiler/devtoolset/7.3.1 \
  mpi/hpcx/2.11.0/gcc-7.3.1 compiler/gcc/13.3.0 compiler/dtk/25.04.4
# 2) QUDA
export QUDA_PATH=/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906
# 3) cupy 的 libgfortran.so.4（最小符号链接前缀）
#    mkdir -p ~/quda-build/deps/lib
#    ln -sf /public/software/apps/anaconda3/2021.05/lib/libgfortran.so.4 \
#           ~/quda-build/deps/lib/libgfortran.so.4
export LD_LIBRARY_PATH=$QUDA_PATH/lib:$HOME/quda-build/deps/lib:$LD_LIBRARY_PATH
# 4) 解释器
source /public/home/huzhch_p/.39Pyquda/bin/activate
# 5) 验证
python -c 'import pyquda, pyquda_utils, cupy, mpi4py; print(pyquda.__version__)'
```

实测输出（登录节点，2026-12-14）：

```text
pyquda 0.10.51 | pyquda_utils 0.10.51.post26 | cupy 12.3.0 | mpi4py 4.1.1
```

### 3.3 根因一：跨版本 PYTHONPATH 污染

模板把 `/public/home/jiangxy_1/.venv/lib/python3.8/site-packages` 放进 `PYTHONPATH`。
用 python3.9 运行时，它会先加载 **cp38 的 numpy**，报：

```text
Original error: No module named 'numpy.core._multiarray_umath'
```

（表面还可能表现为 `libgfortran.so.4` 缺失，实为 ABI 版本错配。）
修复：`env.sh` 用 `_remove_path_entry` 主动删除
`jiangxy_1/.venv/.../python3.8/site-packages` 与
`$HOME/.local/lib/python3.8/site-packages` 两个条目，不再做跨版本注入。

### 3.4 根因二：cupy 需要 libgfortran.so.4

系统只有 `libgfortran.so.3`（RHEL7）与 `.so.5`（gcc 13.3.0），而 cupy 12.3.0
（ROCm wheel）的扩展需要 `.so.4`。可用来源：`anaconda3/2021.05/lib`。
**不要**把整个 anaconda lib 目录前置——它会遮蔽系统 `libstdc++`/`libcurl` 等
（scnq 节点曾因此出现 `curl: (4)` ABI 混搭）。本配置只建最小符号链接：

```bash
mkdir -p ~/quda-build/deps/lib
ln -sf /public/software/apps/anaconda3/2021.05/lib/libgfortran.so.4 \
       ~/quda-build/deps/lib/libgfortran.so.4
```

`libgfortran.so.4` 的 `libquadmath.so.0`/`libgcc_s.so.1` 由 gcc 13.3.0 模块提供，
已实测可解析。

### 3.5 根因三：DTK 版本不匹配

模板加载 `dtk/23.10`；`libquda.so` 需要 25.04.4 的 `libhipblas.so.2`、
`librocblas.so.4`。虽然 RUNPATH 能兜底找到绝对路径，但会与 23.10 的
hiprand/rocfft/rocsolver 混搭，风险高。统一改用 `dtk/25.04.4` 后
`ldd libquda.so` 全部解析成功；jiangxy 的 torch 2.1.0 在 25.04.4 下也能
`import torch`（仅登录节点打印 `get hyhal driver version error!`）。

### 3.6 MPI

- QUDA 链接 HPC-X `gcc-7.3.1` 变体的 `libmpi.so.40`（RUNPATH 指向
  `/opt/hpc/software/mpi/hpcx/v2.11.0/gcc-7.3.1/lib`）；本配置加载同变体模块，
  不加载 huzhch 脚本里的 `intel-2017.5.239` 变体，避免 MPI ABI 混搭。
- `pyquda`/`mpi4py` 通过 `ctypes`/`dlopen` 找 `libmpi.so.40`，依赖
  `LD_LIBRARY_PATH`；模块已注入，实测 `ctypes.CDLL("libmpi.so.40")` 成功。
- 登录节点出现 UCX 告警（`mlx5_*` 不可用，回退 TCP）属正常。

### 3.7 示例脚本自身缺陷（与配置无关）

`/public/home/huzhch_p/test/C2_Pion/main_pion_C2.py` 运行到

```text
pyquda_utils/source.py:48, in wall
    if gt * Lt <= t < (gt + 1) * Lt:
TypeError: '<=' not supported between instances of 'int' and 'list'
```

是示例把 `t_srce` 传成 list 的类型问题；环境导入、QUDA 初始化并不受影响。

另：`.39Pyquda` 的 PyQUDA 0.10.51 **不在顶层导出 `LatticeInfo`**，脚本需写
`from pyquda.field import LatticeInfo, LatticeGauge`（示例的 `pyquda.LatticeInfo`
写法依赖其 EasyDistillation/lattice 兼容层，直接移植时会报
`AttributeError: module 'pyquda' has no attribute 'LatticeInfo'`）。

## 4. env.sh 分节说明

- **模块**：`. /etc/profile.d/modules.sh` 兜底 + `MODULEPATH` 补齐 +
  `unset LOADEDMODULES _LMFILES_` 后按序 load（本机 purge/unload 不可靠）。
- **DTK/CUDA 兼容层**：`DTK_VERSION=25.04.4`；不 source 上游 `cuda/env.sh`
  （依赖 `BASH_SOURCE`，zsh 下依赖 cwd），按 `cuda/cuda/env.sh` 语义内联并去重。
- **编译变量**：`CC/CXX/HIPCXX`、`CUPY_INSTALL_USE_HIP`、`gfx906`、
  HDF5 环境（`/public/software/mathlib/hdf5/1.12.2/gnu_fortran_parallel` 实测存在）。
- **QUDA/PyQUDA**：`QUDA_PATH`、`PYQUDA_VENV`、`PYQUDA_DEPS`；默认激活 venv
  （`PYQUDA_AUTO_ACTIVATE=0` 可关闭）。
- **函数**：`pyquda_use_dtk`、`pyquda_activate`、`pyquda_use_torch`、`pyquda_info`。
- **PyQCU**：保留 `$HOME/PyQCU/env.sh` 的 source（python3.8 专用）。
- **安装记录**：文件末尾 `: <<'EOF'` 块，source 不执行。

## 5. Slurm 分区与作业模板

| 分区 | 资源 | 用途 |
|---|---|---|
| `kshdnormal` | `dcu:Hygon:4(S:0-3)`，32 CPU，126500 MB，960 节点 | DCU 计算与运行验证 |
| `kshcnormal` | 无 GRES，32 CPU，126500 MB，4097 节点 | 纯 CPU 编译/构建 |
| `kshcnormal02` | 无 GRES，200 节点 | CPU 备用 |

模板（显式资源）：

```bash
# DCU 冒烟 / 运行验证
sbatch --partition=kshdnormal --nodes=1 --ntasks=1 --cpus-per-task=4 \
  --gres=dcu:1 --time=00:10:00 \
  -o data/tmp/pyquda-smoke-%j.log -e data/tmp/pyquda-smoke-%j.err <脚本>

# 纯 CPU 编译/构建
sbatch --partition=kshcnormal --nodes=1 --ntasks=1 --cpus-per-task=8 \
  --time=00:40:00 -o data/tmp/<name>-%j.log <脚本>
```

作业脚本内先 `source ~/env.sh`，再运行 Python/编译。经验：

- DCU 资源按 `Priority` 排队，短作业耐心等待；构建类作业改投 `kshcnormal` 可立即运行。
- 作业日志与临时脚本放 `data/tmp/`（仓库 `data/` 边界，不入库）。
- `srun --mpi=list` 与 `mpirun` 均可用；PyQUDA 多进程用 `mpirun -n <N>`（HPC-X）。
- 登录节点只做 import 级验证；`pyquda.init()` / `torch.cuda` 必须在计算节点运行。

### 5.1 多进程与 P2P（2026-12-14 实测）

作业 131287802（`kshdnormal`，1 节点 2 DCU，`mpirun -n 2 --oversubscribe`）：
grid `[2,1,1,1]`，rank 0→GPU0、rank 1→GPU1；QUDA 日志确认双向 P2P：

```text
Enabling peer-to-peer copy engine and direct load/store access
Peer-to-peer enabled for rank 0 (gpu=0) with neighbor 1 (gpu=1) dir=0, dim=0
Peer-to-peer enabled for rank 1 (gpu=1) with neighbor 0 (gpu=0) dir=0, dim=0
Peer-to-peer enabled for rank 1 (gpu=1) with neighbor 0 (gpu=0) dir=1, dim=0
Peer-to-peer enabled for rank 0 (gpu=0) with neighbor 1 (gpu=1) dir=1, dim=0
```

两 rank 的恒等 gauge Wilson invert 均成功（各 41.6 s），`MPIRUN_RC=0`。
作业脚本模板：`data/tmp/pyquda-mpi.sh`（作业区临时文件，不入库）。

### 5.2 真实算例（生产 clover 作用量，2026-12-14 实测）

作业 131288067（`kshdnormal`，1 节点 2 DCU，`mpirun -n 2 --oversubscribe`，
grid `[2,1,1,1]`）：

- ensemble：`Inform_clover_U(-1)` = `beta6.20_mu-0.2770_ms-0.2400_L12x32`，
  12³×32；gauge 文件 `.../cfg_10000.lime`（31 MB）。
- `pyquda_utils.io.readQIOGauge` 按子格 MPI 读取（每 rank 6×12×12×32），
  SciDAC checksum 用全局坐标核算，两 rank 均通过。
- 生产 clover Dirac：`mq=-0.2770`、`tol=1e-7`、`maxiter=1000`、`xi_0=nu=1`、
  `coeff_r=coeff_t=vI0^-3`（`vI0=0.951479`）；12³ 下 multigrid 的示例块
  `[[4,6,2,6],[6,4,6,3]]` 不能整除，故 `multigrid=None`。
- 结果：两 rank gauge load 11.0 s，clover invert 18.9 s，`MPIRUN_RC=0`；
  P2P 双向启用；启动时从 tuning 缓存 **Loaded 91 sets**（跨作业复用）。

说明：示例原配置 `ens=1` 为 24³×72 + multigrid；本测用最小 ensemble `-1`
验证“真实 gauge I/O → 生产 clover 作用量 → 分布式 invert”全链路，
未跑完整 contraction（示例 `t_srce` 类型 bug 见 §3.7）。

## 6. 验证矩阵

```bash
# 语法
bash -n lib/kunshan-v20261214/env.sh
zsh  -n lib/kunshan-v20261214/env.sh
zsh  -n lib/kunshan-v20261214/_zshrc
bash -n lib/kunshan-v20261214/sleep.sh lib/kunshan-v20261214/1dcu_sleep.sh

# 干净环境 source（不依赖登录 profile）
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin bash -lc \
  'source lib/kunshan-v20261214/env.sh; echo $ROCM_PATH; command -v python'
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin zsh -f -c \
  'source lib/kunshan-v20261214/env.sh; echo $ROCM_PATH; command -v python'

# 幂等：重复 source 后 PATH/LD_LIBRARY_PATH 各前缀计数应为 1，PYTHONPATH 无 cp38
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin bash -lc \
  'source lib/kunshan-v20261214/env.sh >/dev/null 2>&1; \
   source lib/kunshan-v20261214/env.sh >/dev/null 2>&1; \
   printf %s "$PATH" | tr : "\n" | grep -c "dtk-25.04.4/cuda/cuda/bin$"'

# PyQUDA 导入（登录节点）
python -c 'import pyquda, pyquda_utils, cupy, mpi4py; print(pyquda.__version__)'

# zsh 补全（真实 Tab）：cd kunshan-v<TAB> 应补全且无报错
```

2026-12-14 实测：

| 项 | 结果 |
|---|---|
| `bash -n` / `zsh -n` / `zsh -n _zshrc` / Slurm 脚本 | 全部 0 |
| 干净 bash source | `ROCM_PATH=.../dtk-25.04.4`、`CUDA_PATH=.../cuda/cuda`、`python=.39Pyquda/bin/python`，pyquda 导入 OK |
| 干净 zsh source | 同上，pyquda 导入 OK |
| 幂等（两次 source） | cuda bin、QUDA lib、deps lib 计数均为 1；PYTHONPATH cp38 条目 0 |
| zsh Tab 补全（login07/login10 伪终端实测） | `cd kunshan-v<TAB>` → `kunshan-v20261214/`；无 `function definition file not found` |
| DCU 冒烟作业（`kshdnormal`，1 卡，作业 131284860） | COMPLETED，exit 0，47 s；`pyquda.init` OK（wall 35.7 s，QUDA init 9.16 s），`PY_RC=0` |
| tuning 缓存作业（1 卡，作业 131286365） | 首轮调优写入 41 组参数（31.2 s）；次轮 `Loaded 41 sets` 复用（17.8 s），`rc=0` |
| 多进程/P2P（2 卡，作业 131287802） | 2 rank，grid `[2,1,1,1]`，GPU0/GPU1，双向 P2P 启用，invert 41.6 s，`MPIRUN_RC=0` |
| 真实算例（2 卡，作业 131288067） | L12x32 真实 gauge（31 MB）按子格读取；生产 clover invert 18.9 s；载入 91 组 tuning；`MPIRUN_RC=0` |

DCU 冒烟作业脚本（`data/tmp/pyquda-smoke.sh`）：

```bash
source "$HOME/env.sh"
python - <<'PY'
import time, pyquda
t0 = time.time()
pyquda.init(grid_size=[1, 1, 1, 1], backend="cupy", backend_target="hip")
print("init OK %.1fs" % (time.time() - t0))
PY
```

实测（作业 131284860，节点 `b13r2n08`）：

```text
ROCM=/public/software/compiler/rocm/dtk-25.04.4
QUDA=/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906
PY=/public/home/huzhch_p/.39Pyquda/bin/python
pyquda 0.10.51
init OK 35.7s
initQuda Total time = 9.164 secs
PY_RC=0
```

**tuning 已按生产配置启用**：`env.sh` 设置

```bash
export QUDA_RESOURCE_PATH=${QUDA_RESOURCE_PATH:-$HOME/quda-build/quda-resource/quda-mpi-gfx906}
export QUDA_ENABLE_TUNING=${QUDA_ENABLE_TUNING:-1}
```

首次运行会对实际用到的 kernel 调优并写入该目录；后续运行直接复用（日志从
`All kernels will be re-tuned` 变为读取缓存/仅调新增 kernel）。PyQUDA 的
`init(resource_path=...)` 也映射到同一环境变量，用户脚本无需再传参。
目录由 `env.sh` 幂等创建，每用户独占；QUDA 以原子方式写 tuning 文件，同用户
并发作业共享同一目录是官方支持用法（首次并行运行可能重复调优）。

2026-12-14 先前未启用缓存时的冒烟结果仅出现 `QUDA_RESOURCE_PATH` 未设置告警，
本次已补上生产配置。**真实 kernel 缓存闭环实测**（作业 131286365，`kshdnormal`，
节点 `b13r1n15`，1 卡；恒等 gauge、`4^3×8`、Wilson invert）：

```text
# 首轮（无缓存）
WARNING: Cache file not found.  All kernels will be re-tuned
Saving 10 sets ... / Saving 41 sets of cached parameters to .../tunecache.tsv
[first] invert OK 31.2s

# 次轮（同一目录）
Loaded 41 sets of cached parameters from .../tunecache.tsv
[second] invert OK 17.8s
```

即首次运行调优并落盘 41 组参数，后续运行直接复用；同一 invert 31.2 s → 17.8 s
（约 43% 提速）。`tunecache.tsv` 约 13 KB。生产作业首次在该分区/设备上运行时
会做一次调优，之后共享同一 `QUDA_RESOURCE_PATH` 的作业均复用。

## 7. 排错速查（症状 → 根因 → 修复）

| 症状 | 根因 | 修复 |
|---|---|---|
| `_directory_stack/_ignored: function definition file not found` | 旧会话 fpath 被改写，惰性 autoload 找不到系统函数目录 | 已加 `_zshrc` fpath 兜底；旧会话 `exec zsh` 或 `source ~/.zshrc` |
| `ModuleNotFoundError: No module named 'pyquda'` | 用了 jiangxy 的 python3.8 venv（无 pyquda） | `source ~/env.sh` 激活 `.39Pyquda`，或 `pyquda_activate` |
| `No module named 'numpy.core._multiarray_umath'` | PYTHONPATH 注入 cp38 site-packages，被 py3.9 加载 | `env.sh` 已移除跨版本条目；检查 `PYTHONPATH` 无 `python3.8/site-packages` |
| `ImportError: libgfortran.so.4` | cupy 12.3.0 依赖该运行库，系统只有 .so.3/.so.5 | `~/quda-build/deps/lib` 符号链接到 anaconda 2021.05 |
| `ImportError: libquda.so: cannot open shared object file` | 未前置 QUDA lib / QUDA_PATH 错 | `env.sh` 已幂等前置 `$QUDA_PATH/lib` |
| `cannot load MPI library`（mpi4py） | 未加载 HPC-X 或 LD_LIBRARY_PATH 缺 libmpi | 按 env.sh 加载 `mpi/hpcx/2.11.0/gcc-7.3.1` |
| `get hyhal driver version error!` | 登录节点无 DCU | 正常；到 `kshdnormal` 计算节点运行 |
| UCX `network devices 'mlx5_*' are not available` | 登录节点无 IB | 正常；计算节点按实际网络解析 |
| `dtk-23.10` 下 libquda 混搭 | DTK 版本与 QUDA 构建不符 | 用 `dtk/25.04.4`（`DTK_VERSION` 可覆盖） |
| `/etc/profile.d/rocm-gcc-mpi-default.sh:5: parse error near '|'` | 系统脚本含 bash 正则，zsh 不解析 | 管理员修复；用户级 `no_global_rcs`（需确认）；功能无影响 |

## 8. 已知限制与后续

- PyQUDA 解释器复用 `huzhch_p` 的只读 venv，对方重建/删除即失效；长期方案是按
  `env.sh` 末尾记录自建 `~/.venv-pyquda`（`pyvenv.sh` 配方，需 QUDA_PATH）。
- `pyquda.init()`、2 rank `mpirun`/P2P 与真实 gauge（L12x32，生产 clover 作用量）
  已于 2026-12-14 实测通过；示例原配置的 24³×72 + multigrid、完整 contraction
  与多节点作业仍需按项目单独实测。
- PyQCU（python3.8）与 PyQUDA venv（python3.9）不能共用解释器；需要 PyQCU 时
  `pyquda_use_torch` 切到 3.8（或显式 3.8 python）。
- 计算节点若出现新的 UCX/IB 设备名告警，按 `UCX_NET_DEVICES` 调整，不改默认。
- `C2_Pion` 示例的 `t_srce` 类型问题属示例自身，使用前需修正调用参数。
