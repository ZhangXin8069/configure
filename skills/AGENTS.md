# AGENTS.md — skills 技能目录

agent 技能库。每个技能一个子目录，内含 `SKILL.md`（frontmatter + 正文）。输入形如 `{~skill-name}` 时执行 `skills/skill-name` 对应技能。

## 参考文件

- `analy/references/analysis-framework.md`：具体工作主题的代码/物理 15 步分析框架。
- `analy/references/report-guide.md`：分析报告主线、色彩、防溢出、交付检查与示例。
- `form/references/naming-and-layout.md`：语言/构件命名矩阵、simple库与complex库规则、目录白名单。
- `form/references/scope-coverage.md`：simple库/complex库 12 维作用域覆盖矩阵、Step 2 强制覆盖表与检查配方。
- `form/references/observed-conventions.md`：固定明文快照中可直接验证的多语言格式规则。
- `form/references/source-snapshots/README.md`：四个范例 URL 的提交、明文快照、排除项与哈希索引。
- `form/references/git-artifacts-and-workflow.md`：交付目录、任务清理、Git 流程和本地特化模板。
- `form/references/documentation-and-comments.md`：注释/文档语言分层、README 用户契约结构、Read the Docs/Sphinx 站点配置与构建门。
- `form/references/complex-project-framework.md`：complex库根文件白名单、docs/logs/tag 生命周期、测试端口分层、sdist 白名单与打包闸门、技能索引计数与审计豁免登记。
- `form/scripts/form-audit.sh`：只读的仓库路径布局与命名基线审计。
- `form/scripts/form-snapshot-verify.sh`：离线快照完整性、排除项和符号链接校验。
- `form/scripts/form-scripts.test.sh`：审计脚本与快照校验脚本的合成仓库自测。
- `conf-refer-skill/scripts/find-refer-skills.py`：只读发现 `refer/git-rep/**/*skills` 外部技能，处理嵌套目录、同名、镜像、符号链接边界、frontmatter 控制字符与关键词匹配。
- `conf-refer-skill/scripts/find-refer-skills.test.sh`：外部技能发现脚本的离线回归入口；具体用例位于同目录 `find_refer_skills_cases.py`。
- `rule/references/process-and-resources.md`：进程预算、共享环境限流、调度作业资源规格校准与终止流程。
- `rule/references/conditional-delivery.md`：条件式自动提交、推送和非破坏性标签闸门。
- `rule/references/extracted-rules.md`：从本目录其他技能抽取并统一后的治理规则映射。
- `rule/scripts/run-guarded.sh`：长任务硬超时、心跳、进度新鲜度检查和终止守卫。
- `rule/scripts/run-guarded.test.sh`：进程守卫的自然退出、超时、长任务进度门和停滞判定回归。
- `tag/references/tag-operations.md`：Git 标签创建、查询、删除、改写与区间操作的详细命令。
- `up/references/awesome-opencode.md`：opencode 生态精选索引（官方/插件/主题/agent/资源），供 up 差距分析与候选发现使用。
- `monitor/references/adapters.md`：通用适配器契约，以及本地进程/调度器/服务/数据/CI 探针与状态映射。
- `monitor/references/djob.md`：djob 调度器适配器示例（`djob`/`dsub`/`dkill`、列与截断名、资源限制与证据）。
- `monitor/references/reading-output.md`：monitor check due、`shell_output` 的 `wait` 三态、offset 续读与不可信输出。
- `monitor/references/patterns.md`：all-targets 哨兵、single-target 状态转移、数据进度、换班与重复监控。
- `monitor/references/troubleshooting.md`：探针空结果、挂起、`maxDuration`、stderr 污染、注入与误读。
- `monitor/templates/monitor_command.md`：`monitor_command` 参数、预算关系、通用模板与停止方式。
- `monitor/scripts/poll_jobs.sh`、`monitor/scripts/wait_all_jobs.sh`、`monitor/scripts/watch_job.sh`：djob 适配器只读脚本模板（示例，不代为执行）。
- `monitor/scripts/monitor-scripts.test.sh`：上述 djob 适配器脚本的离线回归入口（伪 `ssh`，覆盖参数校验、哨兵、排除过滤、SSH 失败、超时封顶与 `STOPPED` 挂起语义）。
- `screen/scripts/screen-keepalive.test.sh`：screen 保活脚本离线回归（伪 `screen`，覆盖完整目标解析、Detached、二级提示符 `>`、无效字节清洗与参数校验）。

## 技能执行公共契约（低 token 版）

各 `SKILL.md` 只写技能特有的决策、动作和验收条件；不要复制本节。每次执行按以下顺序：

