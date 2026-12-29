# form 作用域与覆盖矩阵（simple库 / complex库）

本文件是 `form` 技能的**作用域定义与必查清单**。`form` 不是只查目录和文件名的工具：
它对 `simple库` 与 `complex库` 分别明确覆盖以下全部 12 个维度；每次 `~form` 的 Step 2
必须产出 12 行覆盖表并逐项留下证据，不得因 `form-audit` 退出码为 0、任务时间紧或
“只是 simple库”而跳过任何维度。

## 0. 库类型定义

| 类型 | 判定 | 典型 | 作用域重点 |
|---|---|---|---|
| `simple库` | 库名全小写，如 `configure` | 个人 shell/点文件、工具脚本、静态站点 | 根目录与命名、README、docs 索引、skills（若存在）、代码注释、CLI 接口、测试、logs、data、Git 交付 |
| `complex库` | 库名含大写字母，如 `PyQCU`、`PyQCD` | 多语言生产项目（C++/Python/Bash 等） | simple库全部维度 + 多语言接口/ABI、RTD 多语言站点、测试端口分层、sdist/发布、参考子库与发布台账 |

用户显式指定库类型时以其指定为准。

## 1. 12 维覆盖矩阵

| # | 维度 | simple库（必须检查） | complex库（必须检查） | 证据 / 检查入口 |
|---|---|---|---|---|
| 1 | 目录与根文件 | 顶层目录白名单；根文件最小集合；`docs/.gitignore`、`logs/.gitignore` 等目录契约 | simple库全部 + 包根/`cpp`/`skills` 等顶层树；根入口例外（`pyproject.toml`、`MANIFEST.in`）逐条登记；per-language RTD 时不设根 `.readthedocs.yaml` | `git ls-files`、顶层目录统计、`form-audit.sh`、`git check-ignore` |
| 2 | 命名与 Git 标签边界 | 语言×构件命名矩阵；名称简短语义完整；标签名只作版本引用 | simple库全部 + C++/CUDA 头/源/类型/kernel、Python 包/私有 `_`/`__all__`、C ABI/绑定、测试命名 | `form-audit.sh` TSV、`git grep` 标签形符号、人工符号审计表（`文件:行号`） |
| 3 | 代码注释与 docstring | 第一方代码注释/docstring 面向开发者；默认中文（本地规则可登记英文）；写契约、不变量、边界与同步点，不逐行复述代码 | 第一方代码（`pkg/**`、`cpp/**`、根脚本）注释/docstring 规范英文，触碰的既有中文注释改英文；`docs/`、`logs/`、`skills/` 正文中文；共享协议点用 `ALGORITHM-NOTE (YYYY-MM-DD)` 标注 | 抽样/grep 新改代码；检查注释与 docstring 内容；记录抽样文件与 `文件:行号` |
| 4 | README | 根 `README.md` 非空；第一屏是**用户（user）契约**：定位、安装/快速开始、验证、状态语义、文档/仓库/许可证；开发材料后置；命令可执行、链接有效 | simple库全部 + `README.md`/`README.zh-CN.md` 双语成对与语言切换；平台/内核能力表；`SKIP`/`FAIL` 状态表；性能/证据展示边界 | `wc -l`、标题结构、Markdown 链接检查、`form-audit.sh` 的 `README_MISSING`/`README_EMPTY` |
| 5 | docs 与 RTD/文档站点 | `docs/AGENTS.md` 存在并索引全部已跟踪文档/资产（`.gitignore` 除外）；`docs/` 顶层类型符合本地规则；无活跃草稿；有站点时套用 RTD 规则 | simple库全部 + per-language 双站 `docs/<lang>/`（每侧 15 文件：4 配置 + 七节页面 + `guide/*.py`）；七节顺序与 `index.rst` caption toctree；`conf.py` 字面量且不 import 包；requirements 锁定；`docs/.gitignore` 放行/只挡 `_build`；`-W` 构建门、示例 `assert`/`docs-skip` 门、双语围栏逐字节一致；版本同步点；按页线上验证；`docs/data` 与 tag 生命周期 | `docs/AGENTS.md` 对照 `git ls-files docs`；`form-audit.sh` 的 `DOC_INDEX_MISSING`/`RTD_*`；双语言 `sphinx -W`；示例门与链接检查 |
| 6 | skills | 存在技能目录时：`skills/AGENTS.md` 索引与技能表行数一致；每个技能含 `SKILL.md` + `AGENTS.md`；frontmatter `name` 等于目录名；`references/`/`scripts/`/`assets/`/`evals/` 每个文件在 SKILL/AGENTS 有读取分支或用途指针；共享契约与范式章节完整；镜像 `.opencode/skills` 由检查器核对 | simple库全部 + 根 `AGENTS.md` 中技能计数同步；技能计数只在增删技能时变化；技能表/互鉴表核心点登记 | `git ls-files skills`、目录/索引脚本、`tools/configure-check.sh`（若存在）、`form-audit.sh` 的 `SKILLS_*`/`SKILL_*` |
| 7 | 各类接口 | CLI 入口脚本 shebang 正确、需要作为命令执行的具备可执行位；有用法/`--help`/参数校验与错误退出码；环境变量、配置键与公开 shell 函数/别名有文档；接口命名与所在目录职责一致 | simple库全部 + 公开 Python API 导出（`__all__`/re-export/根门面）；C ABI 字段与 Python 定义逐项同步（如 `params/argv/set_ptrs` ↔ `define.h`/`define.py`）；张量/数据布局；状态语义（`PASS`/`FAIL`/`SKIP` 与退出码）；hook/plugin manifest 接口；CLI 子命令 `--help` 与退出码 | `grep` usage/`--help`/`__all__`/ABI 同步点；阅读公开入口并记录 `文件:行号`；运行只读 `--help`/参数校验冒烟 |
| 8 | logs 与报告生命周期 | `logs/AGENTS.md` 索引；紧凑时间戳 `vYYYYMMDD[HH[MM[SS]]].txt`/连字符等价与冲突后缀；`logs/.gitignore` 契约；不混入临时产物 | simple库全部 + tag 报告四步生命周期：写 `logs/**` → 提交并打 tag → 独立清理提交删除工作区副本 → 用 `git show <tag>:<path>` 读取；`logs/<tag>/**` 在 tag 后不留副本；历史日志只读保留原文 | `git ls-files logs`、`logs/AGENTS.md`、`form-audit.sh` 的 `LOG_*`、`git show <tag>:<path>` |
| 9 | data 与缓存/凭据 | `data/` 仅跟踪 `.gitignore`、`AGENTS.md`、`README.md`；根与 `data/.gitignore` 双层忽略；`data/cache/**` 零例外；不提交凭据/环境导出/shell 快照 | simple库全部 + 跨目录单一权威实体（`data/**` 文档→`docs/data/`、运行记录→`logs/data/`、张量→`data/logs/`、Office→`data/docs/`）；自包含构建/三方树整体保留；禁止 `git add -f` 绕过 | `git ls-files -- data`、`form-data-tracking-check.sh`、`form-audit.sh` 的 `TRACKED_DATA_CONTENT`/`DATA_*`、凭据扫描 |
| 10 | 测试 | 测试与实现同目录或功能目录，`*.test.sh`/`*.test.py` 命名；入口默认值完整可直接运行；改动有定向回归 | simple库全部 + 正式发行测试端口（随包发行、安装态可运行）与非正式套件（仅源码 checkout）分层；无互相 import；生产代码不 import 测试；`TEST_LOCATION` 精确豁免；打包正/负向闸门 | `git ls-files` 测试清单、`form-audit.sh` 的 `TEST_LOCATION`、运行定向测试与主入口 |
| 11 | 打包/发布 | 无发布入口时不适用并写明；存在 `setup.py`/`pyproject.toml` 时按发布文件规则检查 | 根 `.gitignore`=`*`+扩展白名单+`.*` 且每个发布文件显式 `!` 行（顺序正确、禁止广域 `!*.toml`/`!*.yaml`）；`MANIFEST.in` 自包含元文件/源码/构建入口、prune 非正式测试与证据目录、global-exclude 二进制/缓存/`AGENTS.md`；sdist 闸门（无非正式测试/二进制/`SOURCES.txt` 无 `/home/`、正式测试端口随包发行、`twine check`）；发布台账 `logs/vYYYYMMDD.txt`；多远端推送与四端 commit 核验 | `git check-ignore -v --no-index`、`python -m build --sdist` + `tar tzf`/`SOURCES.txt` 检查、发布检查脚本、发布台账 |
| 12 | refer 与 Git 交付 | `refer/git-rep/<name>` 为 submodule（模式 `160000`）、`.gitmodules` 有 path/url、`refer/git-rep/README.md` 有来源/用途/致谢、分析文档在 `refer/git-rep/docs/`、子库工作树只读；显式路径暂存（禁止 `git add -A`/`git add .`）；`git diff --check`；数据边界与大文件闸门；标签只作版本引用，禁止 force push/改写已推送标签 | simple库全部 + 多远端（主远端/发布镜像/自动镜像）核验与镜像延迟处理；标签链自检；发布批次提交消息与验收提交对齐 | `git ls-files -s -- refer/git-rep`、`git submodule status`、`form-large-files-check.sh`、`tag-chain.sh --check`、`git diff --check` |

