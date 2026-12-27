# natapp + CLIProxyAPI 公网代理与管理配置

## 目标

通过 natapp 隧道把本机 CLIProxyAPI 的代理与管理面板（`/management.html`，如 `#/quota` 路由）映射到
`https://nat200.natappvip.cc`，并保证 natapp 隧道与本机服务之间的协议一致、管理 API 鉴权门生效。

## 当前部署参数

| 项 | 值 | 说明 |
|---|---|---|
| 公网管理入口 | `https://nat200.natappvip.cc/management.html` | 面板前端路由（如 `#/quota`）只在浏览器内生效，服务端只收到 `/management.html` |
| natapp 服务 | `natapp.service`（系统级 systemd 单元） | 单元文件为 `/etc/systemd/system/natapp.service`；`authtoken` 只保存在该本机单元/凭据文件中，**不入库、不输出** |
| natapp 本地控制台 | `http://127.0.0.1:4040/http/in` | 页面内嵌 JSON 给出隧道 `PublicUrl`、`LocalAddr`、`LocalHttps` |
| 隧道本地目标 | `127.0.0.1:8317` | 由 natapp 隧道配置下发；本地端口需与 CLIProxyAPI 监听端口一致 |
| 隧道本地协议 | `LocalHttps`（natapp.cn 控制台“本地HTTPS”开关） | 2026-12-27 修复期间曾为 `true`，用户随后关闭为 `false`；两种状态脚本均可适配 |
| CLIProxyAPI 服务 | `cliproxyapi.service`（`systemd --user`） | 工作目录 `~/cliproxyapi`；非 root 可用 `systemctl --user restart cliproxyapi` |
| CLIProxyAPI 主配置 | `~/cliproxyapi/config.yaml` | `server.host: ""`、`server.port: 8317`、`management.allow-remote: true`、`management.secret-key` 已设置 |
| 管理 API 鉴权 | `management.secret-key` | 公网未带密钥访问 `/v0/management/config` 返回 `401`；`config.yaml` 在服务启动后保存 bcrypt 哈希，明文密钥为 `~/env-key.sh` 的 `CLI_PROXY_MANAGEMENT_KEY`（`env-key.sh` 权限 `600`），**不入库、不输出** |
| 密钥唯一保存位置 | `~/env-key.sh`（`600`） | 上游供应商 key（opencode-go/commandcode-goat/opendesign-go）与 `CLI_PROXY_API_KEY`、`CLI_PROXY_MANAGEMENT_KEY` 统一由该文件保存；`config.yaml` 受管 `api-keys` 段与 `access.api-keys` 由 `lib/_agent/cliproxyapi-sync.py` 从 `env-key.sh` 同步生成（`config.yaml` 权限 `600`，备份 `600`） |
| 代理 API key | `access.api-keys` | 属于 CLIProxyAPI 密钥材料，本文不记录值 |
| 配置脚本 | `lib/_agent/setup-natapp-cliproxyapi.sh` | 只读检查 / 自适应修复 / 幂等更新 `server.tls` / 轮换管理密钥 |

## 故障现象与根因（2026-12-27）

- 现象：浏览器打开 `https://nat200.natappvip.cc/management.html#/quota` 失败；`curl` 报
  `(52) Empty reply from server`，TLS 握手正常但 HTTP 无响应；本地
  `http://127.0.0.1:8317/management.html` 返回 `200`（4101385 bytes）。
- 定位证据：
  1. natapp 本地控制台 `http://127.0.0.1:4040/http/in` 显示隧道
     `LocalAddr=127.0.0.1:8317` 且 `LocalHttps=true`。
  2. 本地模拟 natapp 的连接方式 `curl -k https://127.0.0.1:8317/management.html`
     报 `TLS connect error ... wrong version number`——CLIProxyAPI 当时是明文 HTTP，
     而 `config.yaml` 的 `server.tls.enable` 为 `false`。
- 根因：natapp 隧道开启“本地HTTPS”后，natapp 客户端用 TLS 访问本地 `127.0.0.1:8317`；
  本地服务是明文 HTTP 时 TLS 握手失败，natapp 于是向公网返回空响应（`Empty reply from server`）。