1. 首步用当前运行器提供的任务跟踪机制建立按依赖排序、可独立验证的 TODO；每完成一项立即更新，收尾核对。
2. 不创建或读取技能过程记录文件；仅按需预读当前目录首个说明文件前 40 行与首个 agent 目录顶层最多 10 项，不递归、不重复读取。
3. 仅加载当前任务需要的技能和 `references/`；简单单步任务不启动 `auto/all` 链，编排技能向子技能只传任务摘要。
4. `log` 为常驻辅助技能：当前任务用户未明确关闭日志时，加载任一所选技能（包括单独调用其他技能）都同时加载 `log`，并在阶段成果、一般记录或任务完成门控点按其规范归档；用户明确说“不记录日志”“关闭 log”等时，仅对该任务禁用。常驻不等于逐命令创建日志。
5. `rule` 为常驻辅助技能：用户未明确关闭时，它随任一技能在进程启动、长任务监控、共享/调度资源分配和阶段 Git 交付门控点生效；普通短查询不创建记录。`rule` 的条件式自动交付是用户明确授予的非破坏性例外，其他提交、推送和打标仍按对应技能边界执行。
6. 有 Git 工作树且有本次文件改动时，先 `git diff --check` 并定向复查；默认不自动暂存、提交或推送，满足 `rule/references/conditional-delivery.md` 全部闸门时可自动提交、推送并创建非破坏性标签；无 Git 或无改动立即跳过。
7. 两处落点唯一：agent 运行时信息（run、manifest、state、事件、缓存）只写 `AGENT_DATA_DIR`（默认 `<configure 部署根>/data`）；临时文档、日志、代码、脚本与数据缓存只写当前工作目录 Git 根的 `data/`（默认 `data/tmp/`，运行时 `AGENT_SCRATCH_ROOT`，`AGENT_SCRATCH_DIR` 可覆盖）。后者等同 `/tmp`，避免 `/tmp` 容量上限或重启清空导致进度丢失；不得用 `/tmp`/`$TMPDIR` 保存需跨回合保留的中间产物，也不得把临时产物写入 `logs/`、`docs/` 或仓库其他位置。
8. 需要同步当前 `AGENTS.md` 时先读后写、只补充确凿信息；不删除、不越界。输出“完成/通过”前必须有本次验证证据。

这组规则同时覆盖前置上下文预读、AGENTS 同步、TODO 管理和 Git 检查；技能文件不再实现过程记录读写。

## TODO（任务跟踪）术语约定

本文中的“TODO”是任务跟踪清单的概念名，不绑定具体运行器。执行时使用当前运行器提供的等价机制，
例如 OpenCode 的 TODO/`todowrite`、Codex 的 Updated Plan、Claude Code 的 `todo-tracking`；工具名称不同
不改变建立、更新和收尾核对任务清单的要求。`TODO` 出现在“禁止占位符”的引号、正则或交付检查中时，
表示需要清除的字面占位符，按该上下文处理。

## AGENTS.md 同步约定（全局约定）

按公共契约处理：确有对后续执行有益的新约定时，先读后写、最小补充；不保留临时信息，
不删除、不越界；本次文件改动由工作树 diff 与验证结果承载。

## TODO（任务清单）生成与实时更新约定（全局约定）

具体要求已合并进上方「技能执行公共契约」；各技能首步仍必须使用当前运行器的任务跟踪机制建立并实时更新可验证 TODO。

## 跨技能调用约定（全局约定）

所有技能**必要时可调用其他技能**（范式）：每个技能 SKILL.md 的「触发时机」章节
均含「与其他技能配合」条目，说明该技能在何种情形下调用哪些技能；个别技能有
**默认编排流程**（如 tag 默认 `~diff → ~init → ~tag`，make 编排全部技能）。调用规则：

- 按需调用，不强制：任务确实需要时才调用（打标前看改动 → diff、报错 → debug、
  优化后验证 → test），避免无意义的技能链；
- 被调用技能按其 SKILL.md 规范执行（TODO 任务清单、前置上下文和 Git 检查约定一并生效）；
- 新增/修改技能时须维护「与其他技能配合」条目，保持范式完整（35/35）。
- 常驻治理与归档：`rule` 和 `log` 默认与当前任务选中的任一技能共同启用，包括单独调用其他技能；只有用户对当前任务明确说明关闭时才停用。`rule` 在进程/资源/交付门控点执行，`log` 在阶段成果、一般记录或任务完成门控点归档；常驻不意味着逐命令记录。
  `log` 只负责关键日志与全文报告归档，不替代 `report`、`research-notes` 或 `follow-up`。
- **并行优先**：任务含 2+ 个独立子任务（无共享状态/无顺序依赖/互不改同文件）时，
  优先调用 `dispatch` 并行派发（多独立失败排查、多文件调查、多目标审查、多用例测试），
  单任务或任务有依赖时不并行。

## 技能表同步约定（强约束，全局约定）

**所有技能的核心点必须登记在技能表中**（下方「技能」节的 `| 技能 | 用途 |` 表）：

- 每次**新增**技能：登记技能表（用途行，概括核心能力与产出）+ 互鉴表（标志性优点，
  如适用）+ 技能计数更新（28/28 → 29/29 等）；
- 每次**更改**技能（SKILL.md 核心流程/产出/命名变化）：同步更新技能表对应行，避免
  表格与实际技能脱节；仅措辞级微调可不动表格；
- 技能表行须概括核心点：做什么 + 关键机制（如 analy 的 15 步框架、pure 的三态闭环、
  test 的声明闸门）——"每个技能的核心点都被记录"是本目录硬性约定；
- 本约定由 up/skill-creator/make/all 等流程执行时落实，任意技能会话发现脱节时
  可顺手修正（先读后写、最小改动）。

## 技能范式总览（35 个技能的统一范式）

所有技能遵循同一文档结构与执行范式，新增/修改技能时必须对齐：

**文档结构**（frontmatter + 固定章节序列）：

| 部分 | 内容 |
|---|---|
| frontmatter | `name`（小写连字符，与目录名一致）+ `description`（做什么 + 何时使用，触发词覆盖"pushy"）+ `metadata.openclaw.emoji` |
| 执行前置 | 引用「技能执行公共契约」，首步任务清单（TODO）、按需加载、验证和 Git 检查不在各技能重复 |
| 核心原则 | 5-9 条，解释 why 而非堆 MUST |
| Git 检查 | 有 Git 且有本次文件改动时执行 `git diff --check` 与定向复查；默认不自动暂存、提交或推送，通过 `rule` 条件式交付闸门时按该规则执行；无 Git 或无改动立即跳过 |
| 触发时机 | 触发词/场景清单 +「与其他技能配合」条目 |
| 工作流程 | Step 1..N，命令给确切可执行示例 |
| 错误处理 | 表格：场景 → 处理 |
| 注意事项 | 边界、安全、临时产物清理 |

