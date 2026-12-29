# form 文档、README、Read the Docs 与注释规范

本文件固化文档层约定：注释与文档的语言分层、README 用户契约结构、Read the Docs/Sphinx
多语言站点配置与构建门。文中两个角色严格区分：

- **用户（user）**：通过安装后的发布包、CLI 或公开入口使用本项目的人与程序；只阅读 README 与
  文档站点的用户页，不依赖源码检出、`skills/` 或 `logs/`。
- **开发者（developer）**：阅读、修改和维护源码、技能、文档及构建流程的人类开发者与后续
  agent；阅读代码注释/docstring、`docs/`、`logs/`、`skills/`。

本 skill 其余章节中的“用户明确规则/用户要求”指发出任务的调用方，不指项目发布包用户（user）。
优先级仍为：任务明确指令 > 目标库已有特化规则 > 本文件通用规则 > 上游经验。

## 0. 读取分支

任务涉及 README 编写或审计、Read the Docs/Sphinx 文档站点、代码注释或 docstring 语言规范、
`docs/` 与 `skills/`/`logs/` 的文档分层时读取；纯目录/命名整改不强制读取。

## 1. 注释与文档语言分层

| 对象 | 语言 | 面向 | 说明 |
|---|---|---|---|
| 第一方代码注释与 docstring（包源码、C++/CUDA、根脚本） | 规范英文（complex库） | 开发者（后续 agent 与人类开发者） | 新增或修改代码不写中文注释；触碰到的既有中文注释改为英文 |
| `docs/**`、`logs/**`、`skills/**` 正文 | 中文为主 | 开发者 | 历史日志原件可保留原文，按只读存档处理 |
| `README.md`/`README.zh-CN.md`、Read the Docs `docs/<lang>` | 中英文并行 | 用户（发布包/公开入口使用者） | 两侧结构对应，围栏块与命令保持一致 |

- 注释/docstring 记录接口契约、不变量、张量/数据布局、单位与边界条件、失败模式与跨文件同步点，
  不逐行复述代码；共享协议点（如 C ABI 字段与 Python 定义）用带日期的
  `ALGORITHM-NOTE (YYYY-MM-DD)` 头部块标注同步对象与字段含义。
- 语言混杂是审计项：抽样或 `grep` 检查新改代码；既有历史文件登记为只读例外，不在格式批次里
  批量重写。

## 2. README 约定

- 双语成对：`README.md` + `README.zh-CN.md`（或 `README.<lang>.md`），顶部互为语言切换链接，
  中英章节顺序对应。
- **第一屏是用户契约，开发材料后置**：
  1. 项目名、一句话定位与运行模型；
  2. 平台/内核能力表；
  3. 致谢（Acknowledgements）：参考代码、上游仓库、开源依赖前置列出；
  4. 安装与验证：`pip install` 或构建入口 + 自检命令，说明 `SKIP` 与 `FAIL` 语义；
  5. 根入口/API 表与最小可运行示例；
  6. 输入输出布局或关键契约；
  7. 退出状态/状态码表与常见报错 → 处置；
  8. 文档链接、仓库/平台表、许可证；
  9. `## For developers`（或同义章节）置于文末：源码构建、`docs/dev`、`skills/`、`logs/`、
     测试目录；不把开发细节放进首屏。
- README 只保留稳定用户契约与入口指针；完整说明、报告、历史数据放 docs 站点或 `docs/`，避免
  双源全文复制。常见问题区写“可观察症状 → 原因 → 处置”，并记录跨运行对比条件（如必须使用同一
  输入源）。
- 审计：双语结构对齐、链接目标存在、状态语义与程序退出码一致、版本号与打包元数据一致。

## 3. Read the Docs / Sphinx 文档站点

### 3.1 配置布局

- 每个语言一份独立 Sphinx 源：`docs/<lang>/.readthedocs.yaml`、`conf.py`、`index.rst`、
  `requirements.txt`、页面 `.md`（正文 MyST Markdown）与 `guide/*.py` 源码检出脚本。
- 仓库根不设 `.readthedocs.yaml`（per-language 约定）；两者并存会造成配置分叉，按冲突处理。
  RTD 网页里按语言选择配置文件、添加翻译语言与触发构建属于仓库外步骤，交付时列为外部未验证项。
- 站点 slug 按项目自身命名确定，不照搬其他项目的历史替代名（某项目 slug 带连字符只因原名被
  占用）。
- 站点视角是已安装包：用户入口只用公共 API 或 `python -m` 入口；不把仅源码 checkout 才有的
  `testing/` 目录写成用户入口，确需源码仓库的段落显式标注。
