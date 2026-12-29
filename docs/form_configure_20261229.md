# configure form 治理记录（2026-12-29）

## 目标与范围

执行 `~form` 全流程（只读审计 → 最小整改 → 功能复现 → 日志 → push~tag），并同步完成
form-skill 术语澄清：把“大型库/大项目类”等表述统一为 `complex库`（文件名
`complex-project-framework.md`），明确区分“用户（user）”与“开发者（developer）”。
范围仅限 `configure` Git 仓库；不改写历史、不改系统配置、不改写已推送标签。

## 初始证据

- 起始分支 `main`，HEAD `a8c2110a`（`docs(log): archive dev81 tag operation`），
  工作区与暂存区干净，`origin/main` 已同步。
- `form-audit.sh --root .`：`findings=0 errors=0 warnings=0`；
  `form-snapshot-verify.sh --quiet`、`form-tracking-check.sh --root . --quiet` 均 exit 0。
- `tools/configure-check.sh`：skills=35、errors=0、warnings=1（既有 plugins 无可加载 manifest
  提示，非本批引入）。
- 语义审计缺口：根 `README.md` 仅 2 行占位，缺少用户契约与入口/边界/文档指针；
  `docs/AGENTS.md` 未索引 4 项分析/报告文档与 `form_configure_20261020.md`。
- 术语缺口：`skills/form/references/large-project-framework.md` 及标题“（大项目类）”使用
  歧义表述；文档层未显式定义用户（user）与开发者（developer）。

## 冲突表摘要

| 对象 | 类型 | 当前 | 预期 | 处理 |
|---|---|---|---|---|
| `README.md` / `README.zh-CN.md` | 文档 | 仅 2 行占位 | 双语成对、第一屏用户契约、开发材料后置 | 重写并新增中文对文件 |
| `docs/AGENTS.md` | 索引 | 缺 9 个已跟踪文档条目 | 全部 docs 文档有索引 | 补“分析与报告”与 form 记录条目 |
| `skills/form/references/large-project-framework.md` | 命名/文档 | 含“大项目类/复杂库” | 统一为 `complex库`/`complex-project-framework.md` | `git mv` 重命名并全量替换引用 |
| `skills/form/references/documentation-and-comments.md` | 文档 | 未定义 user/developer | 明确角色定义与面向对象 | 增加角色定义并同步 SKILL/根 AGENTS |

## 改动

- `skills/form/references/large-project-framework.md` → `complex-project-framework.md`；
  标题改为“complex库整体框架约定”；`skills/form`、`skills/AGENTS.md`、根 `AGENTS.md` 中
  “复杂库/简单库”统一为 `complex库/simple库`（禁用 `large-project`/大项目类表述）。
- `skills/form/references/documentation-and-comments.md` 增加用户（user，发布包/公开入口使用者）
  与开发者（developer，源码/技能/文档维护者）定义；语言分层表面向列同步；`skills/form/SKILL.md`
  原则 12 与根 `AGENTS.md` form 区块同步角色定义。
- 根 `README.md` 重写为英文用户契约（定位、包含内容、快速开始、数据边界、验证、文档、许可证、
  开发者内容后置），新增 `README.zh-CN.md` 中文对应文件与语言切换链接。
- `docs/AGENTS.md` 补全“分析与报告”文档索引与 `form_configure_20261020.md` 条目；新增本记录。

## 功能验证

以下命令均以有限超时执行并通过：

```bash
bash -n env.sh env.test.sh skills/form/scripts/form-audit.sh skills/form/scripts/form-scripts.test.sh
bash skills/form/scripts/form-scripts.test.sh
bash skills/form/scripts/form-audit.sh --root . --strict --quiet
bash skills/form/scripts/form-snapshot-verify.sh --quiet
bash skills/form/scripts/form-data-tracking-check.sh --root . --quiet
bash tools/configure-check.sh
bash skills/form/scripts/form-agents-sync.sh --root . --content <提取的 form 块> --check
git diff --check
```

结果：form-scripts 测试 `PASS`；audit/snapshot/data-tracking exit 0；configure-check
skills=35、errors=0、warnings=1（既有 plugins WARN）；form 托管块同步检查 `状态: 已是最新`；
README/docs/form reference Markdown 链接断开数 0；`SKILL.md` 498 行；无旧术语残留。

## 未决项

- `tools/configure-check.sh` 的 plugins 无本地可加载 manifest warning 为既有状态，不通过删除
  推荐索引规避。
- `tag-chain.sh --check` 既有 `bug2` 祖先断裂与 `dev76` follow 偏差未改写（禁止改写已推送标签）。
- 未在 PyQCU 仓库重跑 Sphinx/RTD 构建（本轮为规范与术语澄清）。

## 恢复方式

- README、docs 记录与索引可用 `git show <revision>:<path>` 或 `git restore --source=<revision>` 恢复。
- 术语重命名可用 `git mv skills/form/references/complex-project-framework.md \
  skills/form/references/large-project-framework.md` 并回退对应文本替换恢复。
- 日志归档位于 `logs/` 与 `logs/AGENTS.md`，可按提交历史回溯。

## 交付状态

本批整改与术语统一随 `main` 提交推送，并由 `dev82` 标签保存开发快照。
