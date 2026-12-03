# 05 · 对 Luma 的借鉴清单

只列**能落到现有代码**的项。每条包含：现状证据（A 级）→ 借鉴点 → 落点 → 验收。

先说结论：Luma 的工具面、权限分级、计划卡、撤销、成果物已经不弱；**真正的短板在"上下文治理"与"技能/记忆的工程化"**，这恰好是 Trae 与 dsh 最厚的地方。下面 4 个 P0 都不需要改架构，可以独立验证。

## 0. 差距总表

| 维度 | Luma 现状 | Trae / dsh | 差距 | 优先级 |
|---|---|---|---|---|
| 历史压缩 | 按轮数截断，无 token 计量、无摘要 | 微压缩 / 摘要 / 截断 / 压缩后恢复 / 异步 | **大** | P0 |
| 工具结果预算 | 候选数上限 + 局部截断 | 去重 / 单体上限 / 落盘 / 媒体预算 | 中 | P0 |
| 技能 | 静态 prompt 按钮 | SKILL.md + 描述级披露 + 准入门槛 + 灰度/试用 | **大** | P0 |
| 提示词装配 | 拼接长字符串 | 命名 section + 动态上下文快照 + 下线通知 | 大 | P0 |
| 审批 | 三档 + 风险分级 | 规则库 + 沙箱提权重试 + 模型复核（fail-closed） | 中 | P1 |
| 记忆 | 单文件 20 条偏好 | 用户 / 项目 / 会话三层 + 检索注入 | 大 | P1 |
| 成果物 | 单版本 | 逻辑对象 + 多版本 + pin | 中 | P1 |
| 会话底座 | UI 状态推导历史 | append-only 事件日志 + `deriveMessages` | 大 | P1 |
| 长任务 | 单轮计划 | 目标 + 自动续跑 + 后台/定时 | 中 | P1 |
| 执行面 | 进程内直连 Store | 工具宿主 + 沙箱 + 可换执行环境 | 中 | P2 |
| 多端 | Swift 为主 | seam 化能力 + 入口分层 | 中 | P2 |

## P0-1 上下文预算与压缩