## 2. Step 2 强制覆盖表

每次 `~form` 的 Step 2 在终端输出并在最终报告复述以下覆盖表（12 行缺一不可）：

```text
维度 | 适用（simple/complex） | 证据（命令+输出 或 文件:行号） | 结论（通过/整改/不适用） | 处理
1 目录与根文件 | simple+complex | <命令/输出> | <...> | <...>
2 命名与标签边界 | simple+complex | ... | ... | ...
3 代码注释与 docstring | simple+complex | ... | ... | ...
4 README | simple+complex | ... | ... | ...
5 docs 与 RTD | simple+complex（RTD 按实际站点） | ... | ... | ...
6 skills | simple+complex（无技能目录写不适用理由） | ... | ... | ...
7 各类接口 | simple+complex | ... | ... | ...
8 logs 与报告生命周期 | simple+complex | ... | ... | ...
9 data 与缓存/凭据 | simple+complex | ... | ... | ...
10 测试 | simple+complex | ... | ... | ...
11 打包/发布 | simple库按实际；complex库必须 | ... | ... | ...
12 refer 与 Git 交付 | simple+complex | ... | ... | ...
```

规则：

1. 每行必须给出**本次会话运行过**的命令输出或 `文件:行号` 证据，不得只写“已检查”；
2. 不适用项必须写明理由（如“本库无 RTD 站点”“无发布入口”），不能留空或跳过；
3. `form-audit.sh` exit 0 只代表确定性基线通过，不能替代第 3–7、10–12 维的语义检查；
4. simple库与complex库都执行适用维度；complex库专属项不适用时按第 2 条写明，不得反向
   用“simple库”为由省略第 4–7、10、12 维；