- 经验：natapp 的“本地HTTPS”是隧道属性（natapp.cn 控制台随 `authtoken` 下发），
  **不是**本地 `config.ini` 可覆盖的客户端选项；它决定“natapp 客户端 → 本地服务”这一跳的协议，
  与公网侧用 `http://` 还是 `https://` 无关。natapp 客户端按控制台当前值连接本地，因此
  **natapp 控制台的“本地HTTPS”开关必须与 CLIProxyAPI `server.tls.enable` 一致**：
  - 关闭“本地HTTPS”（`LocalHttps=false`）→ CLIProxyAPI `server.tls.enable: false`（明文 HTTP）。
  - 开启“本地HTTPS”（`LocalHttps=true`）→ CLIProxyAPI `server.tls.enable: true` + 证书/私钥。
- 最终修复：用户在 natapp.cn 关闭“本地HTTPS”后，隧道 `LocalHttps` 变为 `false`；
  脚本把 CLIProxyAPI 恢复为明文 HTTP（与修复前原配置一致），公网管理页恢复 `200`、API 鉴权门返回 `401`。

## 配置脚本

`bash lib/_agent/setup-natapp-cliproxyapi.sh --check` 只读检查（不修改文件，退出码 0 表示全部通过）：

1. `config.yaml` 的 `server` 段与端口；
2. 当前 `server.tls.enable` 与 `server.tls.cert/key` 路径；
3. natapp 隧道 `LocalHttps` 与 CLIProxyAPI TLS 开关是否匹配、隧道本地端口是否一致；
4. 本地管理页（按当前协议 HTTP/HTTPS）返回 `200`；
5. `natapp.service` 处于 active；
6. 公网 `https://<host>/management.html` 返回 `200`，内容哈希与本地一致（带宽慢时给出警告）；
7. 公网 `/v0/management/config` 未带密钥返回 `401/403`（鉴权门生效）。

`bash lib/_agent/setup-natapp-cliproxyapi.sh`（默认 `--apply`）自适应修复：

1. 从 natapp 本地控制台读取 `LocalHttps` 决定目标 TLS 开关（读取失败时可用
   `CLIPROXYAPI_TLS_ENABLE=0|1` 强制指定）；
2. 若目标为 HTTPS：生成自签证书到 `~/cliproxyapi/certs/`（SAN 含公网域名、`localhost`、`127.0.0.1`，
   私钥 `600`）；若目标为 HTTP：不要求证书；
3. 幂等修改 `config.yaml` 的 `server.tls` 三项（无变化退出码 3；有变化先在同目录生成权限 `600` 的
   `.bak.<时间戳>` 备份，再原子写回并保持原文件权限）；
4. 配置有变化或本地目标协议不可用时执行 `systemctl --user restart cliproxyapi` 并轮询本地管理页；
5. 运行与 `--check` 相同的全部检查。

可用环境变量覆盖：`CLIPROXYAPI_DIR`、`CLIPROXYAPI_CONFIG`、`CLIPROXYAPI_CERT_DIR`、
`CLIPROXYAPI_CERT`、`CLIPROXYAPI_KEY`、`CLIPROXYAPI_SERVICE`、`NATAPP_SERVICE`、
`NATAPP_DASHBOARD_URL`、`NATAPP_PUBLIC_HOST`、`CLIPROXYAPI_TLS_ENABLE`、`CLIPROXYAPI_PYTHON`。

手动等效操作（仅在脚本不可用时参考）：

```bash
# 让本地服务与隧道协议一致（以 LocalHttps=false → 明文 HTTP 为例）
# 编辑 ~/cliproxyapi/config.yaml：
#   server:
#     tls:
#       enable: false
#       cert: ""
#       key: ""
systemctl --user restart cliproxyapi

# LocalHttps=true 时的 TLS 配置（脚本自动完成，示例）
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -keyout ~/cliproxyapi/certs/server.key -out ~/cliproxyapi/certs/server.crt \
  -subj "/CN=nat200.natappvip.cc" \
  -addext "subjectAltName=DNS:nat200.natappvip.cc,DNS:localhost,IP:127.0.0.1"
# 然后把 server.tls.enable 设为 true，cert/key 指向上述路径，并重启用户服务
```

## 供应商同步、配置优化与额度查询（2026-12-27）

个人配置由 `lib/_agent/cliproxyapi-sync.py` 维护（脚本不输出任何密钥）：

```bash
python3 lib/_agent/cliproxyapi-sync.py --apply   # 从 env-key.sh + bin/agent-config.json 同步并重启服务
python3 lib/_agent/cliproxyapi-sync.py --check   # 只读校验配置/模型清单/鉴权
python3 lib/_agent/cliproxyapi-sync.py --quota   # 查询额度与用量统计
```