**执行范式**（35 个技能共通的行为准则）：

1. **先问对问题（一次问全）**：需求缺项时，所有问题在第一次交互一次性全部提出，用户一次回答，不逐次追问；
2. **证据驱动 / 诚实**：结论与统计以实测为准（命令输出、退出码、数值），不虚报通过、失败与收益；
3. **声明前自检**：输出"完成/通过/收敛"前，逐项核对有本次会话刚运行的验证输出为证，无证则补跑或标"未验证"；
4. **最小改动**：只改必要处，遵循既有约定，不顺手扩大范围；
5. **循环尝试直至成功**：一次失败不停止，基于新证据分析后重试，直至成功或用户终止；
6. **边界校验**：空输入/越界/退化/极限情形逐一处理（diff 冲突标记、test 数值容差、tag 无标签基线等）；
7. **安全边界**：不越界访问、不代用户执行未授权操作；本次改动按公共契约检查，未经明确要求不代提交或推送；触及系统配置前先说明、破坏性操作先警告；

## 各技能优点互鉴（可供其他技能借鉴的亮点）

| 技能 | 标志性优点（可借鉴处） | 适合借鉴到的场景 |
|---|---|---|
| `init` | 两阶段执行（先只读调查后统一写，避免边扫边改信息丢失）；幂等（重复运行输出"无变更"）；先参考后归档、只复制不移动 | 任何含"先看后改"的批量任务；需保证可重复执行的任务 |
| `tag` | 类型推断 + 独立计数器 + 子版本文法（`stab15_1`）；全历史 follow 链自检（init 根/tagger 排序/目标祖先）；dry-run 后本地修正，远程用 lease+atomic 且显式授权；默认编排流程（~diff → 自检 → ~init → ~tag） | 需要默认编排其他步骤的技能；有明确消息格式约束或历史标签修复的输出 |
| `debug` | 铁律"无根因调查禁止修复"；红旗清单（3 次失败质疑方案本身）；单假设原则（一轮一个假设）；不变量校验（量纲/守恒/边界） | 所有技能的失败处理段（test/all/up 已吸收）；防"盲改"纪律 |
| `doctor` | 广域体检先于修补，双向覆盖度盘点与入口/权限/语法/安全边界分层 | 先判断仓库健康态再决定修复路径的场景 |
| `optim` | 先测量后优化（3-5 次取中位数）；主导项分析（复杂度/调用开销/IO/启动）；隔离验证（注释嫌疑段对比，同二分思想）；收益量化不虚报 | 任何性能类任务；改进前先立基线 |
| `phys-model` | 连续模型/离散格式/求解器分层，先做量纲、守恒和极限筛查 | 物理建模、数值化和可运行模拟 |
| `diff` | 先定范围后执行；先概览（--stat）后详情；边界校验清单（冲突标记/调试残留/未跟踪/二进制/重命名） | 提交前自查、版本对比、任何改动审查的前置步骤 |
| `analy` | 整体参考层：全库饱和覆盖、主体结构/关系/项目思路三视角、入口与依赖链、证据索引和后续 agent 交接字段；结论附 `文件:行号`，代码片段 `\lstinputlisting` 直引；密集证据附视觉类型、占用/拆分预算、TikZ 包围盒风险 | 为后续 agent 建立仓库整体导航与可复用分析参考；需要理解全局再进入实现/调试/深挖或展示排版的场景 |
| `pure` | 细节参考层：消费 analy 的整体接口，核心候选三态闭环，逐算法/物理对象/代码符号深挖，保留公式、复杂度、极限、量纲和双向映射证据；以 `content_payload` 交付可展示对象的宽高、拆分与 TikZ 标签/节点风险 | 为后续 agent 建立核心算法、物理推导与代码—对象对应的可追溯细节参考，并减少展示层重新堆叠 |
| `get-paper` | 主任务相关多源论文检索、OpenAlex/Crossref/arXiv/abs 元数据降级、arXiv LaTeX 安全获取、相关性排序、来源/许可/SHA-256 与主 TeX 可追溯 | 文献调研、论文复现准备、为 analy/pure/report/test 提供可核查论文证据 |
| `report` | 学者展示层：消费 analy/pure/test 证据，结论—证据—含义—下一步闭合叙事；用 `frame_manifest`、列宽/页高预算、语义拆页、TikZ 独立包围盒、全页渲染和 `occlusion_pairs/clipped_objects/outside_safe_area` 指标完成 16:9 Beamer/PDF 验收 | 为学者、导师或同行制作可直接汇报、可独立阅读且证据可追溯的科研展示 |
| `research-notes` | 过程优先、证据索引、三态结论和接续摘要 | 过程记录、调试笔记和临时结论归档 |
| `log` | 默认常驻并随任一单技能启用（用户明确关闭除外）；三态日志门（阶段成果/一般记录/任务完成）、`write-log.sh` 确定性写入、关键证据压缩、全文报告与最终用户指令归档、KB 级目标和 10 MiB 硬上限、冲突无锁回退、`logs/AGENTS.md` 批次索引 | 主任务阶段报告归档、执行日志补写、最终报告落盘和可提交日志管理 |
| `rule` | 默认常驻的进程与交付治理层；所有进程有硬时限，超过 10 分钟必须有真实进度与心跳；共享环境最小充分资源、调度作业显式校准资源规格、停滞先取证后 TERM/KILL 并转 debug/optim；真实大任务保留完整质量；阶段验收后可条件式提交、推送和非破坏性打标 | 长任务监控、共享工作站/集群作业、异常资源占用、自动交付安全闸门 |
| `test` | 声明闸门五步（IDENTIFY→RUN→READ→VERIFY→ONLY THEN）；中间变量自行计算并保存；产物落盘分层（intermediate/results/figures）；设备切换 + 多精度切换 + 精度转换显式管理；命中 resume/stale state/安全边界等条件时增加有界对抗 QA 场景矩阵 | 任何需要“可复现验证”的场景；数值类项目的环境管理；可运行交互状态的对抗回归 |
| `make` | 技能编排矩阵（阶段\|调用技能\|关键要求）——编排调用全景；计划表质量要求（bite-sized、无占位符、覆盖/一致性检查）；dry-run 计划表确认后执行；收尾默认执行常驻 log 归档 | 多技能协作的复杂任务；任何"先计划后执行"的生成任务 |
| `all` | 收敛判据硬闸门（通过标准/收益<5%/连续两轮无变化/用户终止四判据）；迭代守卫（默认最大 5 轮）；一轮一动作（先 debug 后 optim 分轮）；每轮留证据；失效模式识别（振荡/扩张/低质平台→换方向而非加轮，吸收 agentpatterns.ai 收敛检测）；dispatch 失败按启动链重试并最终串行；收尾默认执行常驻 log 归档 | 任何需要"循环到最优"的任务；防无限空转的资源控制 |
| `plan` | 假设执行者零上下文（计划自包含）；纵向 tracer bullet + 真实 `Blocked by`；宽重构使用 expand-contract；任务粒度 = 最小独立测试单元；无占位符铁律；自审覆盖/依赖/一致性；优先 agent-dispatch.sh，失败回到本会话内联执行 | 多步骤任务拆解；跨上下文长任务；宽重构排序 |
| `review` | 早审查常审查；Standards 与 Spec 双轴独立报告；优先 agent-dispatch.sh 审查；精确上下文裁剪；问题分级 Critical/Important/Minor；证据标确证/推断/未验证；检查掩盖型 fallback 与 AI 残留；反馈可反驳，接收审查"先验证后实现" | 提交前质量把关；规范与需求分别核验；AI 生成改动清理 |
| `skill-creator` | 触发描述是唯一机制（写"何时使用"而非总结工作流）；分级披露（SKILL.md <500 行，长内容拆 references/）；规则形式匹配失败类型（明知故犯→禁止式+红旗表，输出形状→正配方）；措辞微测试（必须带无指令对照、≥5 次重复）；触发率评估 60/40 拆分 + 3 次重复 | 文档/指令类内容的结构设计；规则措辞与触发描述编写 |
| `conf-refer-skill` | 技能发现与外部参考技能原地直调双模式：宽泛要求列出/查找/比较可用 skill 且未限定仅本地时，默认同时检索本地与外部参考库；执行模式跨 `skills`、`agent_skills` 等 `*skills` 目录、插件镜像和符号链接安全发现候选，以打开文件描述符复核 TOCTOU 边界；清洗 frontmatter/路径控制字符，显式路径/仓库优先并处理同名；完整读取 `SKILL.md` 后只适配占位符、工具、路径和本地门禁；建立来源—动作—状态适配账本、递归上限与失败降级；用 11 正/11 负执行触发查询、广域发现用例和有/无技能用例评估边界 | 全库技能盘点与选型；复用 `refer/git-rep` 外部技能而不复制安装；外部领域流程的最小本地适配 |
| `md-tex-sync` | `{除非用户明确要求，否则不启用}`；Markdown 唯一源、TeX 派生源、PDF 编译件与全附件哈希清单四层分离；公式/代码保护后转换；`Overfull/Missing/Error=0`；全页栅格化；重复构建哈希幂等 | 仅在用户显式要求同源维护、双格式交付或全附件全集归档时使用 |
| `tdd` | 铁律"无失败测试则无生产代码"（先写代码即删除重来）；RED-GREEN-REFACTOR 双强制验证（看过失败、看过通过）；反合理化表 + 红旗清单；修 bug 也是 TDD（先写复现测试） | 新功能/修复实现；防"后补测试"自我欺骗的纪律工具 |
| `brainstorm` | 路径分类（spike/bounded/architectural）；棘轮单向升级；维护 Intent/Outcome/Scope/Non-goals/Decision boundaries/Success criteria clarity ledger；高影响问题下一轮批量提出；HARD-GATE 批准闸门；分节设计与红旗表 | 需求模糊的任务；设计前意图与边界确认 |
| `auto` | 自动路由 + 前缀式包装：显式目标优先，未指定时按主要动作、产物和依赖选择专用技能，多阶段混合任务选 `all`、独立并行任务选 `dispatch`，并记录 `auto_route` 依据；目标技能细节以自身 `SKILL.md` 为权威；启动时绑定/继承 Codex goal（界面 `/goal` 入口）并贯穿轮次与收尾；TUI 空闲 5 分钟无用户输入且目标未达成时经 hooks/tools 自动注入续跑指令；一次性预授权分级（L1/L2/自定义）实现 0 交互；0 交互 ≠ 0 报告；停滞保护（连续 N 轮无进展换方向）；子代理失败按启动链重试后自动串行；中断报告含恢复方式；收尾默认执行常驻 rule 门控与 log 归档 | 无人值守长任务；自动选 skill；需要把自动执行进度纳入 Codex goal 生命周期的场景 |
| `fast` | 多快好省修饰层：全链路传播 fast 上下文；全局默认最多 3 轮（显式例外可覆盖）；auto/all 边际收益阈值由 `<5%` 放宽为 `<25%`；合并重复工作、并行独立支线；analy/pure/report 默认 Markdown；效率 ≥3x 与质量 ≥60% 双闸门 | 需要降低关键路径、Token 与资源占用，同时保留硬性正确性和证据门槛的任务 |
| `go-on` | 多源汇聚（输入清单/Git 改动/opencode 会话交叉验证）；无缝优先（opencode 原生 -c/-s/--fork/run -c 会话继续，消息历史与任务跟踪状态（TODO）天然继承）；孤儿进程先判定进程类；信息补查循环 3 轮上限防空转 | 任何"接着干"场景；会话中断恢复；新终端续接任务 |
| `follow-up` | 先压缩再分发，行动项可执行、状态与动作分离、跨会话可续 | 周报、交接、复盘、行动项清单 |
| `dispatch` | 优先 `agent-dispatch.sh --task --json`，默认继承父 launcher/provider/model/strength；并行派发纪律（2+ 独立任务拆域、同消息派发=并行）；代理指令四要素；整合验证不豁免；派发失败复用当前启动链重试，最终串行降级 | 多独立任务的并行提速；派发子代理时的指令构造与整合纪律 |
| `team` | 状态机 + worker 隔离 + 能力匹配 + 单文件单写者/只读审查者 + 健康检查 + 失败重派；优先 `agent-dispatch.sh` 且默认继承父设置，派发链失败复用当前 agent 启动方式并最终串行 | 长流程、多 worker 协作、模型/工具能力选择、重派和收敛收尾场景 |
| `form` | 规则先于范例；参考 URL 固化为可校验明文快照；参考 Git 库以 submodule 放入 `refer/git-rep` 且 README 记录来源/致谢、分析文档集中 `refer/git-rep/docs`；simple库/complex库分类；simple库/complex库各 12 维作用域覆盖矩阵（目录/命名/注释/README/docs与RTD/skills/接口/logs/data/测试/打包/refer与Git）与 Step 2 强制覆盖表；语言×构件命名矩阵；名称简短且语义完整；`AGENTS.md` 为唯一 agent 规则文件名且双文件须语义合并；Git 标签名仅作版本引用、禁止进入路径或标识符；目录白名单；`logs/AGENTS.md` 与三态时间戳日志命名审计；只读冲突表→较高权限整改→功能复现；docs/logs/data/testing 分域；注释/文档语言分层（用户 user 与开发者 developer 明确区分）、README 用户契约与开发材料分离、Read the Docs per-language 配置/`-W`/示例断言/双语围栏构建门；complex库根文件白名单、docs/logs/tag 生命周期、正式/非正式测试端口分层、sdist 白名单与打包闸门、技能索引计数、审计豁免登记；自动布局审计与人工语义命名双闸门；每次运行以标记块同步根 `AGENTS.md` 且目标库原约定优先；提交前阻断超过 `10,000,000` 字节的暂存文件；生成目标库特化 skill；最终执行 diff/init/dev tag | Git 库命名、结构、框架、清洁度和交付格式治理；参考子库布局治理；根规则特化；跨目录大范围重整 |
| `up` | 强制首步刷新网络参考源（canonical URL、排序参数、回退入口、最近验证、待复核）；四树基线（skills/tools/hooks/plugins）；GitHub/Gitee/GitLab/Codeberg 多源与 star 热榜 + awesome-opencode 生态清单；API→网页重试降级；候选固定 ref/许可证/哈希/测试/决策留痕；差距分析；插件推荐与一键安装器（按 harness 分支 Codex/opencode，manifest、marketplace、profile、dry-run、幂等验证）；单轮证据约束自我进化；三查与双目录同步 | agent 配置库的持续更新；对照多平台最佳实践与热榜候选；安全登记和安装外部插件；把可复现经验写回 up |
| `monitor` | 只读观测层：一个目标一个观察者（起前查重、换班先停旧的）、哨兵必须是“可判定的空”（排除 `qcu_opt_base` 这类长期 PENDING 的无关作业）、monitor 退出码与目标状态分离、用 `shell_output` 的 `wait` 三态替代循环轮询、check due 只是提醒不含输出、按作业 ID 或 `-J` JSON 匹配以规避截断名 | 长任务/调度器作业/数据进度的等待与健康观察；监控换班与重复 monitor 清理；任何“等外部进程结束再继续”的场景 |
| `absorb` | Git 新增外来内容全量清单（提交/暂存/未跟踪/gitlink/符号链接）；provenance/license 硬门槛；缺陷与正向价值双栏分析；keep/adapt/reference-only/reject 吸收矩阵；隔离测试、适配回归与证据化优化 | vendored/third-party 导入、外部 skill 或算法吸收、安全合并与拒收闭环 |
| `screen` | 会话级默认环境与三道注入闸门；完整 `<pid>.<名称>` 防同名歧义；`LC_ALL=C` 清洗 hardcopy、拒绝 `>` 续行；保活脚本目标全名/flock/可移植 mtime；长驻 shell 环境隔离与 wrapper 重建；本地读远程跑与工作集指纹 | 交互终端/远程会话接管、长驻 shell 环境残留排查、防止误注入的自动化 |

