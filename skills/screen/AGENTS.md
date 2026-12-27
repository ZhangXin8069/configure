# AGENTS.md — screen 技能

本目录为实现 `screen` 技能的 `SKILL.md`（接管 screen 会话、以完整 `<pid>.<名称>`（`SCREEN_TARGET`）作为默认会话环境、注入命令并用 hardcopy/log 回读）。SKILL.md 为唯一权威内容，勿复制改动。
默认用完整 `<pid>.<名称>` 操作（同名会话必须如此）；每次注入前过三道闸门（Attached / 画面 ≥2s 静态 / 末行仅 `$`/`#`/`%`，拒绝 `>` 续行）；hardcopy 用 `LC_ALL=C` 清洗 NUL/CR/控制/无效字节。静态阻塞默认用 `q`/`Ctrl-C` 清除，`>` 续行用 Ctrl-C 两次+回车，编辑器、可能丢数据或清除失败先请示；画面自行变化（有人在输入）只读。
远程会话（前台为 ssh）保活是硬性要求：登记后必须后台启动 `scripts/screen-keepalive.sh`（完整目标、间隔 <30s、无必要指令注入 `ls`，受锁与闸门约束；`flock` 缺失 exit 69；状态文件放当前 Git 根 `data/tmp/screen-keepalive/<target>.*`，不依赖 `$COMMANDCODE_SCRATCHPAD` 等会话变量），收尾用 stopfile 停止；多代理共用同一会话必须 `flock` 串行化且闸门在锁内。保活脚本离线回归 `scripts/screen-keepalive.test.sh`。
长驻 screen shell 会保留历史 export 并可能污染工具链：每次运行前检查/清理无关变量，关键作业在 wrapper 或子 shell 内重新 source 环境；登录 shell 的交互式别名（`mv -i`/`cp -i`）用 `\mv -f`/`command mv -f` 规避；大文本经会话传输时 gzip+base64 分小块并校验，防止丢字符卡在 `>`。
SSH 被远端重置、screen 回落本地 shell 时不自动重连、不重试旧凭据（交还用户重新登录）；重连后重新确认远端提示符并重新加载环境。
远程目录与本地对应目录只在**工作集**内要求一致；工作集偏差时按 `bin/sh_init.sh` 约定备份远程（`mv <path> <path>.<时间戳>.bak`）后以本地为准写入并复算指纹；读取/检索走本地、执行与结果以远程为准，禁止 scp/rsync。
抓屏与日志放 `$STATE_DIR`（默认当前 Git 根 `data/tmp/screen-keepalive/`），不落 `logs/`/`docs/`；有 Git 改动时按上级 `AGENTS.md` 公共契约执行 `git diff --check`，未经明确要求不自动暂存、提交或推送。