5. 整改项完成后更新结论与证据，最终报告汇总 `覆盖 12/12`。

## 3. 各维度检查配方

- **1 目录/根文件**：`git ls-files | cut -d/ -f1 | sort -u`；对照根白名单；根入口例外逐条
  给理由；`git check-ignore -v --no-index <发布路径>`。
- **2 命名/标签**：`form-audit.sh --root .` TSV；`git grep -nE '\b(stab|dev|bug|test)[0-9]+(_[0-9]+)*\b'`；
  公开接口/对象语义命名人工判定并写入冲突表。
- **3 注释/docstring**：对改动文件与核心模块抽样运行 `grep -n`/阅读；complex库检查是否混入
  中文注释（历史只读例外登记）；确认 docstring 含契约/单位/布局/失败模式，跨文件同步点有
  `ALGORITHM-NOTE`。
- **4 README**：`wc -l README.md`、`grep -nE '^#{1,3} ' README.md`、检查语言切换链接、开发
  章节是否在末尾、命令能否执行、链接是否存在。
- **5 docs/RTD**：`comm -23 <(git ls-files docs | ...) <(docs/AGENTS.md 索引)` 查未索引文档；
  有 `docs/<lang>/.readthedocs.yaml` 时核对 15 文件结构与七个 caption，跑双语言
  `sphinx -b html -W` 与示例门，检查版本同步点与 `docs/.gitignore`。