## 技能

| 技能 | 用途 |
|---|---|
| `init` | 仓库/目录初始化：逐目录创建/更新 AGENTS.md，归档各 agent 的 init 文件（CLAUDE.md/CODEX.md/.claude 等 → `.X.<时间戳>.bak`），把 agent 生成内容对应的完整 skill 放到上一级 `skills/`；两阶段执行（先调查后写）、幂等、可重复运行。 |
| `tag` | Git 标签管理：`stab<N>`/`dev<N>`/`bug<N>`/`test<N>` 四类独立编号 + 子版本（如 `stab15_1`），含创建/列出/查看/删除/改写；打标前按 tagger 时间解析基线（混合前缀安全）并做全历史 follow 链自检，dry-run 后按提交祖先与对象 lease 安全修正，远程改写需显式确认；历史链脚本兼容 Bash 3.2。 |
| `debug` | 调试/排错：先复现后定位、证据驱动、二分收敛、不变量校验，最小修复并验证闭环（含 git bisect、bash -x/-n 排查） |
| `doctor` | 广域体检先于修补，双向覆盖度盘点与入口/权限/语法/安全边界分层；适用于先判断仓库健康态再决定修复路径的场景 |
| `optim` | 性能/效率优化：先测量后优化、基准驱动、主导项分析（复杂度/调用开销/IO/启动），最小改动、验证闭环，循环迭代至成功 |
| `phys-model` | 连续模型/离散格式/求解器分层，先做量纲、守恒和极限筛查；适用于物理建模、数值化和可运行模拟 |
| `diff` | 查看/分析代码改动：先定范围后执行、只读不改、先概览后详情、证据驱动、边界校验（工作区/暂存区/版本间对比，含冲突标记、调试残留、未跟踪/二进制/重命名检查）|
| `analy` | 整体分析参考：只读分析当前 git 库全部文档与代码，建立全库覆盖、三视角、入口/依赖链和证据索引，解析 `{$用户输入}` 主题；具体主题按 15 步代码/物理框架，算法、公式推导、编程思路等工作流统一用 `table[htbp]` 单列格式，结论附 `文件:行号`；交接密集对象的视觉类型、宽高/拆分预算、TikZ 包围盒风险，并以临时构建、全页渲染和遮挡指标验收 LaTeX PDF，供后续 agent 接续使用|
| `pure` | 细节解析参考：优先消费 analy 的整体参考，只读穷尽核心部分（纯代码向→独特算法、纯物理向→物理图像与公式推导、交叉向→代码—物理一一对应），以三态清单、逐符号/逐公式证据、极限/量纲校验和双向映射形成可复用细节底稿；算法、公式推导、编程思路等工作流统一用 `table[htbp]` 单列格式；交接 `content_payload` 的视觉占用、拆分边界、TikZ 节点/标签风险，并以临时构建、全页渲染和遮挡指标验收 LaTeX PDF|
| `get-paper` | 主任务相关论文获取：固定任务与筛选标准→arXiv/OpenAlex/Crossref/Semantic Scholar 多源检索与去重→相关性/新近度/引用排序→arXiv abs 元数据与 API 双路径→优先安全获取 LaTeX 源码、其次合法 OA PDF、否则仅元数据→记录许可、SHA-256、主 TeX 和来源状态；拒绝付费墙绕过与不可信归档执行 |
| `report` | 学者科研展示：消费 analy 的整体结构、pure 的核心细节和 test 的实测证据，组织结论—证据—含义—下一步主线；16:9 Beamer/PDF 横板；用 `frame_manifest` 管理主张、视觉、列宽/页高和拆页预算，直接放置 `tabular/tabularx`，把 TikZ 节点/标签按独立包围盒检查，全页渲染并以 Overfull/Float/遮挡/截断/安全区双重验收确保可直接汇报 |
| `research-notes` | 过程优先、证据索引、三态结论和接续摘要；适用于过程记录、调试笔记和临时结论归档 |
| `log` | 常驻主任务日志归档：用户未明确关闭时默认随任一单技能启用；阶段成果、一般记录、任务完成三态分别写入 Git 根目录 `logs/`；`write-log.sh` 统一处理路径、命名、模式完整性、大小、冲突和索引，测试脚本覆盖关键边界；默认不自动提交 |
| `rule` | 常驻进程与交付治理：所有 agent 进程设置硬时限；预计 >10 分钟必须有可判定真实进展的心跳/进度日志；共享环境限制 CPU/内存/GPU/磁盘/并发；Slurm 等调度作业显式 queue/time/node/resource 限额并按实测校准资源规格；异常进程取证、TERM/KILL、debug/optim 闭环；真实大任务不降规模或质量；阶段验收后按范围、测试、日志、密钥、大文件和远程 fast-forward 闸门自动提交/推送，必要时调用 tag，禁止破坏性 Git 操作 |
| `test` | 系统化测试：默认测试对象为上次 agent 生成的工作（参考 `.agent.*.list` 格式），可指定项目；中间变量自行计算并保存，中间/最终结果与图表落盘 `test_out/`，失败按 debug 循环修复、通过按 optim 循环优化，支持设备切换（GPU 优先/CPU/NPU）与多精度切换（默认 fp32），数据读写间精度转换显式管理|
| `make` | 项目生成：生成对象为用户指定的项目，按需编排本目录全部相关技能并明确核心链（init/diff/analy/plan→最小改动实现→test→debug/optim→diff→init/tag/log），其余技能按任务接入，细节要求为所有相关技能的汇总|
| `skill-creator` | 技能创建与优化：意图捕获→草稿→测试评估→迭代→触发描述优化；遵循分级披露（SKILL.md 精简、references 拆分）、解释 why 而非堆 MUST、触发描述写"何时使用"；吸收 Anthropic 官方 skill-creator 与 Agent Skills 规范|
| `conf-refer-skill` | 技能发现与外部参考技能直调双模式：用户未限定仅本地时，盘点/列出/查找/比较某领域可用 skill 自动覆盖本地与 `$CONFIGURE_ROOT/refer/git-rep/**/*skills`，发现模式只读候选与摘要并跳过执行；执行模式按显式路径、仓库和语义匹配选择，完整读取外部 `SKILL.md` 原地执行，不复制安装；对占位符、工具名、相对资源、权限、Git 和输出契约做最小适配；处理同名镜像、越界/断链/循环链接、TOCTOU 读取边界、frontmatter 控制字符、缺失依赖与最多 3 层递归；以来源—动作—状态账本、触发查询、广域发现用例和有/无技能用例报告选择、适配和验证证据 |
| `form` | Git 库格式治理：固定并校验参考 URL 的离线明文快照，`refer/git-rep` 参考子库以 submodule 引入、README 记录来源/致谢、分析文档集中 `docs/`，普通拷贝先迁移后重建；按 simple库/complex库 的 12 维作用域覆盖矩阵（目录/命名/注释/README/docs与RTD/skills/接口/logs/data/测试/打包/refer与Git）产出 Step 2 强制覆盖表；用 `form-audit.sh` 检查目录/文件布局、参考子库元数据与文档位置、`AGENT.md` 单数名、`logs/AGENTS.md`、agent 三态时间戳日志、标签形路径、根 README、docs 索引、skills 结构与 RTD 配置/忽略/源文件布局，人工判定函数/变量/对象语义命名、标签边界、注释/文档语言分层（用户/开发者区分）、README 用户契约、RTD 构建门与complex库框架（tag 生命周期、测试端口分层、sdist 白名单、技能索引计数、豁免登记）；执行只读冲突表与较高权限整改，将双文件有效规则合并到 `AGENTS.md` 后删除单数文件，维护 docs/logs/data/testing 和框架入口，复现功能，用 `form-agents-sync.sh` 幂等同步根 `AGENTS.md` 规则且原约定优先，生成目标库特化 skill；提交前用 `form-large-files-check.sh` 阻断超过 10,000,000 字节的暂存文件，最后执行 diff/init/dev tag |
| `plan` | 实现计划编写：为多步骤任务编写可执行计划——文件结构设计→任务分解（bite-sized、每任务独立测试周期）→无占位符（禁 TBD/TODO）→自审（覆盖/占位符/一致性）；优先 agent-dispatch.sh，派发失败时回到本会话内联执行；吸收 obra/superpowers writing-plans 方法论，计划存 `docs/plans/`|
| `all` | 全流程收敛编排（元技能）：解析任务→技能编排矩阵判定所需技能集合→反复调用本目录技能（init/tag/debug/optim/diff/analy/pure/report/log/rule/test/plan/make/skill-creator/conf-refer-skill/form/brainstorm/tdd/review/dispatch/up/go-on/auto）循环迭代直至收敛为最佳（通过标准全达成/收益<5%/连续两轮无变化/用户终止四判据硬闸门），迭代守卫默认最大 5 轮、一轮一动作、失效模式转向（振荡/扩张/低质平台→换方案不加轮）；dispatch 失败按启动链重试后串行；收尾默认执行常驻 rule 门控与 log 归档；生成类任务首轮复用 make，单步任务转对应技能|
| `up` | agent 配置升级：每次先刷新网络参考源条目（URL/排序/回退/最近验证，避免落后与缺失）→扫描 Git 根目录 `skills/tools/hooks/plugins` 四树并优先复用 `tools/configure-check.sh` 基线→GitHub/Gitee/GitLab/Codeberg 多源最佳实践与 star 热榜（API→网页重试降级）+ awesome-opencode 生态清单（`up/references/awesome-opencode.md`）→差距表→优化/补充/新增/debug→检查器 `FAIL` 先归因为规则误判或文件缺陷并以回归测试修正→插件推荐与一键安装器（按 harness 分支：Codex marketplace / opencode `opencode plugin`+plugin 数组；profile、dry-run、安全复用/fail-closed）→up 自身单轮证据约束进化（继承用户时间/资源上限）→内部三查（调用链/互鉴/技能表）与 `.opencode/skills` 双目录同步→验证闭环（含技能表/互鉴表列数一致性）→收敛；外部借鉴记录网站、仓库/技能名、固定 ref、许可证、哈希、测试、采纳决策与 URL |
| `absorb` | 外来内容吸收：自动盘点 Git 新增的提交/暂存/未跟踪内容和 gitlink/链接，识别 provenance/license/秘密/动态执行风险；固定来源与许可后隔离全量分析，建立 keep/adapt/reference-only/reject 覆盖矩阵；按本库规范最小适配，先针对性测试再全量回归，最后以实测主导项优化并明确“完美吸收”的操作判据 |
| `md-tex-sync` | `{除非用户明确要求，否则不启用}`。仅在用户显式要求 Markdown/LaTeX/PDF 同源维护、双格式同步交付或全文全集与全附件归档时启用；以 Markdown 为唯一内容源，确定性转换生成独立 TeX，XeLaTeX 两遍编译 PDF，并按 SHA256 校验源哈希、幂等重建、零 Overfull/缺字/错误和全页栅格化 |
| `brainstorm` | 需求澄清与设计探索：spike/bounded/architectural 三路径分类→一次一问澄清→方案权衡→分节设计→HARD-GATE 批准闸门（实现前必须获批）；吸收 superpowers brainstorming 方法论|
| `review` | 代码审查：早审查常审查、优先 agent-dispatch.sh 审查+精确上下文裁剪、问题分级（Critical 立即修/Important 继续前修/Minor 记录后修）、反馈可反驳；子代理失败按启动链重试后串行；接收审查"先验证后实现"（不表演性同意、技术性反驳附证据）；吸收 superpowers requesting/receiving-code-review|
| `dispatch` | 并行子代理派发：优先 `agent-dispatch.sh --task --json` 且默认继承父设置；2+ 个独立子任务拆域并行，同消息派发=并行，代理指令四要素，返回后整合验证；派发失败复用当前启动链并最终串行；吸收 obra/superpowers dispatching-parallel-agents|
| `team` | 状态机 + worker 隔离 + 能力匹配 + 单文件单写者/只读审查者 + 健康检查 + 失败重派；优先 agent-dispatch.sh 并默认继承父设置，派发链失败复用当前 agent 启动方式并最终串行；适用于长流程、多 worker 协作、模型/工具能力选择、重派和收敛收尾场景 |
| `tdd` | 测试驱动开发：铁律（无失败测试则无生产代码，先写代码即删除重来）、RED-GREEN-REFACTOR 循环、验证失败/通过双强制、反合理化表+红旗清单；吸收 superpowers test-driven-development|
| `auto` | 全自动代理与自动路由（元技能）：`~auto-<技能名> <任务>` 显式启动任意技能，`~auto <任务>` 自动按主要动作、产物和依赖选择专用 skill；单一主导任务直选，多步骤混合任务用 `all`，独立并行任务用 `dispatch`，并记录路由依据；启动时绑定/继承 Codex goal、TUI 空闲 5 分钟无输入时自动注入续跑指令，并一次性预授权权限与配置（唯一交互），此后 0 请求，自动循环调用其他技能直至收敛，除非强制中断（Ctrl+C/`~stop`）；子代理失败按启动链重试后自动串行；停滞保护防空转、收敛后自动收尾（diff/init/tag/log，rule/log 默认常驻）|
| `fast` | 多快好省修饰技能：`~fast <任务>` 默认补全为 `~fast+auto+all`，显式子技能和后续调用继承 fast；全局默认迭代上限 3（显式例外可覆盖）；auto/all 的收益停止阈值 `<5%→<25%`；analy/pure/report 默认 Markdown；合并重复工作并行独立支线，同时以效率 ≥3x、质量 ≥60% 和硬闸门约束收敛 |
| `go-on` | 继续上次任务：多源汇聚输入清单、Git 改动、项目约定与原生会话；确认任务后优先原生继续，备选手动重建；孤儿进程分类处置，信息补查最多 3 轮 |
| `follow-up` | 先压缩再分发，行动项可执行、状态与动作分离、跨会话可续；适用于周报、交接、复盘和行动项清单 |
| `monitor` | 通用长任务与外部目标监控：本地进程、后台命令、调度器作业、服务/HTTP、CI、数据产出与远端命令的只读观测；先选工具（`monitor_command`/`shell_command` 后台/`cron_create`/`shell_output` wait）再定有界预算（interval、`checkAfterMs`、`maxDurationMs`、哨兵）→ 到期增量读（`wait` 的 `none/output/exit` 三态与 offset 续读）→ 判定（active/终止态/挂起原因）→ 停止与交接；`adapters.md` 定义通用探针契约，`djob.md` 只是调度器适配器示例，另给出 all-targets/single-target/数据进度模板、djob 只读脚本模板及离线回归；不提交、不取消、不写数据树，输出按不可信数据处理 |
| `screen` | screen 会话接管：以完整 `<pid>.<名称>`（`SCREEN_TARGET`）作为默认会话环境（同名会话必须用完整标识）；注入前三道闸门（Attached / 画面 ≥2s 静态 / 末行只接受 `$`/`#`/`%`，拒绝 `>` 续行），hardcopy 用 `LC_ALL=C` 清洗无效字节；静态阻塞默认用 `q`/`Ctrl-C` 清除、`>` 续行用 Ctrl-C 两次+回车，编辑器或可能丢数据时先请示，有人在输入则只读；`stuff`+单独回车执行、`hardcopy`/`logfile`+`log on` 回读，Detached 时退化为只读；前台进程决定语义（shell/ssh/vim/top）；远程会话 30s 保活为硬性要求、无必要指令默认 `ls`，保活脚本要求完整目标/flock/可移植 mtime 且失败码可诊断，状态文件放 `data/tmp/screen-keepalive/<target>.*`；多代理共用同一会话时 `flock` 串行化且闸门在锁内，脚本路径不依赖会话变量；长期复用 shell 需清理环境残留，关键作业在 wrapper/子 shell 重建环境，交互别名用非交互形式，大文本 gzip+base64 分小块校验；SSH 断开回落本地 shell 时不自动重连/不重试旧凭据，重连后重载环境；远端与本地仅工作集需一致，偏差先按 sh_init.sh 约定备份远程再以本地为准；本地读、远程跑，结果以远程为准；不新建 SSH/SCP/SFTP/nc 通道；`configure` 默认解析为本机配置库、远端同名目录以本地为准；不自动 quit/kill、不代输密码，禁止在用户活跃会话做按键实验 |
