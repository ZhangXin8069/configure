# AGENTS.md — ac9r-v20261202

AC9R 宿主机环境配置 v2026-12-02（当前最新）。目录含 1 个入库文件和 2 个本地忽略文件：

| 文件 | Git | 说明 |
|---|---|---|
| `env.sh` | 入库 | 主配置：DTK 25.04.2 module、CUDA 变量、OpenSSL 1.1 兼容前缀、QUDA/PyQUDA、PyQCU、mamba 初始化 |
| `_bashrc` | 忽略（`.gitignore:8`） | 该机 `~/.bashrc` 的快照副本，系统最简版，**不含**环境入口 |
| `_zshrc` | 忽略（`.gitignore:8`） | 该机 `~/.zshrc` 的快照副本，与 `../_zshrc` 逐字一致 |

忽略原因：`.gitignore` 第 8 行的 `*`（第 1 节“默认忽略一切”）命中这两个无扩展名文件，且第 2 节
白名单只放行仓库自身的 `lib/_bashrc`、`lib/_zshrc`，所以它们只作为本机现场证据保留，不入库、
不参与部署。`git check-ignore -v` 可复核。

## env.sh

### DTK module 加载

本机 `/etc/profile.d/rocm-gcc-mpi-default.sh` 在登录时预置 `dtk/22.04.2`，且这套 Modules 实现的
`purge`/`unload` 不可靠（`LOADEDMODULES` 常残留），各 dtk 模块又互相 conflict。因此顺序固定为：

1. `module` 不存在时先 `. /etc/profile.d/modules.sh`；
2. `MODULEPATH` 缺少 `/public/software/modules/base` 时 `module use` 补齐；
3. **直接 `unset LOADEDMODULES _LMFILES_` 清空状态**，再 `module load`；
4. `: "${DTKROOT:?...}"` 强制断言加载成功，`DTKROOT` 与期望版本不符时告警但不中断。

`module` 是 bash 函数，命令后不能接管道——管道会让它在子 shell 里执行，环境变量全部丢失。

版本统一为 `25.04.2`（`DTK_VERSION` 可覆盖），原因是只有该版本同时提供 `libhipblas`/`librocblas`
的 `.so.0` 与 `.so.2` 两套 soname：torch 需要 `.so.0`，按 25.04.2 编译的 PyQUDA 扩展需要 `.so.2`/`.so.4`，
24.04.3 只有 `.so.0`，无法让二者共存于同一进程。

### CUDA 变量

`CUDAROOT=$DTKROOT/cuda`，并派生 `CUDA_PATH`、`CUDA_HOME`、`CUDA_BIN_PATH`、`PATH`、
`LD_LIBRARY_PATH`、`C_INCLUDE_PATH`、`CPLUS_INCLUDE_PATH`；`CUDAARCHS=52`。

### OpenSSL 1.1 前缀

DTK torch 2.1.0 wheel 链接 `libssl.so.1.1`，系统只有 `libssl.so.1.0.2k` 与 `libssl.so.3`，直接
`import torch` 报 `ImportError: libssl.so.1.1: cannot open shared object file`。用独立前缀
`OPENSSL11_PREFIX`（默认 `$HOME/quda-build/openssl11`，`mamba create -y -p ... "openssl=1.1"`）前置到
`LD_LIBRARY_PATH` 解决，不影响系统 openssl。缺失时打印修复命令但不中断。

### 安装命令留档（`:= <<'EOF'` 块）

heredoc 内的命令全部处于注释状态，仅作可复现记录，source 时不执行：

```text
git 身份与密钥 → clone configure → vim_init.sh / sh_init.sh -z
Miniforge3 安装 → 换清华 conda-forge 镜像 → mamba 装 zsh/gfortran/gxx/make/cmake/pkg-config/
  htop/btop/nvtop/netwatch/tree/nodejs/python=3.10.11/hdf5=2.2.0=mpi_openmpi*
pip: scipy cython seaborn opt_einsum sympy
mpi4py / h5py 源码编译（HDF5_MPI=ON、HDF5_DIR=$CONDA_PREFIX、--no-binary --no-cache-dir）
DTK torch 2.1.0 wheel 经本地软链接 --no-index 安装
```

