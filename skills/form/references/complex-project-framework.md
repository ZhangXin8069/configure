# complex库整体框架约定

本文件整理complex库（库名含大写、C++/Python/Bash 等多语言）的整体框架经验：顶层与根文件
白名单、跨目录单一权威实体、docs/logs/tag 报告生命周期、测试端口分层、sdist 打包与发布、
技能索引计数和审计豁免登记。通用命名仍以 `naming-and-layout.md` 为准，本文件只补complex库
框架级约定。

## 0. 读取分支

complex库任务，或任务涉及 `docs/`/`data/`/`logs/`/测试目录归属、tag 报告归档、发布包/sdist
内容、根 `.gitignore` 白名单、技能索引计数与审计豁免登记时读取；simple库目录/命名整改不读。

## 1. 顶层结构与根文件白名单

- 顶层目录只允许本库包根（小写库名）、`cpp`、`data`、`docs`、`logs`、`refer`、`skills`（以及
  已登记的专项功能树）；根文件只允许 `AGENTS.md`、`.gitignore`、`LICENSE`、`README.md`、
  `README.<lang>.md`、构建/安装入口脚本、`env.sh`、`setup.py` 等。
- 根入口例外只在工具强制要求时登记：`pyproject.toml`（PEP 517/518/621 构建入口与元数据，
  setuptools 只认仓库根）、`MANIFEST.in`（sdist 清单）。每个根文件例外写明理由并进入根
  `AGENTS.md` 白名单。
- 采用 per-language RTD 配置时，仓库根**不设** `.readthedocs.yaml`；根配置会改变 RTD 读取
  路径，与 `docs/<lang>/.readthedocs.yaml` 并存按格式冲突处理。

## 2. 跨目录单一权威实体

同名资产只保留一个规范目录实体，不建软链接、不做嵌套归档副本；跨目录提升时保留来源语义：

| 资产 | 规范位置 |
|---|---|
| `data/**` 内的 `.md`/`.pdf`/`.tex` 文档 | `docs/data/` |
| `data/**` 内的 JSON/日志/TSV/TXT 运行记录 | `logs/data/` |
| `logs/**` 内的 `.h5`/`.npz`/`.npy`/`.pt` 张量与 cache | `data/logs/` |
| Office 文件及非文档资源 | `data/docs/` |
| `logs/**` 或第一方 `data/**` 内仍需维护的测试/脚本 | 测试树（如 `pyqcu/testing/**`） |
| 正式发行测试端口 | 包内正式测试目录（如 `pyqcu/test/**`） |

- `docs/` 顶层只保存正式独立文档（md/tex/pdf/图片及登记的解包 Office 资产）；交互草稿、
  LaTeX 辅助文件、逐页渲染目录、会话与可再生缓存直接删除。
- `AGENTS.md` 和 `.gitignore` 是目录元数据，始终留在所属目录，不参与内容迁移。
- 自包含构建/安装/虚拟环境树、第三方源码树和解包 Office 资源按目录整体保留，不递归拆散。

## 3. 日志与 tag 报告生命周期

- `logs/**` 只保存当前任务尚未形成 tag 归档的日志、图表与阶段报告。
- tag 报告固定四步生命周期：
  1. 在当前任务写入 `logs/**` 并完成验证；
  2. 把报告纳入待归档提交并创建对应 tag；
  3. 在**后续独立清理提交**中删除工作区报告副本；
  4. 后续引用用 `git show <tag>:<path>` 或临时 worktree，不恢复永久副本。
- 删除不能与 tag 指向的归档提交合并（否则 tag 中不含报告）；`logs/<tag>/**` 在 tag 后仍留
  工作区即格式冲突；报告尚未进 tag 时先提交并打 tag，再执行删除。
- `docs/**` 保留正式文档与带明确状态/日期的时点证据（未打 tag/特定工作树），不能升级为永久
  结论；活跃草稿与任务计划不留在 `docs/`。历史日志原件按只读存档保留原文。

## 4. 测试端口分层（正式 / 非正式）

测试代码按“是否随发行包交付”划分，不按文件新旧划分：

| 端口 | 规范位置 | 交付属性 | 内容边界 |
|---|---|---|---|
| 正式快速端口 | 包内正式测试目录（如 `pyqcu/test/**`） | 随 sdist/wheel 发行；安装态可运行 | 公共导入/标准库入口、声明式用例与 runner；不 import `pytest`，不放 `test_*.py` |
| 非正式套件 | 独立测试树（如 `pyqcu/testing/**`） | 仅源码 checkout；打包时排除 | 集成/回归/性能/外部库矩阵与历史资产；可用 pytest |

- 两个方向都不得互相 import；生产模块不得 import 测试端口。
- 新增正式用例只进正式端口；complex库的 `TEST_LOCATION` 审计只豁免正式测试树之外的约定位置，
  豁免范围精确登记，不整体关闭。
- 打包闸门需同时有负向（非正式套件不进包）与正向（正式测试端口随包发行）检查。

## 5. 打包与 sdist 交付

### 5.1 根 `.gitignore`：`*` + 扩展白名单 + `.*`

- 顺序即语义：先 `*` 全忽略，再逐条放行无扩展名文件与扩展白名单，随后 `.*` 忽略隐藏文件/
  目录，最后是发布文件放行块与 `*.egg-info/`、`build/`、`dist/` 忽略。