- **6 skills**：`for d in skills/*/; do [ -f "$d/SKILL.md" ] && [ -f "$d/AGENTS.md" ] || echo "$d"; done`；
  核对 `skills/AGENTS.md` 表行数与目录数、frontmatter `name`、references/scripts 指针覆盖；
  有镜像时运行 `tools/configure-check.sh`。
- **7 接口**：`git grep -nE 'getopts|getopt|argparse|--help|usage|USAGE|__all__' -- <接口层>`；
  对关键 CLI 运行 `--help` 或错误参数，核对退出码；complex库核对 C ABI 头与 Python 定义
  字段同步、状态枚举与退出码表。
- **8 logs**：核对 `logs/AGENTS.md`、`logs/.gitignore`、时间戳命名；complex库检查 tag 后
  `logs/<tag>/**` 是否残留、用 `git show <tag>:<path>` 验证归档可读。
- **9 data**：`git ls-files -- data`；运行 `form-data-tracking-check.sh --root . --quiet`；
  检查缓存忽略与凭据扫描。
- **10 测试**：列出 `*.test.sh`/`*.test.py`/`testing/**`；确认命名与位置；运行本次改动
  相关测试与主入口冒烟。
- **11 打包**：存在 `pyproject.toml`/`setup.py`/`MANIFEST.in` 时执行发布闸门清单；无发布入口
  时记录“不适用：无发布入口”。
- **12 refer/Git**：`git ls-files -s -- refer/git-rep`（期望 `160000`）、`.gitmodules`、
  `refer/git-rep/README.md`；`git diff --check`；`form-large-files-check.sh`；`tag-chain.sh --check`。

## 4. 常见漏检与反模式

- 只运行 `form-audit.sh` 并看到 exit 0 就宣称 `~form` 完成；
- 因 simple库而跳过 README、docs、skills、代码注释、接口与测试检查；
- 只数技能目录数量，不读 `SKILL.md`/`AGENTS.md`/references 读取分支与 frontmatter；
- 只检查 README 是否存在，不检查用户契约首屏、开发材料后置、双语与链接；
- 只检查 RTD 配置文件存在，不跑 `-W`/示例断言/双语围栏/版本同步点；
- 接口只看文件名，不检查 `--help`、退出码、公开导出、ABI 字段同步与布局契约；
- 把“用户（user）”与“开发者（developer）”混用；把 complex库写回“大型库/复杂库”等
  非约定术语；
- 只在最终报告末尾口述“已覆盖”，没有 Step 2 覆盖表与逐行证据。

## 5. 与 `form-audit.sh` 的职责边界

`form-audit.sh` 提供可确定性复现的基线信号：`README_MISSING`、`README_EMPTY`、
`DOC_INDEX_MISSING`、`RTD_CONFIG_LAYOUT`、`RTD_DOCS_IGNORED`、`RTD_SOURCE_MISSING`、
`SKILLS_INDEX_MISSING`、`SKILL_FILES_MISSING`、`SKILL_NAME_MISMATCH`、`UNLISTED_TOP_DIR`、
`FILE_UPPERCASE`、`TAG_NAME_IN_PATH`、`DOC_EXTENSION`、`LOG_*`、`DATA_*`、`TEST_LOCATION`、
`REFERENCE_*`、`INLINE_URL_CREDENTIALS` 等。注释语义、README 内容质量、接口契约、RTD 构建门、
版本同步与发布台账属于人工检查维度，必须由覆盖表记录证据，不能等待脚本报错。