该块以 `: <<'EOF'`（空命令 + heredoc）包裹，内容只作为 here-document 丢弃，source 时不会执行任何
安装命令；需要复现时手工复制其中的命令逐条执行。

### QUDA / PyQUDA

`QUDA_PATH`、`PYQUDA_VENV`、`PYCPARSER_FAKE_LIBC`、`PYQUDA_CSTUB` 四个变量；构建不在本文件执行，
必须在带 DCU 的计算节点用 `sbatch`（`build-quda.sh`、`build-pyquda-ext.sh`、`final-full.sh`）。

不用 `/public/software/apps/quda`（2020-11-20 产物）：其 `libquda.so` 依赖已被 DTK 24.04.3 移除的
`libhip_hcc.so.3`，且 `quda.h` 缺 `QudaFFTSymmType` 而 PyQUDA 的 `.pxd` 需要该类型。
PyQUDA 的 DCU 后端走 torch（`backend='torch', backend_target='hip'`），因为 CuPy 的 ROCm wheel 要求
`hip_4.3` 符号版本，DTK 不提供。

### 函数

| 函数 | 作用 |
|---|---|
| `quda_use_dtk [ver]` | 切到指定 DTK；先试 `module load`，`DTKROOT` 未变则清空 `LOADEDMODULES`/`_LMFILES_` 重载，再把 `lib/lib64/hip/lib` 前置到 `LD_LIBRARY_PATH` |
| `quda_activate_pyquda` | `quda_use_dtk` + 幂等前置 OpenSSL 1.1 + 导出 `QUDA_PATH`，打印解释器与 `init()` 用法 |
| `quda_install_pyqcu [backend]` | `PYQCU_BUILD_BACKEND`（默认 `kupl`）+ `MAKEFLAGS=-j2` 调 `pip install --no-cache-dir pyqcu` |

最后是 `mamba shell init` 生成块（`MAMBA_EXE`/`MAMBA_ROOT_PREFIX`/`shell hook`，失败回退 alias），
并以 `mamba activate base` 结尾。

## _bashrc（本机快照，不入库）

与 `../_bashrc` 完全不同，是**系统默认最简版**，全文仅 3 个块：

1. `[ -f /etc/bashrc ] && . /etc/bashrc`——引入系统全局定义；
2. 注释掉的 `SYSTEMD_PAGER` 示例；
3. `[ -f "$HOME/.vscode-server/sysroot.sh" ] && . "$HOME/.vscode-server/sysroot.sh"`——按存在性加载
   VS Code Server 的 sysroot 兼容脚本。

**关键点：它不 source `~/configure/env.sh`、`~/env-key.sh`、`~/env.sh`**，也没有历史、补全、PS1、
`ex`/`colors` 等函数。也就是说在该机上直接 `bash` 登录时，仓库的 alias/函数/PATH 不会自动生效，
必须依赖 zsh 入口或在会话内手工 source。这是与仓库 `lib/_bashrc` 部署版本的实质性差异，不能把
`sh_init.sh -b` 的产物与这份快照混为一谈。

`sysroot.sh` 由 `lib/_snsc` 的 sysroot 安装器生成（`$HOME/.vscode-server/sysroot.sh`，幂等、带存在性
判断），用于让 VS Code Server 在旧 glibc 节点上跑通；它的缺失是正常状态，不构成错误。

## _zshrc（本机快照，不入库）

与 `../_zshrc` **逐字节一致**（`diff` 无输出），即由 `bin/sh_init.sh -z` 部署的标准版本：

- 顶部 p10k instant prompt，`ZSH_THEME="robbyrussell"`，插件 `git`/`you-should-use`/
  `zsh-syntax-highlighting`/`zsh-autosuggestions`；
- `EDITOR` 按 `SSH_CONNECTION`/`mvim` 选择；
- 全内置展开的 PS1（时间、用户@主机、`git_prompt_info`），`unsetopt complete_in_word`；
- 末尾 `@ENV@` 段依次 source `~/configure/env.sh`、`~/env-key.sh`、`~/env.sh`，均带 `-r` 存在性判断。