- 因为第 1 条是 `*`，**每个发布文件都要显式 `!` 放行**：`!pyproject.toml`、`!MANIFEST.in`、
  `!docs/<lang>/.readthedocs.yaml`、`!docs/<lang>/**` 等；隐藏配置的放行必须排在第 4 节 `.*`
  之后，否则仍被隐藏规则忽略。
- 禁止 `!*.toml`/`!*.yaml` 这类广域放行（会拉进本机配置、缓存元数据与未来所有同名文件，
  失去逐条登记检查点）；新增发布路径新增一条精确 `!` 行并登记理由。
- 更深的 `docs/.gitignore` 优先级更高：根 `!docs/en/**` 会连带放行 `_build/**`，必须由
  `docs/.gitignore` 的 `_build/` 兜住。

### 5.2 sdist 清单（`MANIFEST.in`）

- 元文件自包含：`LICENSE`、`README.md`、`README.<lang>.md`、`pyproject.toml`、`setup.py`、
  `MANIFEST.in`。
- 纳入根构建/安装入口脚本与构建树（Python 源码含 Cython `*.pyx`/`*.pxd`、C++/CUDA 构建树）。
- `prune` 非正式测试树、`build`、`dist`、`data`、`docs`、`logs`、`refer`、`skills`。
- `global-exclude` 二进制（`*.so`/`*.o`/`*.pyc`/`*.pyd` 等）、缓存（`__pycache__`、
  `*.egg-info`）、构建残留与 `AGENTS.md`。
- 验证不变量：sdist 不含非正式测试/二进制，`SOURCES.txt` 不含 `/home/`（绝对路径泄漏），
  正式测试端口逐文件在包内，`twine check` 通过，发布检查脚本离线全过。

### 5.3 发布台账与多远端

- 发布台账写入 `logs/vYYYYMMDD.txt`：Scope / Files changed / Artifact（大小、sha256、
  twine check、sdist 内容统计）/ Build & install evidence / 验证格点与结果 / Release gate
  （条目数与通过数）/ 传播状态 / Next steps。凭据只写名称，不写值或 token。
- 多远端时明确主远端与发布镜像（例如 GitLab 主开发 + Gitee 国内发布、GitHub 自动镜像）：
  推主远端与发布镜像，不直接推自动镜像；用 `git ls-remote` 核对各端同一 commit，镜像延迟
  需间隔重查，不得据此改推镜像或改写历史；禁止 force push，不改写/删除已推送标签。

## 6. 技能索引与计数

- 新增技能一次落齐：技能目录（小写连字符）、`SKILL.md`（frontmatter `name` 与目录名一致、
  description 写触发条件、单一 H1、<500 行）、`AGENTS.md`（首行 `# AGENTS.md — <技能名>`、
  简短并提及 `SKILL.md`）、`skills/AGENTS.md` 技能表行与两处计数
  （`当前 N/N`、`## 技能表（N/N）`），以及根 `AGENTS.md` 的技能数量。
- `references/`、`scripts/`、`assets/`、`evals/` 下的每个文件都必须在 `SKILL.md` 或
  `AGENTS.md` 写明读取分支/用途，否则按 `POINTER` 类问题处理。
- 只在确实增删技能时改计数；仅新增 reference 不改计数。

## 7. 审计豁免登记

- 先判断是资产本身合法还是布局真违规；只有前者才登记例外。
- 例外精确到 `severity:rule:path` 或限定在同一目录树的前缀，并在分支内注释记录证据
  （哪些文件、为什么不能改名）；不改历史豁免、不整体 `--exclude`、不关闭审计。
- 新增豁免后重跑审计并记录 `PASS` 与豁免计数；根 `AGENTS.md` 托管块中的豁免计数由
  同步脚本维护，不手改。
- 典型合法豁免：RTD 站点固定文件名（`docs/<lang>/conf.py`、`index.rst`、`requirements.txt`、
  `.readthedocs.yaml`）、解包 Office 资产目录、技能自带且由技能 `AGENTS.md` 固定入口的
  定点回归脚本。

## 8. complex库 form 巡查与验证入口

1. 只读盘点：根文件白名单、跨目录重复实体、`logs/<tag>/**` 残留、测试端口归属、打包
   `.gitignore`/`MANIFEST.in`、技能索引计数、既有豁免登记。
2. 基线验证：`bash -n <changed-shell-scripts>`、Python `py_compile`、结构审计、技能/文档引用
   检查、`git diff --check`。
3. 发布批次追加闸门：`git check-ignore -v --no-index` 核对发布路径；构建 sdist 后检查排除项、
   正式测试端口与 `SOURCES.txt`；运行离线发布检查并在台账记录条目数与通过数。
4. 全量测试可能依赖 GPU/MPI/外部库或大数据；不满足设备条件时记录未运行原因，但纯格式改动
   仍必须完成审计、shell 语法、定点回归和旧引用清零检查。

## 9. 来源与证据

- 上游：PyQCU，MIT License，提交 `404fc2d9f83d6d9ad63b38d388f18a73295e41ef`
  （`/home/zhangxin/PyQCU`，2026-12-24）。
- 根白名单与框架：`AGENTS.md:227-290`、`skills/pyqcu-form/SKILL.md:25-71`。
- 目录单一权威实体与测试端口：`docs/ORGANIZATION.md:1-83`。
- 日志/tag 生命周期：`logs/AGENTS.md:1-16`、`docs/AGENTS.md:150-163`。
- 打包与 Git 交付：`skills/pyqcu-form/references/packaging-delivery.md:21-250`。
- 技能索引计数与豁免登记：`skills/pyqcu-form/references/packaging-delivery.md:202-233`。