### 供应商与多 key 映射

脚本读取 `~/env-key.sh` 中所有同名 `export`（包括注释掉的历史 key 变体）作为同一供应商的多把凭证，并按 `bin/agent-config.json` 中本库 agent 供应商的 `base_url`/模型/强度定义生成 `~/cliproxyapi/config.yaml` 的受管 `api-keys.openai-compatibility` 段（`cli-proxy-api` 自身跳过，避免自代理循环），同时追加同 key 的 OpenCode Zen 免费模型供应商 `opencode-zen`。当前实测覆盖 4 家供应商、14 个凭证、57 个模型别名：

| CLIProxyAPI 供应商 | env_key | 凭证数（含注释旧 key） | 备注 |
|---|---|---|---|
| `opencode-go` | `OPENCODE_GO_API_KEY` | 5 | 需 `x-opencode-session: cli-proxy-api` 请求头（否则 400 missing x-opencode-session）；Go 订阅主上游，priority 30 |
| `opencode-zen` | `OPENCODE_GO_API_KEY` | 5 | base-url `https://opencode.ai/zen/v1`，仅暴露 8 个免费 chat 模型（`deepseek-v4.1-flash-free`、`hy4-flash-free`、`mimo-v2.6-flash-free`、`iceman-free`、`flint-v1.1-free`、`muse-ember-1.1-free`、`nemotron-3.5-lightning-free`、`nemotron-3.5-super-vl-free` 及 3 个 `[1m]` 别名）；priority 25；必须覆盖 `User-Agent: curl/8.18.0`（默认 `cli-proxy-openai-compat` 会被 Cloudflare 返回 403 `error code: 1010`）；当前免费额度实测均返回 429 `Free usage limit reached` |
| `commandcode-goat` | `COMMANDCODE_GOAT_API_KEY` | 2 | 当前 API 端点返回 400 insufficient credits；已配 `request-scoped-errors` 自动降级并冷却；priority 20 |
| `opendesign-go` | `OPENDESIGN_GO_API_KEY` | 2 | 当前返回 402 insufficient_balance；已配规则自动降级并冷却；priority 10 |

- 模型别名由脚本生成：上游模型 id 去掉供应商前缀作为客户端别名（如 `deepseek/deepseek-v4.1-flash` → `deepseek-v4.1-flash`），相同别名跨供应商形成内部池；1M 上下文模型额外生成 `<alias>[1m]` 别名供 Claude Code 使用；当前共 57 个别名（含 OpenCode Zen 免费模型）。
- 思考强度 `thinking.levels` 取自模型专属 `supported_strengths` 或供应商 `supported_strengths`（`ultra` 归一为 `max`）；模型列表与上下文优先使用仓库缓存 `data/cache/provider-models/<provider>.json`，静态表为空时在线读取 `models_url`（如 opendesign-go）。
- 个人优先级 `priority`：`opencode-go=30` > `opencode-zen=25` > `commandcode-goat=20` > `opendesign-go=10`；高层不可用/冷却时自动降级到下一层。OpenCode Zen 免费模型优先读 `/zen/v1/models` 的 `type=chat` 且 id 含 `free` 的条目，元数据（`limit.context`、`capabilities.reasoning.effort`）写入 `max-context-length`/`thinking.levels`，失败时使用脚本内置 8 模型回退表。
- 所有模型设置 `is-compat: true`，并为每个 provider 启用连接池（`connection-pool`：300s/4 连接）。

### 个人体验优化项

| 配置项 | 值 | 理由 |
|---|---|---|
| `routing.session-affinity` / `session-affinity-ttl` | `true` / `"24h"` | 同一会话固定上游凭证，提升提示缓存命中与行为稳定性；新会话再轮询 |
| `observability.logs.debug` | `false` | 关闭 debug 刷屏，避免日志膨胀 |
| `observability.logs.request-log` | `true` | 记录请求追踪/用量明细，支持管理面板日志与用量统计 |
| `observability.logs.logs-max-total-size-mb` | `200` | 限制日志总量，避免无限增长 |
| `observability.usage.usage-statistics-enabled` | `true` | 启用内存用量统计（重启后清零） |
| `server.shutdown-timeout` | `10` | 退出时等待在途请求 10s 优雅结束 |
| `api-keys.openai-compatibility` 受管段 | 4 供应商 / 14 凭证 / 57 别名 | 统一入口、多 key 轮询与故障转移，含 OpenCode Zen 免费模型 |

### 额度查询