因此该机的实际启动链是：`zsh` → `_zshrc` → `~/configure/env.sh` → `~/env.sh`（即本目录 `env.sh`）。
bash 交互会话没有这条链，是 `_bashrc` 保持最简版的直接后果。

## 已知环境陷阱

### DTK 的 `cuda/env.sh` 在 zsh 下无限递归

`<DTKROOT>/cuda/env.sh` 是上游 160 字节的包装脚本，用 `BASH_SOURCE` 计算自身位置后
`source $CUDAROOT/cuda/env.sh`。zsh 里 `BASH_SOURCE` 为空，它把 `CUDAROOT` 算成当前目录，
于是不断 source 回自己，报：

```text
/public/software/compiler/dtk-25.04.2/cuda/env.sh:4: job table full or recursion limit exceeded
```

因此本目录 `env.sh` **不执行上游脚本**，直接按 `cuda/cuda-12/env.sh` 的语义内联设置
`CUDA_PATH`/`CUDA_HOME`/`CUDA_BIN_PATH`/`PATH`/`LD_LIBRARY_PATH`/`LIBRARY_PATH`/
`C_INCLUDE_PATH`/`CPLUS_INCLUDE_PATH`，并对每项做存在性判断与前缀去重（可重复 source）。
bash 与 zsh 结果一致，`nvcc` 正确解析到 `<DTKROOT>/cuda/cuda/bin/nvcc`。

### conda libcurl 遮蔽系统 libcurl（curl 退出码 4）

`zda` 把 `$HOME/miniforge3/lib` 前置到 `LD_LIBRARY_PATH`，其中 `libcurl.so.4` 是 conda 的
8.23.0，而 `/usr/bin/curl` 前端是系统自带的 7.29.0。老前端按旧 ABI 调用新库，所有请求都返回
`curl: (4) A requested feature, protocol or option was not found built-in in this libcurl`，
连最基本的 https 请求也一样：

```bash
ldd /usr/bin/curl | grep libcurl     # 指向 $HOME/miniforge3/lib/libcurl.so.4
env -u LD_LIBRARY_PATH /usr/bin/curl -fsS https://api.github.com/ -o /dev/null   # rc=0
```

判断依据：`curl --version` 显示前端版本与 `libcurl/` 版本不一致（如 7.29.0 + 8.23.0），且
`Features` 里缺少 HTTP2。修复方式是单次去掉 `LD_LIBRARY_PATH`、用 `mamba install curl` 安装
匹配的 curl，或在纯下载场景下改用 `wget`/`python3`。

`lib/_codex`、`lib/_open-code`、`lib/_claude-code`、`lib/claude-code-v20260706` 四个安装脚本
统一调用 `lib/_package/curl-preflight.sh`，命中状态 4 时直接打印原因与修复命令。

### 旧版 zsh 的 `local -a x=(glob)`

系统 `/usr/bin/zsh` 是 5.0.2，`local -a _dirs=("${p}"/targets/*)` 这种声明+赋值写法会被
zsh 的排序限定符解析器误读，报 `unknown sort specifier`（叠加 `setopt localoptions` 时），
或报 `number expected`。根目录 `env.sh` 的 `_zda_sync_env` 已拆成「先 `local -a` 声明、
再赋值」并加 `[ -d ]` 保护；`env.test.sh` 会额外用 `/usr/bin/zsh` 跑 zda 用例防止回归。

## 验证

```bash
bash -n lib/ac9r-v20261202/env.sh
git check-ignore -v lib/ac9r-v20261202/_bashrc lib/ac9r-v20261202/_zshrc
diff -q lib/_zshrc lib/ac9r-v20261202/_zshrc        # 应无输出
grep -c 'configure/env.sh' lib/ac9r-v20261202/_bashrc  # 应为 0
```

本机专属内容（`/public/software` 路径、`dtk-25.04.2`、`$HOME/quda-build`、DCU 构建脚本）不能直接
跨机器复用；复用时新建 `{name}-vYYYYMMDD` 目录并逐项替换。分节/版本约定见 `../AGENTS.md`。
