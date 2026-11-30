# AGENTS.md — _snsc

SNSC（超算中心）集群共享配置目录（不部署到 `$HOME`）：

- `sysroot.sh` — VS Code Remote Server 在 CentOS 7（自定义 glibc）上的兼容环境变量（链接器/LD 路径/patchelf）；路径由 `$HOME` 推导，缺件时告警且不中断 shell
- `vscode-sysroot-ursetto-env.sh` — 幂等安装脚本（POSIX sh）：按脚本所在目录定位 tgz，解压到 `~/.vscode-server`，安装 `sysroot.sh`，幂等写入 `~/.bashrc`；支持 `--check`（只读预检）/`--force`/`--no-bashrc`/`-q`
- `vscode-sysroot-x86_64-linux-gnu.tgz` — ursetto vscode-sysroot 预编译 sysroot（31MB，已入库）
- `envs/` — conda 环境目录（`envs/zhangxin-snsc/` 为完整 conda env，依赖内容，不入库、不生成 AGENTS.md）；其 `activate.d/env_vars.sh` 以 `$HOME/env.sh` 引用环境变量并在缺件时告警
- `setup.md` — 集群环境快照参考（module 组合、conda 激活、幂等 PATH、版本演进）、安装、幂等 shell 配置、验证和回滚说明

被 `lib/snsc-v20260705/env.sh` 等版本化配置引用。