- `opencode-go` 公开额度接口：`GET https://opencode.ai/zen/go/v1/usage`（Bearer `OPENCODE_GO_API_KEY`），返回 `rolling/weekly/monthly` 的 `percent` 与 `resetsAt`；`--quota` 已格式化输出（2026-12-27 实测 rolling 8%、weekly 48%、monthly 24%）。需带普通 User-Agent（脚本使用 `curl/8.18.0`，无 UA 时可能 403）。
- `opencode-zen` 免费模型：2026-12-27 实测 5 个 OpenCode key 调用 `deepseek-v4.1-flash-free`/`hy4-flash-free` 均返回 429 `Free usage limit reached`（免费额度可能按账号/IP/时间窗限制，未发现公开额度 API；额度恢复前建议使用 `opencode-go` 模型）。
- `commandcode-goat` 与 `opendesign-go` 未发现公开额度 API（常见 `/usage`、`/quota`、`/me`、`/dashboard/billing/*` 均返回 404），额度以各自控制台为准。
- CLIProxyAPI 用量统计：`GET /v8/management/observability/usage/api-keys`（Bearer `CLI_PROXY_MANAGEMENT_KEY`）按供应商/凭证汇总成功失败与最近请求桶；`--quota` 输出时隐藏凭证 key，只显示 base_url 与计数。
- 管理面板 `#/quota` 仅展示 OAuth 凭证与已启用配额插件的额度（面板过滤 `claude/codex/antigravity/xai/kimi/devin/copilot/meta/google-ultra/plugin`），不展示 API-key 供应商（`openai-compatibility`）的额度；API-key 供应商请使用 `--quota` 或对应控制台。
- 实测（2026-12-27）：经 CLIProxyAPI 发起 `deepseek-v4.1-flash` 的 `/v1/chat/completions` 与 `deepseek-v4.1-flash[1m]` 的 `/v1/messages` 均返回 200，路由到 `opencode-go`，用量统计 `success=2`；`x-opencode-session` 由受管 provider `headers` 自动注入。

## 管理密钥轮换

2026-12-27 原管理密钥因过简单已轮换；后续可用脚本重新生成（不打印密钥值）：

```bash
bash lib/_agent/setup-natapp-cliproxyapi.sh --rotate-management-key
```

脚本会：

1. 生成 36 字节随机密钥（`secrets.token_urlsafe(36)`，48 字符）；
2. 备份 `config.yaml`（`.bak.<时间戳>`，权限 `600`），把 `management.secret-key` 替换为新密钥；
3. 以原子方式更新 `~/env-key.sh` 中的 `export CLI_PROXY_MANAGEMENT_KEY=...`（权限 `600`，可用 `CLI_PROXY_ENV_KEY_FILE` 覆盖路径）；
4. 重启 `cliproxyapi.service`：服务启动后把明文哈希为 bcrypt 写回 `config.yaml`；
5. 验证本地与公网管理 API：未带密钥 `401`，使用新密钥 `Authorization: Bearer <key>` 返回 `200`。

脚本只输出路径与状态，不输出密钥本身。查看新密钥请在本机终端执行
`source ~/env-key.sh && printenv CLI_PROXY_MANAGEMENT_KEY`；不要把它复制到仓库、日志或聊天记录。
`~/cliproxyapi/management-key.txt` 已按“唯一密钥保存位置”约定移除；备份 `config.yaml.bak.*` 仅含旧密钥的 bcrypt 哈希（非明文），如不再需要可自行清理。

## 验证

2026-12-27 实测（修复后）：

```bash
bash lib/_agent/setup-natapp-cliproxyapi.sh --check
# → 全部 PASS，exit=0（config/v3/本地管理页 200/公网管理页 200/API 401）

curl -sS -m 30 -o /dev/null -w '%{http_code}\n' https://nat200.natappvip.cc/management.html
# → 200（大页面经隧道下载较慢，需要 --compressed 或更长超时）

curl -sS -m 30 -o /dev/null -w '%{http_code}\n' https://nat200.natappvip.cc/v0/management/config
# → 401（未带管理密钥）

curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8317/management.html
# → 200
```

浏览器访问 `https://nat200.natappvip.cc/management.html#/quota` 时，`#/quota` 不会发给服务端；
页面加载后在管理面板内输入管理密钥即可。若页面打不开先验证 `/management.html` 与
`/v0/management/config` 的 HTTP 状态。

## 常见故障

