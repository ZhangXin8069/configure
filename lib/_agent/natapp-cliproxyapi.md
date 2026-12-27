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
| 管理 API 鉴权 | `management.secret-key` | 公网未带密钥访问 `/v0/management/config` 返回 `401`；`config.yaml` 在服务启动后保存 bcrypt 哈希，新明文密钥保存在 `~/cliproxyapi/management-key.txt`（权限 `600`），**不入库、不输出** |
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

## 管理密钥轮换

2026-12-27 原管理密钥因过简单已轮换；后续可用脚本重新生成（不打印密钥值）：

```bash
bash lib/_agent/setup-natapp-cliproxyapi.sh --rotate-management-key
```

脚本会：

1. 生成 36 字节随机密钥（`secrets.token_urlsafe(36)`，48 字符）；
2. 备份 `config.yaml`（`.bak.<时间戳>`，权限 `600`），把 `management.secret-key` 替换为新密钥；
3. 把新密钥明文写入 `~/cliproxyapi/management-key.txt`（权限 `600`，可用 `CLIPROXYAPI_MANAGEMENT_KEY_FILE` 覆盖路径）；
4. 重启 `cliproxyapi.service`：服务启动后把明文哈希为 bcrypt 写回 `config.yaml`；
5. 验证本地与公网管理 API：未带密钥 `401`，使用新密钥 `Authorization: Bearer <key>` 返回 `200`。

脚本只输出路径与状态，不输出密钥本身。查看新密钥请在本机终端执行 `cat ~/cliproxyapi/management-key.txt`；
不要把它复制到仓库、日志或聊天记录。备份 `config.yaml.bak.*` 仅含旧密钥的 bcrypt 哈希（非明文），如不再需要可自行清理。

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
| 忘记管理密钥 | 查看 `~/cliproxyapi/management-key.txt`，或执行脚本 `--rotate-management-key` 重新生成 |
| 管理页 404 | 路径应为 `/management.html`；管理 API 前缀是 `/v0/management` 或 `/v8/management` |
| 管理页下载超时 | 隧道带宽有限，4 MB 静态页约需数十秒；用 `curl --compressed` 或延长 `-m` |
| 修改 `config.yaml` 后未生效 | `server.tls` 等监听变更需 `systemctl --user restart cliproxyapi` |
| `systemctl --user` 报无法连接 bus | 设置 `XDG_RUNTIME_DIR=/run/user/$(id -u)` 后再执行 |
| `LocalHttps=true` 且使用自签证书 | 脚本生成的 SAN 覆盖域名与 `127.0.0.1`；实测 natapp 本地 TLS 可接受该自签证书 |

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

## 相关文件

- `lib/_agent/setup-natapp-cliproxyapi.sh`：检查/自适应配置/管理密钥轮换脚本（`bash -n` 通过）。
- `lib/_agent/AGENTS.md`：目录索引。
- `lib/_agent/setup.md`：agent 启动器配置总入口（含本主题快速入口）。
