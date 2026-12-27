# AGENTS.md — _agent

统一 agent 启动器、配置分层与运行数据的操作说明目录；同时保存 CLIProxyAPI + natapp 公网代理与管理的配置经验。

- `setup.md`：`cl/cls/op/ops/co/cos` 安装、密钥、个性化配置、验证与排障入口。
- `natapp-cliproxyapi.md`：natapp 隧道 + CLIProxyAPI 公网管理/代理的部署参数、协议匹配根因、故障排查与管理密钥轮换经验。
- `setup-natapp-cliproxyapi.sh`：对应检查/修复脚本（`--check` 只读检查、默认对齐 `server.tls`、`--rotate-management-key` 轮换管理密钥并写入 `~/env-key.sh`）。
- `cliproxyapi-sync.py`：从 `~/env-key.sh`（含注释旧 key，多凭证）与 `bin/agent-config.json` 同步 `~/cliproxyapi/config.yaml` 供应商段（4 供应商/14 凭证/57 模型，含 OpenCode Zen 免费模型 `opencode-zen`）、应用个人优化、`--check` 校验、`--quota` 查询额度与用量。
- `cli-proxy-api`（快捷词 `cpa`）是本库 agent 新增供应商，key 为 `CLI_PROXY_API_KEY`；管理密钥变量为 `CLI_PROXY_MANAGEMENT_KEY`；两者与上游 key 统一保存在 `~/env-key.sh`。
- `opencode-zen`（快捷词 `zen`，类比 `cgo`）已加入本库 agent 供应商，key 读 `OPENCODE_ZEN_API_KEY`、缺失时回退 cgo 的 `OPENCODE_GO_API_KEY`；默认模型 `deepseek-v4.1-flash-free`，端点 `https://opencode.ai/zen`。
- 通用配置源是 `../../bin/agent-config.json`；个性化模板是 `../../bin/agent-custom.json.refer`。
- 禁止在本目录记录真实 API key、natapp `authtoken`、CLIProxyAPI `management.secret-key`、`CLI_PROXY_API_KEY`、登录令牌或含凭据的配置副本；密钥唯一保存位置是本机 `~/env-key.sh`（权限 600）。
