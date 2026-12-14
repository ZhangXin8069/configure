# AGENTS.md — kunshan-v20261214

昆山超算（SCNet 华东一区，登录横幅「超算互联网华东一区【昆山】」）宿主机环境配置
v2026-12-14（当前最新）。登录节点 `login01`–`login10`，用户 `sunpeng_1`，
DCU 分区 `kshdnormal`（`dcu:Hygon:4`，gfx906）。

本目录由 `../dcu-v20261027/` 的 DCU 模板派生，按本机实测与 `refer.md`
（`huzhch_p/env_pyquda.sh`、`C2_Pion` 示例）重配置；`setup.md` 记录完整经验、
根因、验证与排错。

| 文件 | Git | 说明 |
|---|---|---|
| `env.sh` | 入库 | 主配置：模块、DTK 25.04.4、CUDA 兼容层、QUDA/PyQUDA、PyQCU、DTK 切换函数 |
| `_bashrc` | 入库（目录内 `.gitignore` 放行） | 本机 `~/.bashrc` 快照（`bin/sh_init.sh` 标准模板，末尾 source `~/configure/env.sh`、`~/env.sh`） |
| `_zshrc` | 入库（目录内 `.gitignore` 放行） | 本机 `~/.zshrc` 快照；在模板基础上增加 fpath 兜底（见下） |
| `setup.md` | 入库 | 本次重配置的完整经验手册：zsh 补全排障、PyQUDA 环境、Slurm 模板、验证矩阵与排错速查 |
| `refer.md` | 入库 | 原始参考材料（huzhch_p 的 pyquda 环境脚本与 C2_Pion 示例路径） |
| `sleep.sh` | 入库 | 四卡独占节点休眠探针（已补 `--time=00:10:00`） |
| `1dcu_sleep.sh` | 入库 | 单卡休眠探针（已修正 `--gres=dcu:1`、`--time=00:10:00`） |

根 `.gitignore` 默认忽略一切；本目录 `.gitignore` 用 `!_bashrc`、`!_zshrc`
放行两个无扩展名点文件（与 `../scnq-v20261214/` 同一策略）。

## 部署（2026-12-14 实测）

`~/.bashrc`、`~/.zshrc`、`~/env.sh` 均为指向本目录文件的符号链接：

```text
~/.bashrc -> ~/configure/lib/kunshan-v20261214/_bashrc
~/.zshrc  -> ~/configure/lib/kunshan-v20261214/_zshrc
~/env.sh  -> ~/configure/lib/kunshan-v20261214/env.sh
```

因此修改本目录文件即改变本机生效配置。`~/configure/env.sh`（仓库公共入口）先被
`.zshrc`/`.bashrc` 的 `@ENV@` 段 source，再 source `~/env.sh`。

## env.sh

### 模块

- `module` 是 shell 函数：登录 bash 由 `/etc/profile.d/modules.sh` 定义，zsh 不继承；
  本文件在缺失时 `. /etc/profile.d/modules.sh` 兜底（其用 `ps` 探测 shell，zsh 下
  加载 `/usr/share/Modules/init/zsh`，实测可用）。
- 模块根 `/public/software/modules`；`MODULEPATH` 缺少时 `module use` 补齐（幂等）。
- 本机 `purge`/`unload` 不可靠，统一 `unset LOADEDMODULES _LMFILES_` 后重新加载：
  `apps/git/2.30.2`、`compiler/cmake/3.25.0`、`compiler/devtoolset/7.3.1`、
  `mpi/hpcx/2.11.0/gcc-7.3.1`、`compiler/gcc/13.3.0`、`compiler/dtk/25.04.4`。
- `module` 命令后不能接管道（管道会在子 shell 执行并丢失环境）。

### DTK 与 CUDA 兼容层

- 默认 `DTK_VERSION=25.04.4`（可覆盖）。该版本同时提供 `libhipblas`/`librocblas`
  的 `.so.0` 与 `.so.2`/`.so.4`：DTK torch 2.1.0 需要 `.so.0`，按 25.04.4 构建的
  QUDA 需要 `.so.2`/`.so.4`（2026-12-14 实测 `lib/` 下两套齐全）。
- 不执行 `$ROCM_PATH/cuda/env.sh`：上游脚本用 `BASH_SOURCE` 计算路径，zsh 下
  `BASH_SOURCE` 为空，结果依赖当前工作目录（旧模板必须先 `pushd` 才能工作）。
  `env.sh` 按 `cuda/cuda/env.sh` 语义内联设置 `CUDA_PATH`/`CUDA_HOME`/
  `CUDA_BIN_PATH`/`PATH`/`LD_LIBRARY_PATH`/`LIBRARY_PATH`/`C_INCLUDE_PATH`/
  `CPLUS_INCLUDE_PATH`，每项存在性判断与前缀去重，`CUDAARCHS=75`。

### QUDA / PyQUDA

