# AGENTS.md — lib 环境配置库

版本化环境配置与基础点文件模板，用于向异构机器（工作站、笔记本、macOS、HPC 集群、GPU/NPU 节点、Docker 容器、云端）部署 ZhangXin 的 shell 环境。

`requirements/` 保存 `apt_install.sh` 与 `pip_install.sh` 消费的功能输入清单，不放入
`docs/`；清单采用一行一个包，`#` 起始行或行尾注释由安装脚本按各自规则处理。

## 目录组织

### 稳定入口与基础模板（`_` 前缀）

`_` 前缀承担两类职责：

1. 由初始化脚本部署到 `$HOME` 的源文件或运行时目录。
2. 面向用户的操作说明、安装脚本、资源和稳定入口，不随登录自动部署。

部署源：

| 目录 | 部署到 | 用途 |
|---|---|---|
| `_bashrc` | `~/.bashrc` | Bash 配置（交互检测/历史/PS1 含窗口标题+dircolors/补全/函数；末尾存在才 source env.sh） |
| `_zshrc` | `~/.zshrc` | Zsh 配置（oh-my-zsh + p10k instant prompt；存在才 source env.sh；`DISABLE_UNTRACKED_FILES_DIRTY` 勿启用，未跟踪文件需显示 ✗） |
| `_vimrc` | `~/.vimrc` | Vim 配置 |
| `_vim/` | `~/.vim/` | Vim 运行时（autoload、colors、运行目录；plugged 为未配置 `.gitmodules` 的 gitlink） |
| `_oh-my-zsh/` | `~/.oh-my-zsh/` | 完整 oh-my-zsh 安装（含 custom 插件/主题） |

稳定操作入口：

| 目录 | 用途 |
|---|---|
| `_agent/` | `cl/cls/op/ops/co/cos` 配置分层、密钥、派发、运行状态；CLIProxyAPI + natapp 公网代理管理脚本与经验 |
| `_clash/` | Clash 离线归档、解压检查和代理启用边界 |
| `_claude-code/` | Claude Code / cc-switch 安装、配置、离线下载和卸载 |
| `_codex/` | Codex CLI 安装、配置、provider 协议与认证 |
| `_command-code/` | Command Code 安装、用户级配置、Provider API 与原生 statusline（Node.js 见 `_node-js/`） |
| `_commands/` | `bin/` 用户命令总索引及跨主题风险说明 |
| `_deepseek/` | DeepSeek 的 Claude Code、Codex 与桌面端配置 |
| `_docker/` | Docker Desktop、镜像、容器、Compose、GPU、容器数据生命周期与镜像快照参考 |
| `_env/` | 环境入口、机器版本快照索引、本机覆盖和自动恢复边界 |
| `_font/` | Linux/Windows 字体安装、授权和刷新 |
| `_git/` | Git 身份、别名、忽略模板和辅助命令风险 |
| `_linux/` | Linux 包、Swap、调频、电源和系统入口 |
| `_mac/` | macOS 更新、Gatekeeper、Keychain、环境快照与维护脚本 |
| `_mirror/` | 国内镜像源：APT/conda/PyPI/npm/Rust/Go/Docker/GitHub/CTAN/HF 等生态的地址、配置、验证与回滚 |
| `_node-js/` | Node.js 22+ 安装、版本检查与 Windows 用户级安装 |
| `_open-code/` | OpenCode 安装、V1/V2 配置分流与插件 |
| `_package/` | APT/Python 清单和随库可执行资源 |
| `_shell/` | Bash/Zsh/oh-my-zsh 部署、启动链和本机覆盖 |
| `_slurm/` | Slurm 用户命令、集群快照与 DCU/GPU/DSUB 作业模板 |
| `_snsc/` | SNSC 集群环境快照与 VS Code Server sysroot 兼容 |
| `_ssh/` | SSH 密钥、agent、主机别名与快捷入口 |
| `_vim/` | Vim 部署、gitlink 插件状态、验证和回滚 |
| `_vscode/` | VS Code Remote Server 清理与兼容入口 |
| `_windows/` | Windows 批处理、PowerShell、PATH 与安装前提 |
| `_wsl/` | WSL 2 安装、发行版导入/迁移、磁盘维护与发行版内开发环境 |
| `_zerotier/` | ZeroTier 安装、授权、验证和固定网络参数 |

其他稳定入口：

- `_screen.sh` 是 `env.sh` 与 SSH 快捷入口共享的 screen 会话辅助；会话标题按 screen 的
  `<pid>.<sockname>` 标识设置，缺失时统一输出安装与使用指南。
- `_env_conflicts.sh` 是 `env.sh` 的只读加载前冲突预检层；当前调用与大规模告警在 `env.sh` 中注释
  暂停，实现保留以便恢复。
- `_gitignore` 是符号链接，指向仓库根 `.gitignore`；模板包含语言、系统、编辑器、密钥和本仓库历史规则。
- `_ohmyzsh_install.sh` 保留上游安装流程，用于离线目录不可用时的替代安装。
- `_claude-code/` 与 `claude-code-v20260706/` 的脚本文件当前都是真实副本；修改脚本行为时应先改版本化维护源，再同步稳定目录。稳定目录 `setup.md` 已完成文档重构，版本化目录中的历史说明保留原状。

操作文档只描述现有脚本和模板，不改变其行为。涉及删除、硬重置、系统升级、重启、密钥覆盖或凭据删除时，文档必须明确风险，执行仍由用户单独确认。

### 版本化环境配置（`{name}-v{YYYYMMDD}/`）

每个目录对应一个**具体运行环境**，核心文件为 `env.sh`（被 source 以设置该环境）。部分目录含 `setup.sh`（一次性安装命令）、`setup.md`（参考文档）、本地点文件或 Slurm 辅助脚本。

**版本规则**：需要更新配置时**新建**当天日期的目录，旧目录保留作历史参考。

**凭据红线**：`env.sh` 不得包含真实 API key、token、密码或带 userinfo 的代理/数据库 URL。
凭据必须从 Git 外的环境变量或本地覆盖文件读取；一旦进入历史，先轮换/吊销，再清理当前树和历史。

## env.sh 分节约定

- `@SECTION@`（单@）— 激活块；`@@SECTION@@`（双@）— 注释掉的备选块
- 常见分节：`@MODULE@`（module load）、`@EXPORT@`（PATH/LD_LIBRARY_PATH/PYTHONPATH）、`@CONDA@`、`@ENV@`、`@ALIAS@`、`@SOURCE@`
- 安装命令（wget/tar/configure/make/pip）首跑后保留为**注释**，只留生效的 export，保证可复现
