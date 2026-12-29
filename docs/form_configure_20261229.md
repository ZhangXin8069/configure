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

首轮整改与术语统一随 `main` 提交推送，并由 `dev82` 标签保存开发快照；第二轮作用域全覆盖
（见下节）随 `main` 提交推送并由 `dev83` 标签保存开发快照。

## 第二轮：form 作用域 12 维全覆盖（2026-12-29）

### 背景

用户指出 form-skill 的作用域应分别明确覆盖 simple库 与 complex库 的方方面面，但实际使用时
docs、skills、代码注释、RTD、README、各类接口等被遗漏，没有真正 form。

### 改动

- 新增 `skills/form/references/scope-coverage.md`：simple库/complex库 定义、12 维覆盖矩阵
  （目录与根文件、命名与标签边界、代码注释与 docstring、README、docs 与 RTD/文档站点、skills、
  各类接口、logs 与报告生命周期、data 与缓存/凭据、测试、打包/发布、refer 与 Git 交付）、
  Step 2 强制覆盖表模板、各维度检查配方、常见漏检反模式与脚本职责边界。
- `skills/form/SKILL.md`：新增原则 13「作用域全维度覆盖」；参考文件首项改为
  `scope-coverage.md` 并重写读取顺序；Step 2 先建立 12 维覆盖表、新增第 11 项审计 skills/
  代码注释/各类接口；验收矩阵新增「作用域覆盖」行；错误处理新增“只跑 form-audit 就完成”与
  “simple库省略维度”两行；注意事项补充语义维度要求。SKILL.md 保持 492 行（<500）。
- `skills/form/scripts/form-audit.sh` 新增确定性信号：`README_EMPTY`、`DOC_INDEX_MISSING`、
  `SKILLS_INDEX_MISSING`、`SKILL_FILES_MISSING`、`SKILL_NAME_MISMATCH`、`RTD_SOURCE_MISSING`，
  并新增对应合成仓库回归（`form-scripts.test.sh`）。
- 同步 `skills/form/AGENTS.md`、`skills/AGENTS.md`（参考列表/互鉴表/技能表）与根 `AGENTS.md`
  form 区块（作用域覆盖约定）。

### configure 全覆盖证据（simple库，12/12）

| 维度 | 证据 | 结论 |
|---|---|---|
| 1 目录与根文件 | 顶层目录 `bin/data/docs/env/hooks/lib/logs/plugins/refer/skills/tools` 等；根文件 9 个；`form-audit` 0 | 通过 |
| 2 命名与标签边界 | `form-audit` 0；非快照跟踪路径无标签名；`git grep` 命中均为历史版本引用/URL/快照证据 | 通过 |
| 3 代码注释/docstring | 第一方 `bin/`、`tools/`、`hooks/` 注释中文为主（simple库本地规则），无 TODO/FIXME 残留（仅 mktemp `XXXXXX` 误报与技能术语） | 通过 |
| 4 README | `README.md` 96 行 + `README.zh-CN.md` 94 行，双语切换、用户契约首屏、`For developers` 末尾、链接 0 断开 | 通过 |
| 5 docs 与 RTD | 18 个跟踪 docs 文件全部在 `docs/AGENTS.md` 索引；无 `.readthedocs.yaml`（RTD 不适用） | 通过 |
| 6 skills | 35 个技能目录均有 SKILL.md+AGENTS.md；frontmatter name 全部匹配；技能表 35 行；references/scripts 指针未覆盖 0；configure-check skills=35 errors=0 | 通过 |
| 7 各类接口 | `bin/agent.sh`/`tools/configure-check.sh`/`form-audit.sh` `--help` 冒烟正常；第一方 shell `bash -n` 全过；Python `py_compile` 全过 | 通过 |
| 8 logs | `logs/AGENTS.md` 索引存在、`logs/.gitignore` 放开 `!*.txt`、时间戳命名合规 | 通过 |
| 9 data | `git ls-files -- data` 仅 3 契约文件；`form-data-tracking-check` exit 0；`data/cache/probe` 被忽略 | 通过 |
| 10 测试 | 58 个测试文件；`form-scripts.test.sh` PASS；改动有定向回归 | 通过 |
| 11 打包/发布 | `pyproject.toml`/`setup.py`/`MANIFEST.in` 均不存在 → 不适用（无发布入口） | 不适用 |
| 12 refer 与 Git | 8 个 `160000` gitlink + `refer/git-rep/README.md` + `docs/`；`git diff --check` 通过；tag chain 既有 `bug2`/`dev76` 问题未改写 | 通过（既有标签历史问题另列） |

### 验证

- `bash -n skills/form/scripts/form-audit.sh skills/form/scripts/form-scripts.test.sh`：通过
- `bash skills/form/scripts/form-scripts.test.sh`：PASS
- `form-audit --root . --strict --quiet`：exit 0
- `form-snapshot-verify --quiet`、`form-data-tracking-check --root . --quiet`：exit 0
- `tools/configure-check.sh`：skills=35、errors=0、warnings=1（既有 plugins 索引 WARN）
- 第一方 shell `bash -n` 全量 + Python `py_compile`：通过
- `form-agents-sync.sh --check`：已是最新；Markdown 链接断开 0；`git diff --check` 无输出

## 第三轮：~form~push~tag 复验（2026-12-29，dev83 后）

- 起点：HEAD `dafb67b1`，工作区干净，`origin/main` 同步；库类型 `simple库`，主导语言 bash。
- `form-audit --root .`：findings=0 errors=0 warnings=0；`form-snapshot-verify`、`form-data-tracking-check` exit 0；
  `tools/configure-check.sh` skills=35 errors=0 warnings=1（既有 plugins WARN）；`form-agents-sync --check` 最新。
- 12 维覆盖：目录与根文件（顶层白名单/9 根文件）通过；命名与标签边界（无标签形跟踪路径）通过；
  代码注释（simple库中文注释，无真实 TODO/FIXME）通过；README（96/94 行双语、0 断链、开发材料末尾）通过；
  docs/RTD（18 tracked docs 全索引；无 `.readthedocs.yaml`，RTD 不适用）通过；skills（35 目录、
  SKILL.md+AGENTS.md 齐全、frontmatter 匹配、技能表 35 行、references/scripts 指针遗漏 0）通过；
  接口（`--help` 冒烟正常、第一方 shell `bash -n` 全过、Python `py_compile` 全过）通过；logs
  （索引/忽略/时间戳合规）通过；data（3 契约文件、cache 被忽略）通过；测试（58 测试文件；
  form-scripts.test.sh、configure-check.test.sh、env.test.sh PASS）通过；打包/发布（无入口）不适用；
  refer/Git（8 个 `160000` gitlink + README/docs，`git diff --check` 通过）通过。
- 整改项：无。交付：本记录、final 日志与 `dev84` 标签。