- `QUDA_PATH=/public/home/jiangxy_1/Build-USQCD-SciDAC/scidac/install/quda-mpi-gfx906`
  （jiangxy_1 于 2026-04-01 构建）。`libquda.so` 的 RUNPATH 含
  `/public/software/compiler/rocm/dtk-25.04.4/{lib,hip/lib}` 与 HPC-X
  `gcc-7.3.1` 的 MPI 库，因此运行期默认 DTK 25.04.4、MPI 用 gcc 变体。
- `PYQUDA_VENV=/public/home/huzhch_p/.39Pyquda`（python 3.9.18，PyQUDA 0.10.51 +
  `pyquda_utils` 0.10.51.post26 + cupy 12.3.0 + mpi4py 4.1.1）。其
  `quda.cpython-39` 扩展 RPATH 指向上述 jiangxy QUDA 安装。
- **tuning 缓存（生产配置）**：`QUDA_RESOURCE_PATH=$HOME/quda-build/quda-resource/quda-mpi-gfx906`
  与 `QUDA_ENABLE_TUNING=1` 已默认导出，首次运行调优并写盘、后续复用；
  PyQUDA 的 `init(resource_path=...)` 映射到同一环境变量，脚本无需再传。
  实测（作业 131286365）：首轮写入 41 组参数（Wilson invert 31.2 s），次轮
  `Loaded 41 sets` 复用（17.8 s，约 43% 提速）。
- `env.sh` 默认激活该 venv（`PYQUDA_AUTO_ACTIVATE=0` 可关闭），并提供：
  - `pyquda_use_dtk [ver]`：切换 DTK（清空模块状态重载并前置库路径）；
  - `pyquda_activate`：从其他 venv 切回 PyQUDA；
  - `pyquda_use_torch`：切到 jiangxy_1 的 python3.8 + DTK torch 2.1.0（不含 pyquda）；
  - `pyquda_info`：打印 PyQUDA/cupy/mpi4py 版本（导入级验证，不需要 DCU）。
- **跨版本 PYTHONPATH 清理**：历史配置把 jiangxy_1 的 python3.8 site-packages 注入
  `PYTHONPATH`，python3.9 会加载 cp38 的 numpy，报
  `No module named 'numpy.core._multiarray_umath'`。`env.sh` 主动移除该条目与
  `$HOME/.local/lib/python3.8/site-packages`，不再做跨版本注入。
- **libgfortran.so.4**：cupy 12.3.0（ROCm wheel）需要 `libgfortran.so.4`，系统只有
  `.so.3`/`.so.5`。用最小符号链接前缀 `$HOME/quda-build/deps/lib` 指向
  `anaconda3/2021.05/lib/libgfortran.so.4`，避免把整个 anaconda lib 前置而遮蔽
  系统 libstdc++/libcurl（与 scnq 的 `curl: (4)` ABI 教训同类）。

### PyQCU

保留对 `$HOME/PyQCU/env.sh` 的 source（设置 `PYQCU_ROOT`/`PYTHONPATH` 与 QCU 库路径）。
其扩展按 python3.8 构建，与默认 python3.9（PyQUDA venv）不兼容；需要 PyQCU 时用
`pyquda_use_torch` 切到 3.8 环境或显式 3.8 解释器。

## _zshrc：fpath 兜底（2026-12-14 修复）

症状（login07 实测）：

```text
_cd:51: _directory_stack: function definition file not found
_main_complete:173: _ignored: function definition file not found
```

根因：`_directory_stack`、`_ignored` 是 zsh 标准补全库中的惰性 autoload 函数；
`_cd`/`_main_complete` 已加载进内存，但其依赖函数在调用时才按**当前** `fpath`
查找。旧会话中 fpath 被改写（或会话早于配置修复）后，系统函数目录不在 fpath，
即报「找不到定义文件」。2026-12-14 实测 login07/login09/login10 的
`/usr/share/zsh/5.0.2/functions/_directory_stack`、`_ignored` 均存在（903 个函数），
干净会话的 `fpath` 含 `/usr/share/zsh/5.0.2/functions`，Tab 补全正常。

修复：`_zshrc` 在 `source "$ZSH/oh-my-zsh.sh"`（compinit）之前幂等补齐
`/usr/share/zsh/$ZSH_VERSION/functions` 与 `/usr/share/zsh/site-functions`。
已加载的旧会话执行 `exec zsh` 或 `source ~/.zshrc` 即可恢复。

### 多进程与 P2P（2026-12-14 实测）

作业 131287802（1 节点 2 DCU，`mpirun -n 2 --oversubscribe`，grid `[2,1,1,1]`）：
rank 0/1 分别使用 GPU0/GPU1，QUDA 日志确认双向 P2P（`Peer-to-peer enabled ...
dir=0/1`），两 rank 恒等 gauge Wilson invert 均成功（41.6 s），`MPIRUN_RC=0`。

真实算例（作业 131288067，2 DCU）：`Inform_clover_U(-1)` = L12x32 真实 gauge
（31 MB）按子格 MPI 读取（每 rank 6×12×12×32），生产 clover 作用量
（`mq=-0.2770`、`coeff=vI0^-3`）分布式 invert 18.9 s，`MPIRUN_RC=0`；
启动时从 tuning 缓存载入 91 组参数。完整细节见 `setup.md` §5.2。

