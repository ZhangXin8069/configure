# AGENTS.md — _agent

统一 agent 启动器、配置分层与运行数据的操作说明目录；同时保存 CLIProxyAPI + natapp 公网代理与管理的配置经验。

- `setup.md`：`cl/cls/op/ops/co/cos` 安装、密钥、个性化配置、验证与排障入口。
- `natapp-cliproxyapi.md`：natapp 隧道 + CLIProxyAPI 公网管理/代理的部署参数、协议匹配根因、故障排查与管理密钥轮换经验。
- `setup-natapp-cliproxyapi.sh`：对应检查/修复脚本（`--check` 只读检查、默认对齐 `server.tls`、`--rotate-management-key` 轮换管理密钥）。
- 通用配置源是 `../../bin/agent-config.json`；个性化模板是 `../../bin/agent-custom.json.refer`。
- 禁止在本目录记录真实 API key、natapp `authtoken`、CLIProxyAPI `management.secret-key`、登录令牌或含凭据的配置副本。