- Sphinx locale（如 `language = "zh_CN"`）与 RTD 翻译 URL slug（如 `zh-cn`）是两个命名空间，
  不能互换。

### 3.2 站点结构范例（PyQCU）

PyQCU 的 RTD 站点是 per-language 双站结构的参考样板（MIT，commit `404fc2d9…`）。其他库可
按自身领域拆页，但 per-language 双站、固定配置形态与构建门照用：

- 两套独立 Sphinx 源 `docs/en/` 与 `docs/zh/`；每侧 15 个跟踪文件：`.readthedocs.yaml`、
  `conf.py`、`index.rst`、`requirements.txt`、七节页面各一页（`acknowledgements.md`、
  `overview.md`、`quickstart.md`、`core.md`、`auxiliary.md`、`install.md`、
  `supplement.md`）与 `guide/` 下 4 个源码检出脚本（`production.py`、`mrhs.py`、
  `native_mg.py`、`root_facades.py`）。
- 七节顺序固定为：致谢、概括、快速开始、核心功能、辅助功能、安装与排错、补充；每节一个
  页面，中英 `index.rst` 用七个对应 caption 的 `toctree` 按同一顺序串起：

```rst
.. toctree::
   :maxdepth: 2
   :caption: Acknowledgements

   acknowledgements
```

  caption 依次为 `Acknowledgements`、`Overview`、`Quick Start`、`Core Features`、
  `Auxiliary Features`、`Installation & Troubleshooting`、`Supplement`（中文侧为 `致谢`、
  `概括`、`快速开始`、`核心功能`、`辅助功能`、`安装与排错`、`补充`）。
- `index.rst` 只放站点标题、一句定位、`pip install <pkg>` 代码块和七个 toctree，不重复正文。
- `conf.py` 字面量配置：`project`、`copyright`、`author`、`version = "0.1"`（次版本）、
  `release = "<补丁版本>"`（如 `"0.5.3"`）、`extensions = ["myst_parser"]`、
  `source_suffix = {".rst": "restructuredtext", ".md": "markdown"}`、`master_doc = "index"`、
  `html_theme = "sphinx_rtd_theme"`、`exclude_patterns = ["_build"]`；中文侧追加
  `language = "zh_CN"`、`html_search_language = "zh"`、`project = "<项目名>（中文文档）"`。
- `requirements.txt` 两侧一致：`sphinx>=7`、`sphinx-rtd-theme>=2`、`myst-parser>=2`。
- `.readthedocs.yaml` 两侧只换路径：`version: 2`、`build.os: ubuntu-24.04`、
  `build.tools.python: "3.12"`、`sphinx.configuration: docs/<lang>/conf.py`、
  `python.install.requirements: docs/<lang>/requirements.txt`、`submodules.exclude: all`。
- 页面正文是 MyST Markdown；正文只以根门面/根辅助函数为用户端口，`guide/*.py` 保留为源码
  检出脚本；站点视角是 `pip install` 后的已安装包，不引用仅 checkout 可用的 `testing/`。
- 自检：`git ls-files docs/en docs/zh | wc -l` 每侧应为 15（PyQCU 当前共 30）；线上地址为
  `https://<slug>.readthedocs.io/en/latest/` 与 `/zh-cn/latest/`。

### 3.3 `docs/.gitignore` 与放行

- 规范形态是“默认跟踪、只挡构建输出”：仅 `_build/`。
- 若必须使用 `**/` + 逐语言否定，每个 `docs/<lang>/` 必须成对写入 `!<lang>/`、`!<lang>/**`；
  漏一对会让整棵语言目录静默丢失，RTD 看到的是没有文档的仓库。
- 新增语言先补否定规则再 `git add`；用 `git check-ignore -v --no-index <path>` 证明源文件未忽略、
  `_build` 被忽略。

### 3.4 `conf.py` 与依赖

- `conf.py` 不得 import 项目包：构建机可能没有 GPU/原生库，也不应安装包；`project`、`version`、
  `release` 写为字面量。
- 显式声明 `extensions`、`source_suffix`、`master_doc`、`html_theme`、`exclude_patterns`。
- 各语言 `requirements.txt` 锁定一致下限（如 `sphinx>=7`、`sphinx-rtd-theme>=2`、
  `myst-parser>=2`），避免只在一侧出现的 `-W` 警告。

### 3.5 本地构建门（每次改 docs 必跑）