**现状**（A 级）：[LibraryStore+AITurn.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AITurn.swift#L287-L289) 用 `suffix(max(2, historyRounds * 2))` 取最近若干轮。没有 token 估算，截断点可能切断 `tool_call` / `tool_result`，长任务首轮的范围与约束会静默丢失。

**借鉴**（Trae）：`micro_compacted` / `summarized_above` / `truncated_above` / `accumulated_summary` 四态；压缩后 `post_compact_restore` 重新注入关键上下文；异步压缩不阻塞当前回合。dsh：压缩后重建 system head，并把动态上下文以快照重新落盘。

**方案**（最小版三步，先不做异步）：

1. **预算**：按模型 `context_window` 留 25% 余量，估算 = 文本字符 / 2.2 + 图片固定值（可复用任务记录里的 token 用量校准系数）；
2. **裁剪优先级**：工具结果超长 → 摘要化（保留首尾 + 计数 + ref）；早期轮次 → 折叠为一条"前情摘要"；仍超 → 从最早轮次整段丢弃；
3. **胶囊重注入**：压缩后固定注入一段结构化上下文——当前模块 / 范围 / 选中 / 播放状态 / 计划 / 成果物 ref / 生效记忆；只注入一次，变化时以"上下文已更新"提示。

**落点**：新增 `Sources/Luma/Store/AI/LibraryStore+AIContext.swift`（装配与压缩）、`Sources/LumaDomain/AIContextBudget.swift`（纯计算，可单测）；改造 `LibraryStore+AITurn.swift` 的历史构造；对话内加一行"已折叠早期 N 轮（可展开）"。

**验收**：30 轮长任务仍能引用第 1 轮约束（L2 金牌轨迹回归）；历史中永不出现孤立工具调用；压缩触发后首字延迟增幅 < 200ms；`AIMetrics` 里 token 曲线在预算内。

## P0-2 工具结果预算与去重

**现状**：候选照片有 24/40/64 三档，但返回值没有统一预算；`get` 对同一 ref 重复调用仍返回全量；报告/清单类结果整段进上下文。

**借鉴**：Trae 的 `file_read_state`（读去重）、`output_file`（大输出落盘给引用）、`media_budget`（图片 token 配额）、`v3_*` 单体字符上限。

**方案**：

- 统一 `AIResultBudget`：单条结果字符上限 + 单轮总量上限 + 图片配额；
- 超限结果落成临时成果物，模型只拿 `ref + 预览 + 获取全文的方式`；
- 同一 ref 在同一轮内二次 `get` 返回"自第 N 轮未变化"或字段级 delta；
- 图片理解按配额抽样，不被抽中的图用文字标签补位。

**落点**：[AICapabilityTools.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/LumaAI/AICapabilityTools.swift) 的返回投影层；[LibraryStore+AICapabilities.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AICapabilities.swift)；[LibraryStore+AIRef.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AIRef.swift)。

**验收**：单轮工具结果 token ≤ 预算；重复 `get` 命中时上下文零增长；常用操作（浏览、搜索、播放）无性能回归。

## P0-3 技能文件化与渐进披露

**现状**（A 级）：[AISkillLibrary.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Services/AI/AISkillLibrary.swift#L21-L40) 是 `static let skills`，字段 `title/summary/prompt/writes`，`prompt` 为完整指令；技能只能"点按钮填入输入框"，不能按需装载、不能设门槛、不能灰度。

**借鉴**：Trae 的 `SKILL.md`——frontmatter 只有 `name` + `description`；正文按需读取；高风险技能先过"意图/选择/复杂度"三道 gate；试用技能只在本轮有效；`enable_compact_skill_content` 控制正文压缩。

**方案**：

1. `Resources/Skills/<id>/SKILL.md`，frontmatter：`name` / `description`（写清何时用、何时不用）/ `domain` / `writes` / `gate`；
2. 启动只索引 `name + description`（常驻预算 < 400 token），正文由 `skill` 能力按需读取；
3. 高风险技能（批量删除、网络图片入库、覆盖导出）带准入门槛，未满足只解释不执行；
4. 模块关闭 → 技能不可见（复用 `AppModules.aiDomainDenial`）；
5. 保留现有"点一下"入口作为快捷方式，但走同一份文件。

**落点**：重构 `AISkillLibrary`（加载器 + 校验）、`AIAssistantView` 技能区、`AICapabilityCatalog` 增加 `skill` 入口（或让 `help` 返回技能目录）。

**验收**：技能目录常驻 token < 400；L1 卡上"不该用的技能"误触发 ≤ 5%；正文按需加载命中率 ≥ 90%；模块关闭时零泄漏。

## P0-4 提示词分区装配

**现状**：能力描述写死在 Swift 字符串里（如 `AICapabilityCatalog`、`AICapabilityTools`），记忆用 `aiMemoryPrompt()` 拼一段，范围/选中/播放各自拼接。

**借鉴**：dsh `PromptSection`（name / order / text / replacement / retirement）+ `PromptContext`（变化才写、压缩后重写）；Trae 的 `context_resolver/resolvers/*` 与 `workspace_rule` / `environment_context` 等装配变量。

**方案**：新增 `AIPromptAssembly`，section 列表大致为：

```
persona → 能力总则（边界口诀）→ 当前上下文（范围/选中/播放/模块）
→ 能力目录（仅在场能力）→ operate 动作摘要（仅写能力在场）
→ 记忆（全局偏好 + 图库记忆，命中才注入）→ 成果物与计划 → 输出规范
```

能力开关 = section 开关；工具 guidance 跟随工具可见性；同一份清单由代码生成，禁止手写第二份。

**落点**：新增 `Sources/LumaAI/AIPromptAssembly.swift`；`AICapabilityCatalog` / `AICapabilityTools` 的文案改为 section provider；`LibraryStore+AICapabilities` 走装配器。

**验收**：同一状态两次装配字节稳定（利于前缀缓存）；关掉 `read_url` 只少对应 section；单测覆盖"section 顺序 / 缺失变量 / 能力下线提示"。

## P1-1 会话事件日志（单一事实源）

**现状**：模型历史由 UI 消息派生 + 轮数截断；审计（`AIAuditRecord`）与指标（`AIMetrics`）各自埋点，三者可能不一致。

**借鉴**：dsh `core/session`——append-only `SessionEvent`，`deriveMessages()` 投影模型历史；"模型可见 = 必须入日志"；fork 在 turn 边界写父前缀。

**方案**：定义 `AIEvent`（`user_message` / `assistant_message` / `tool_call` / `tool_result` / `plan` / `approval` / `artifact` / `compaction`），落 JSONL 或 SQLite；UI 与模型历史都从事件派生；支持按 turn 回放与 fork。

**落点**：`LibraryStore+AITurn.swift`、新增 `LibraryStore+AIEvents.swift`、扩展 `AIAuditRecord`。

**验收**：相同事件序列产生完全相同的 messages（快照测试）；撤销/回滚后 UI 与模型历史一致；会话可导出复现。

## P1-2 审批流水线与自动复核

**现状**（A 级）：[LibraryStore+AITurn.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AITurn.swift#L805-L920) 有 `requestAIApproval` 与 `aiApprovalPreview`，三档策略 + 风险分级；但没有规则库、"总是允许"不沉淀、没有自动复核。

**借鉴**：Trae 的 profile + `commandRules`（模式 → approval/execEnv）；`onRestrict: request_permission_retry_sandbox`（沙箱拒绝转人工重试）；AutoReview `verdict(rationale/risk_level/circuit_breaker)` 且**失败即转人工**；dsh 的 `tools/pre-execute → guard → execute → post-execute → result` 单调流水线。

**方案**：把审批改成四个钩子；低风险只读动作可自动放行但必须带理由；任何复核超时/异常回落到人工；用户点过"总是允许"后写入本地规则（按动作模式，不按单次对象）。

**落点**：`requestAIApproval` / `resolveAIApproval` / `aiApprovalPreview`；`AICommandRegistry` 的 `risk` / `permissions` 已是现成输入。

**验收**：自动批准只发生在只读或低风险；复核失败必转人工（L0 断言，误放行 = 0）；审批次数/任务下降 ≥ 30%。

## P1-3 记忆分层与检索注入

**现状**（A 级）：[LibraryStore+AIMemory.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AIMemory.swift#L25-L60) 单文件、20 条、200 字上限，全部拼进提示词。

**借鉴**：Trae 的 `user_profile.md`（跨项目）+ `project_memory.md`（项目规则）+ 每日 `topics.md` + `session_memory_*.jsonl`（可下钻）；dsh 的 `ctx.goals` 与 memory provider。

**方案**：三层——全局偏好（现有）、**图库记忆**（这个库的命名习惯、常用相簿、家庭成员昵称、雷区）、**会话主题摘要**（每次任务结束写一条，带任务/结果/关键 ref）；注入按当前问题做关键词匹配，未命中不注入。

**落点**：`LibraryStore+AIMemory.swift` + 新增 `LibraryStore+AIMemoryDigest.swift`；设置页加"图库记忆"分页（可查看/删除/关闭）。

**验收**：记忆注入 ≤ 300 token；L2 卡上"按用户习惯命名相簿"通过；用户可逐条删除。

## P1-4 成果物版本化

**现状**：[LibraryStore+AIArtifacts.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AIArtifacts.swift) 的成果物是单份，重新生成即覆盖。

**借鉴**：Trae `local_artifact` + `local_artifact_version`（hash / mtime / size / writer_turn），可 pin；回滚是阶段化、允许部分成功。

**方案**：成果物保留最近 N 版（默认 5），pin 的永不清理；版本记录来源轮次，便于"这次报告和上次差在哪"；清理策略与磁盘配额绑定。

**验收**：重新生成后可对比与回滚；pin 对象不被自动清理；磁盘增长有上限。

## P1-5 目标与自动续跑

**现状**：计划卡 + 任务中心（`AITaskRecord`），但计划执行完即结束，跨轮次任务需要用户再催。

**借鉴**：Trae `chat_session_goal`（objective / status / tokens_used / rounds_used）+ `ralph_loop`（自动续跑，有轮数/token 上限）；dsh `ctx.goals` + `agent/turn-stopping`。

**方案**：目标对象 + 结束前自评"是否仍欠用户一个结果"；欠则续跑（上限保护，UI 可暂停）；与后台任务、定时任务共用任务中心。

**验收**：多步任务一次输入完成率提升；无失控续跑（硬上限生效）；用户可随时暂停并保留进度。

## P2-1 能力 seam 化（为多端留口）

**现状**：能力层直接调用 `LibraryStore`；Windows 端已有独立宿主（`Luma.Windows.Core` 的 `LumaHostClient` / `SkillCodeEnvelope`），契约靠 JSON 同步。

**借鉴**：dsh 的 seam（Definition / Provider / Consumer）与"换执行环境不改工具"；Trae 的三层执行面。

**方案**：定义 4 个协议——`SearchProvider`、`PlaybackProvider`、`ArtifactSink`、`PermissionResolver`；macOS 用现有 Store 实现；其他端通过宿主协议实现。能力层只依赖协议。

**验收**：关掉某端实现时能力层可编译、可降级（返回 `unavailable`）；新增一种搜索源不改能力层。

## P2-2 声明式批量执行（PTC 的安全替代）

**借鉴**：dsh 的 PTC（`run_code` + 生成式 SDK）能把"上千条"压成一两次工具调用，但需要可沙箱化的执行环境——不适合直接搬进图库应用。

**方案**：`operate` 支持 `targets` 批量 + 声明式流水线（filter → transform → write），批上限与进度回调；与检查点、审批、撤销绑定；不执行模型生成的代码。

**验收**：3000 张照片的批量打标签轮次从 O(n) 降到 O(1)；中断可续；撤销覆盖整批。

## 不建议照搬

| 项 | 原因 |
|---|---|
| 多智能体、子任务代理与委派 | 产品已决定移除；图库任务的跨模块并行由 `search/get/understand` 的确定性 fan-out 更便宜 |
| Cordis 式全插件化 | Swift 原生单机应用没有运行时热插拔需求，抽象成本高于收益 |
| PTC 代码执行 | 需要沙箱与资源限制，安全面太大；用声明式批量替代 |
| ContextFS 虚拟路径 | 主要为远程/多工作区场景服务；单机图库收益低 |
| AutoReview 全自动 | 只在低风险只读场景开启，写操作保留人工兜底 |
| 提示词全量外置到服务端 | Luma 是本地优先，提示词应随包发布、可本地覆盖，不做远程下发依赖 |

## 落地顺序

**第 1 批（不动架构，可独立验证）**：P0-2 结果预算 → P0-1 压缩最小版 → P0-3 技能文件化（先只读）。
**第 2 批**：P0-4 分区装配 → P1-2 审批流水线 → P1-3 记忆分层。
**第 3 批**：P1-1 事件日志 → P1-4 成果物版本 → P1-5 目标 → P2 seam。

**评测复用**：`Tests/LumaAIChecks` 已有 L0 契约 / L1 路由 / L2 轨迹 / L3 模型在环。新增断言建议：

- L0：历史结构（工具调用配对、预算上限、section 稳定性、压缩不改写事实）；
- L1：技能路由、审批决策、能力开关后的 section 差异；
- L2：30 轮长会话、压缩后仍能完成原任务；
- L3：同一任务在压缩前后成功率差 ≤ 5%；
- 指标：每任务 token、审批次数、压缩触发率、长任务完成率（`AIMetrics` 已具备埋点）。

## 一句话总结

Trae 证明了一件事：**当工具足够多之后，胜负手从"能力覆盖"转向"上下文预算 + 渐进披露 + 可回滚的信任"**。Luma 的工具面已经够用，接下来最值钱的三件事是——**压缩、技能、记忆**；dsh 则给出了让这三件事长期可维护的底座：**事件日志 + 分区提示词 + 工具流水线**。