| 现象 | 排查与处理 |
|---|---|
| 公网 `Empty reply from server`（curl 52），本地 HTTPS 报 `wrong version number` | 隧道 `LocalHttps` 与 `server.tls.enable` 不匹配；跑脚本对齐，或在 natapp.cn 切换“本地HTTPS”开关后重跑脚本 |
| 公网失败、本地 `http://127.0.0.1:8317/management.html` 正常 | 检查 natapp 控制台 `Tunnels` 的 `LocalAddr` 是否为 `127.0.0.1:8317`、`systemctl status natapp`（系统级需 root） |
| 公网 API 401 | 正常鉴权门；在管理面板输入管理密钥（请求头 `Authorization: Bearer <key>`） |
| 忘记管理密钥 | 查看 `~/env-key.sh` 的 `CLI_PROXY_MANAGEMENT_KEY`（`source ~/env-key.sh && printenv CLI_PROXY_MANAGEMENT_KEY`），或执行脚本 `--rotate-management-key` 重新生成 |
| 管理页 404 | 路径应为 `/management.html`；管理 API 前缀是 `/v0/management` 或 `/v8/management` |
| 管理页下载超时 | 隧道带宽有限，4 MB 静态页约需数十秒；用 `curl --compressed` 或延长 `-m` |
| 修改 `config.yaml` 后未生效 | `server.tls` 等监听变更需 `systemctl --user restart cliproxyapi` |
| `systemctl --user` 报无法连接 bus | 设置 `XDG_RUNTIME_DIR=/run/user/$(id -u)` 后再执行 |
| `LocalHttps=true` 且使用自签证书 | 脚本生成的 SAN 覆盖域名与 `127.0.0.1`；实测 natapp 本地 TLS 可接受该自签证书 |
| CLIProxyAPI 上游 400 `missing x-opencode-session` | 确认受管 `opencode-go` provider 带 `headers.x-opencode-session`（运行 `cliproxyapi-sync.py --apply`） |
| 上游 400 insufficient credits / 402 insufficient_balance | 供应商余额不足；已配 `request-scoped-errors` 自动 `continue-and-cooldown` 降级，或改用其他上游/充值 |
| 模型请求偶发选中余额不足供应商 | 检查 `priority`（opencode-go 30 > opencode-zen 25 > commandcode-goat 20 > opendesign-go 10）；高层冷却时自动降级 |
| `cl cpa deepseek-v4.1-flash-free` 提示“未精确匹配” | 之前 CLIProxyAPI 未暴露 Zen 免费模型；运行 `cliproxyapi-sync.py --apply` 后模型清单含 `deepseek-v4.1-flash-free`（57 别名），再用 `cl cpa deepseek-v4.1-flash-free` 精确匹配 |
| 免费模型返回 429 `Free usage limit reached` | OpenCode Zen 免费额度已用尽（当前 5 个 key 均 429）；等待额度重置或改用 `deepseek-v4.1-flash`（opencode-go 订阅） |
| 免费模型经 CLIProxyAPI 返回 Cloudflare 403 `error code: 1010` | 默认 `cli-proxy-openai-compat` UA 被拦截；受管 `opencode-zen` provider 已设 `headers.User-Agent: curl/8.18.0` |
| `--quota` 查 opencode-go 返回 403 | 确认请求带普通 User-Agent（脚本已带 `curl/8.18.0`） |

## 安全边界

- **禁止泄露凭据**：natapp `authtoken`、CLIProxyAPI `management.secret-key`、`access.api-keys` 以及任何
  上游 API key 都不得写入仓库、文档、任务日志或可见输出。查看进程/配置时用掩码，例如
  `sed -E 's/(authtoken[= ]+)[^ ]+/\1***/'`；不要把原值复制进对话或临时文件。
- 脚本只读检查 natapp 服务状态，不修改 `/etc/systemd/system/natapp.service`；natapp 控制台的开关由用户在
  natapp.cn 操作。
- 公网可访问 `/management.html` 静态页（匿名可见页面资源），但管理 API 要求 `management.secret-key`；
  保持 `allow-remote: true` 与强密钥同时存在，避免关闭密钥导致管理 API 对公网裸奔。
- 脚本备份 `config.yaml.bak.*` 含原配置（可能含密钥哈希/管理密钥材料），权限设为 `600`，不得提交。
- 当前 `~/cliproxyapi/certs/` 保存修复尝试生成的自签证书；`LocalHttps=false` 时不被使用，脚本在
  再次需要 HTTPS 时会校验/复用或重建，不属敏感材料之外的机密（私钥权限 `600`）。