```bash
python -m sphinx -b html -d data/release_check/doctrees-en -W docs/en data/release_check/sphinx-en
python -m sphinx -b html -d data/release_check/doctrees-zh -W docs/zh data/release_check/sphinx-zh
```

- 每条命令 exit 0 且输出目录生成 `index.html`；`-W` 把警告变错误。doctrees/输出放 `data/` 等
  忽略目录，不写进 `docs/`（否则被当成源文件）。
- 文档示例门：每个 python 围栏块必须含 `assert `，或显式标注 `# docs-skip` / `# pseudo-code`；
  同页块共享命名空间按页内顺序执行；示例为可直接复制运行的完整脚本，开头集中可调参数；不得用
  `# docs-skip` 掩盖真实失败，交付时同时报告 `ok/skipped/failed` 三个数字。
- 双语围栏逐字节一致：只翻译围栏外说明文字，围栏内注释和命令也是被比较的字节。

### 3.6 版本同步点（发布版本变更同批修改）

| 位置 | 要求 |
|---|---|
| 打包元数据（`pyproject.toml`/`setup.py`）与包 `__version__` | 与发布版本一致 |
| `docs/{en,zh}/conf.py` | `release` 带补丁号，`version` 为次版本 |
| 概览页（`overview.md`） | 写明本版本号 |
| 安装页（`install.md`） | 版本断言随发布更新；漏改会让示例门直接失败 |

用 `rg -n '<ver>' <相关路径>` 复核；历史性能行里的旧 tag/版本不跟着改。

### 3.7 站点内容与线上验证

- 性能/证据页每行同时给出平台（设备/CPU/GPU 与架构）、格点与精度、后端与求解器、线程/MPI
  布局、结果（时间 + 迭代数 + 真残差）、比较值、来源与复现条件；缺项不进表。历史行显式标
  Historical 与所需 tag；不同硬件/窗口的绝对值不得合并成加速比；保留不利结果。
- 线上判定按页检查 `<title>`、该页独有章节名与版本号，不能只看根页 200 或整页 grep 版本；
  重建有分钟级延迟，不同页可能短暂停在不同版本。
- RTD 构建 `success=false` 且 `duration=0` 先查 tracked revision 是否缺 `.readthedocs.yaml` 或
  `docs/.gitignore` 忽略了语言目录（先看 `git ls-files` / `git check-ignore`），不要先怀疑
  Sphinx；无 API token 不能 CLI 触发构建，不要伪造构建结果。

## 4. 审计清单

1. 抽样/`grep` 检查新改代码注释语言与 docstring 质量；历史中文注释登记例外。
2. 核对 `README.md` 与 `README.zh-CN.md` 的语言切换、章节对应与状态语义。
3. 核对 RTD 配置布局（per-language 或根配置二选一）、站点结构（七节页面与 `index.rst`
   caption 顺序、每侧 15 个源文件）、`docs/.gitignore` 放行/忽略、`conf.py` 字面量与依赖锁定。
4. 运行双语言 `sphinx -W` 与文档示例门，记录 `ok/skipped/failed`。
5. `rg` 核对版本同步点；外部 RTD 网页步骤列为未验证。

`form-audit.sh` 的确定性基线信号：`README_MISSING`（根 README 缺失）、
`RTD_CONFIG_LAYOUT`（根与 per-language 配置并存）、`RTD_DOCS_IGNORED`（RTD 源文件被
gitignore 忽略）；`docs/<lang>/` 在存在 `.readthedocs.yaml` 时视为站点源目录，不再报
`DOC_EXTENSION`。

## 5. 来源与证据

- 上游：PyQCU，MIT License，提交 `404fc2d9f83d6d9ad63b38d388f18a73295e41ef`
  （`/home/zhangxin/PyQCU`，2026-12-24）。
- 注释语言分层：`AGENTS.md:61`；docstring/头部协议注释样例：`pyqcu/cann/__init__.py:1-11`、
  `pyqcu/_mrhs.py:2-30`、`cpp/cuda/qcu/include/define.h:8-30`。
- README 结构：`README.md:1-347`、`README.zh-CN.md:1-330`、
  `skills/pyqcu-form/SKILL.md:73-96`。
- RTD：`docs/AGENTS.md:27-43`、`docs/en/.readthedocs.yaml:1-16`、`docs/{en,zh}/conf.py`、
  `docs/{en,zh}/index.rst:1-65`、`docs/.gitignore`、`skills/pyqcu-docs/SKILL.md:39-89`、
  `skills/pyqcu-docs/references/readthedocs-release.md:17-260`、
  `skills/pyqcu-form/references/packaging-delivery.md:21-98`。