## Slurm（kshdnormal / kshcnormal）

| 分区 | 资源 | 用途 |
|---|---|---|
| `kshdnormal` | `dcu:Hygon:4(S:0-3)`，32 CPU，126500 MB，960 节点 | DCU 计算与运行验证 |
| `kshcnormal` | 无 GRES，32 CPU，126500 MB，4097 节点 | 纯 CPU 编译/构建 |
| `kshcnormal02` | 无 GRES，200 节点 | CPU 备用 |

`sleep.sh`（4 卡独占）与 `1dcu_sleep.sh`（单卡）是资源探测模板，均已显式声明
partition/time/nodes/CPU/DCU/output。作业内先 `source ~/env.sh` 再运行 Python/编译。

## 验证

```bash
bash -n lib/kunshan-v20261214/env.sh
zsh  -n lib/kunshan-v20261214/env.sh
zsh  -n lib/kunshan-v20261214/_zshrc
git check-ignore -v lib/kunshan-v20261214/_bashrc lib/kunshan-v20261214/_zshrc

# 干净环境 source（bash / zsh 各一次）
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin bash -lc \
  'source lib/kunshan-v20261214/env.sh; echo $ROCM_PATH; command -v python'
env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin zsh -f -c \
  'source lib/kunshan-v20261214/env.sh; echo $ROCM_PATH; command -v python'

# PyQUDA 导入（登录节点即可）
python -c 'import pyquda, pyquda_utils, cupy, mpi4py; print(pyquda.__version__)'
pyquda_info

# 幂等：重复 source 后各前缀计数应为 1
# Tab 补全：cd kunshan-v<TAB> 应补全且无 function definition 报错
```

2026-12-14 实测：`bash -n`/`zsh -n` 均 0；干净 bash/zsh source 后
`ROCM_PATH=/public/software/compiler/rocm/dtk-25.04.4`、`QUDA_PATH` 正确、
`python` = `.39Pyquda/bin/python`；`pyquda 0.10.51` / `pyquda_utils 0.10.51.post26` /
`cupy 12.3.0` / `mpi4py 4.1.1` 导入 OK；重复 source 后 PATH/LD_LIBRARY_PATH 各
计数 1，PYTHONPATH 无 cp38 条目；login07/login10 的 `cd kunshan-v<TAB>` 均补全
`kunshan-v20261214/` 且无补全报错。

DCU 冒烟（作业 131284860，`kshdnormal`，节点 `b13r2n08`，1 卡）：
`pyquda.init(grid_size=[1,1,1,1], backend='cupy', backend_target='hip')` 成功，
`init OK 35.7s`（QUDA init 9.16 s），`PY_RC=0`。

tuning 闭环（作业 131286365，`kshdnormal`，节点 `b13r1n15`）：首轮写入 41 组
tuned 参数到 `tunecache.tsv`（Wilson invert 31.2 s），次轮 `Loaded 41 sets`
复用（17.8 s）。即生产作业首次运行完成调优，后续共享该目录的作业直接复用。

## 已知环境陷阱

### `/etc/profile.d/rocm-gcc-mpi-default.sh` 的 zsh parse error

非登录交互 zsh 启动时打印：

```text
/etc/profile.d/rocm-gcc-mpi-default.sh:5: parse error near `|'
```

该文件 root 所有，第 5 行为 bash 正则语法（`[[ "$USER" =~ root|ksadmin ]]`），
`/etc/zshrc` 在非登录交互 shell 中 source `profile.d` 时无法解析。`env.sh` 的模块
初始化不依赖它，功能无影响；消除需管理员修改，或用户级在 `~/.zshenv` 设
`setopt no_global_rcs`（会跳过全部全局 rc，改 shell 启动文件前需用户确认）。

### 登录节点告警

- `get hyhal driver version error!`：登录节点无 DCU，libhyhal 探测失败，属正常。
- UCX `network devices 'mlx5_*' are not available`：登录节点无 IB 设备，
  HPC-X UCX 回退 TCP；计算节点按实际网络设备解析。

### PyQUDA 示例的自身缺陷

`C2_Pion/main_pion_C2.py` 在 `pyquda_utils/source.py:48` 对 `t_srce` 列表使用
`<=`，报 `TypeError: '<=' not supported between instances of 'int' and 'list'`；
这是示例参数类型问题，与环境和配置无关。

## 已知限制与后续

- PyQUDA 解释器复用 `huzhch_p` 的只读 venv：对方重建/删除即失效；长期方案是
  按 `env.sh` 末尾记录自建 `~/.venv-pyquda`（`pyvenv.sh` 配方）。
- `pyquda.init()` 已在 `kshdnormal` 计算节点实测通过（作业 131284860）；
  多进程 `mpirun -n N`、P2P 与真实算例仍需按项目单独实测。
- PyQCU（python3.8）与 PyQUDA venv（python3.9）不能共用同一解释器，按需切换。