## 本库 agent 的 `cli-proxy-api` 供应商（快捷词 `cpa`）与 `opencode-zen`（快捷词 `zen`）

`bin/agent-config.json` 新增供应商 `cli-proxy-api`（`label: CLIProxyAPI`，快捷词 `cpa`）：

| 项 | 值 |
|---|---|
| key 环境变量 | `CLI_PROXY_API_KEY`（保存在 `~/env-key.sh`） |
| `base_url` | `https://nat200.natappvip.cc/v1` |
| `anthropic_base_url` | `https://nat200.natappvip.cc`（`anthropic_auth: auth_token`） |
| `wire_api` | `responses` |
| OpenCode provider id | `cli-proxy-api`（自定义 `@ai-sdk/openai-compatible`，`base_url` 同上） |
| 默认模型（`agent-custom.json.refer`） | claude `deepseek-v4.1-flash[1m]`；opencode `cli-proxy-api/deepseek-v4.1-flash`；codex/cm `deepseek-v4.1-flash` |
| cm | BYOK（`commandcode.byok=true`，`models_from_cache=true`），`cm cpa` 使用 `cli-proxy-api/<model>` |
| 静态模型/别名 | `deepseek-v4.1-flash`、`deepseek-v4.1-flash[1m]`、`deepseek-v4-pro`、`deepseek-v4-flash`、`glm-5.3-flash`、`kimi-k3`、`qwen3.8-max`、`minimax-m3`、`gpt-6-sol`、`claude-sonnet-4-6`，以及 OpenCode Zen 免费模型 `deepseek-v4.1-flash-free`、`hy4-flash-free`、`muse-ember-1.1-free`、`nemotron-3.5-super-vl-free` 等（含 `[1m]` 别名）；动态模型目录从 `/v1/models` 刷新 |

`cl cpa` 直连 `https://nat200.natappvip.cc/v1/messages`，`co cpa` 直连 `/v1/responses`（均不启动本地协议桥）；`op cpa` 通过自定义 OpenAI 兼容 provider 访问 `/v1/chat/completions`。Unix 与 Windows 启动器均接受快捷词 `cpa` 与完整名 `cli-proxy-api`。

另已加入供应商 `opencode-zen`（快捷词 `zen`，类比 `cgo`）：

| 项 | 值 |
|---|---|
| key 环境变量 | `OPENCODE_ZEN_API_KEY`，缺失时 `env_key_fallback` 回退到 `OPENCODE_GO_API_KEY`（Unix 在配置加载 Python 中导出，Windows 在 `Invoke-ProviderKeyFallback` 中写入进程环境） |
| 端点 | `base_url=https://opencode.ai/zen/v1`，Anthropic 根 `https://opencode.ai/zen`（`anthropic_auth: api_key`），`wire_api=responses`，均为原生直连（`/v1/messages`、`/v1/responses` 实测路由可用） |
| OpenCode | provider id `opencode`，`options.apiKey={env:OPENCODE_ZEN_API_KEY}` |
| 模型 | 静态 18 个（8 个免费 chat 模型 + deepseek/glm/kimi/minimax/qwen/claude 常用模型），动态目录从 `https://opencode.ai/zen/v1/models` 刷新；默认 `deepseek-v4.1-flash-free`（200k 上下文） |
| cm | BYOK（`commandcode.byok=true`、`models_from_cache=true`），`cm zen` 以 `opencode-zen/<model>` 传入 |
| 实测 | `deepseek-v4.1-flash-free` 等免费模型当前返回 429 `Free usage limit reached`（5 个 OpenCode key 均受限制）；`cl/op/co/cm zen` 启动参数、回退 key 与配置注入测试通过 |

注意：`zen` 直连 OpenCode Zen 时也会遇到免费额度 429；若需稳定使用可充值 Zen 余额（按量付费）或改用 `cgo`/`cpa` 的 Go 订阅模型。

## 相关文件

- `lib/_agent/setup-natapp-cliproxyapi.sh`：检查/自适应配置/管理密钥轮换脚本（`bash -n` 通过）。
- `lib/_agent/cliproxyapi-sync.py`：供应商多 key 同步、个人配置优化、校验与额度查询脚本（`python3 -m py_compile` 通过）。
- `lib/_agent/AGENTS.md`：目录索引。
- `lib/_agent/setup.md`：agent 启动器配置总入口（含本主题快速入口）。
