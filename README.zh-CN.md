# configure（中文）

[English](README.md) | **中文**

面向多台机器（工作站、笔记本、HPC 集群、容器、云端）的版本化 shell 与点文件配置。提供共享
shell 环境、部署脚本、工具命令、agent 技能与运行时辅助工具。

## 包含内容

| 路径 | 用途 |
|---|---|
| `env.sh` | 环境主入口（由 `~/.zshrc` 与 `~/.bashrc` source）：PATH、LD_LIBRARY_PATH、locale、git 别名与通用别名 |
| `bin/` | 加入 PATH 的工具脚本；`agent.sh` 及 `cl`/`op`/`co`/`cm`/`ops`/`cos`/`cms` 软链接驱动 agent CLI；`sh_init.sh` 部署点文件 |
| `skills/` | agent 技能库，`{~skill-name}` 触发（见 [skills/AGENTS.md](skills/AGENTS.md)） |
| `lib/` | 版本化 shell 配置、模板、依赖清单与参考子库相关资产 |
| `hooks/` `plugins/` `tools/` | agent hook 适配层、插件索引/安装器与仓库维护工具 |
| `docs/` `logs/` `data/` | 参考文档、任务日志与本地运行时数据 |
| `refer/` | 只读外部参考；Git 参考库统一以 submodule 放在 `refer/git-rep/` |

## 快速开始

在 `~/.bashrc` / `~/.zshrc` 中引入共享环境：

```bash
source ~/configure/env.sh
```

部署点文件（旧文件备份带时间戳；默认 `-z`）：

```bash
bin/sh_init.sh -b    # 仅 bashrc
bin/sh_init.sh -z    # zshrc + oh-my-zsh
bin/sh_init.sh -a    # 全部
```

需要时按版本化清单安装可选依赖：

```bash
bash bin/apt_install.sh   # 读取 lib/requirements/apt.txt
bash bin/pip_install.sh   # 读取 lib/requirements/pip.txt
```

通过统一启动器调用 agent（供应商快捷词 `pay/go/cgo/zen/gt/tgo/dgo/cpa`，详见
[bin/AGENTS.md](bin/AGENTS.md)）：

```bash
cl          # Claude Code
op          # OpenCode
co          # Codex
cm          # Command Code
```

## 数据边界

`data/` 只保存本地运行时数据；Git 仅跟踪 `data/.gitignore`、`data/AGENTS.md` 与
`data/README.md`。运行时信息写入 `AGENT_DATA_DIR`（默认 `<configure 部署根>/data`）；临时产物
写入当前 Git 根的 `data/tmp/`（需跨回合、跨重启保留的内容不得放 `/tmp`）。运行时数据、缓存与
凭据不得提交到 Git。

## 验证

```bash
bash skills/form/scripts/form-audit.sh --root . --strict --quiet
bash skills/form/scripts/form-snapshot-verify.sh --quiet
bash tools/configure-check.sh
bash skills/form/scripts/form-data-tracking-check.sh --root . --quiet
```

修改 shell 脚本还应通过 `bash -n <script>`；相关定向测试与脚本同目录，命名为 `*.test.sh` 或
`*.test.py`。

## 文档

- [AGENTS.md](AGENTS.md) — 仓库总览、加载链、目录契约与规则
- [skills/AGENTS.md](skills/AGENTS.md) — 技能索引与共享执行契约
- [docs/AGENTS.md](docs/AGENTS.md) — 参考文档与图片素材
- [bin/AGENTS.md](bin/AGENTS.md) — 启动器、派发与模型目录细节
- [refer/git-rep/README.md](refer/git-rep/README.md) — 只读参考子库清单

## 许可证

MIT，见 [LICENSE](LICENSE)。第三方致谢与固定上游来源见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 `refer/git-rep/README.md`。

## 开发者内容

开发材料不放在首屏：

- 顶层业务目录白名单为 `bin/data/docs/hooks/lib/logs/plugins/refer/skills/tools`。
- 版本化环境配置使用 `lib/<name>-v<YYYYMMDD>/`，不修改旧版本目录。
- 技能维护在 `skills/`（唯一权威源）；`skills/AGENTS.md` 维护技能表与共享契约；form 规则见
  [AGENTS.md](AGENTS.md) 的 `form 格式约定` 节。
- `refer/git-rep/**` 子库是只读外部内容；对参考库的分析文档放在 `refer/git-rep/docs/`。
- 任务日志由 `log` 技能归档到 `logs/`，索引位于 `logs/AGENTS.md`。
