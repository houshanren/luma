# 03 · 上下文工程：提示词、压缩、技能、记忆、成果物

这一章是 Trae 相对 Luma 差距最大、也最值得抄的部分。核心判断：**Agent 的上限由上下文治理决定，而不是工具数量**。

## 1. 提示词不是一大段字符串，而是"分区 + 快照"

dsh 的 `core/system-prompt` 把提示词拆成可注册的 section：

| 概念 | 语义 |
|---|---|
| `PromptSection` | 有 `name`、`order`、`text`（静态或按装配上下文求值）；按 order 升序拼接，同名时"最近的 scope 赢、同 scope 最新注册赢" |
| `complete` | 允许某个 section 声明为"完整提示词"，装配仍会跑完协作流程，但最后只保留它 |
| `replacement` / `retirement` | 内容变化、能力下线时要给模型一句"变更通知"，而不是悄悄换掉 |
| `PromptContext` | 动态上下文（当前范围、选中、播放进度、编辑器状态），以 user 角色快照落进会话；**只有变化或压缩丢失时才重新写** |

Trae 是同一思路的工程版：符号里有 `prompt_template_optimize_user_input_system_prompt`、`prompt_template_generate_session_title_system_prompt` 等一批模板，以及独立的 `domain/context_resolver/resolvers/`：

```
context_resolver/resolvers/
├── rule/            工作区规则（.trae/rules、AGENTS.md 一类）
├── file_diff/       当前改动与 diff 摘要
├── mention/         @ 提及的文件 / 图库对象
├── terminal/        终端上下文（含最近命令与状态）
└── ...              workspace_status / activeTextEditor / git 信息
```

字符串里还能看到装配变量清单：`workspace_rule`、`global_rule`、`environment_context`、`sandbox_mode`、`available_tools`、`sub_agents`、`mcp_server_list`、`todo_list`、`plan_mode_triggered`、`language_settings`……**提示词是这些变量的投影，变量由解析器提供**。

对 Luma 的直接启发：现在 `AICapabilityCatalog` 与 `LibraryStore+AICapabilities` 里的工具描述是"写死的中文长描述"，技能是"写死的 prompt 模板"。改成 section 化之后，至少三件事变简单：

- 能力开关 = section 开关（`read_url` 不开启就不渲染那一节）；
- 工具 guidance 只在工具在场时渲染（dsh 的 `guidance` 就是这么做的）；
- 同一份事实只维护一次（能力清单由代码生成，不再手写第二份）。

## 2. 压缩：微压缩 → 摘要 → 截断 → 恢复

`libharness` 里有一个独立 crate `harness_compaction_module`，暴露 `new_context` / `trim_context`；数据库表里则明确记录了每条消息的压缩状态：

```
summarized_above, micro_compacted, truncated_above, micro_compact_strategy,
compress_token_usage, accumulated_summary
```

这四列就是四种处理结果：

| 字段 | 含义 | 典型触发 |
|---|---|---|
| `micro_compacted` | 单条消息内的"微压缩"（大工具输出裁剪、只留头尾与关键行） | 单条结果超阈值 |
| `summarized_above` | 上方历史被折叠成摘要 | 会话 token 超过比例阈值 |
| `truncated_above` | 直接丢弃最早的内容（最粗暴，兜底） | 摘要也放不下时 |
| `accumulated_summary` | 多次摘要的累积，避免"摘要的摘要"失真 | 每轮压缩后更新 |

配套的策略开关（`v3_*`，值由动态配置下发，二进制里只有字段名）：

```
v3_micro_compact_policy / v3_micro_compact_config
v3_micro_compact_trigger_token_ratio
v3_compaction_token_limit_ratio / v3_async_compaction_token_limit_ratio
v3_read_max_token_limit / v3_read_token_limit_enabled / v3_read_dedup_enabled
v3_ls_max_result_chars / v3_snippet_content_max_char_count
v3_solo_coder_compaction_restore_char_budget
v3_solo_coder_cumulative_compaction_strategy
```

三个工程细节特别值钱：

1. **异步压缩**：`async_compaction_token_limit_ratio` 说明压缩不阻塞当前回合，后台算好再替换历史；
2. **压缩后恢复**：`domain/plan/context_obtainer/post_compact_restore` + `ralph_loop/restore` + `v3_solo_coder_compaction_restore_char_budget`——压缩不是"删掉就完事"，而是要把**当前范围、正在看的对象、计划、成果物、用户约束**重新注入；
3. **注入式自检**：`~/.trae/.../checkpoint.sh` 里只有一句中文提示，要求模型在每次调用工具前自问"我的上下文里还有没有 RFC 全文（而不是摘要）？没有就重新读原文件"。这是"压缩导致原始约束丢失"的廉价补丁，思路可以借鉴（不一定用脚本，放在每轮 system 提醒里同样有效）。

> Luma 现状（A 级证据）：[LibraryStore+AITurn.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AITurn.swift#L287-L289) 里历史是 `aiMessages.dropLast().suffix(max(2, historyRounds * 2))`——**按轮数截断，没有 token 计量、没有摘要、没有压缩后恢复**。长任务里第 1 轮定下的范围与约束会在第 N 轮悄悄消失，而且截断点可能切断 `tool_call` 与 `tool_result` 的配对。

## 3. 工具结果也要有预算

Trae 把"结果治理"拆成了独立模块（见 02 章第 8 节），这里只强调与 Luma 最相关的三条：

| 机制 | 解决的问题 | Luma 对应 |
|---|---|---|
| 读去重（`file_read_state`） | 模型反复读同一对象，浪费上下文 | `get` 可以返回同一条目多次，无去重 |
| 媒体预算（`media_budget`） | 图片直接进上下文导致 token 爆炸 | `understand` 会带图，但无 token 估算与配额 |
| 大输出落盘（`output_file`） | 工具返回几万字，模型只看几百字 | 报告/清单类结果直接整段返回 |

Luma 已有候选照片 24/40/64 上限与结果截断，但缺的是**统一预算**：token 估算、单条上限、超限分批、去重。

## 4. 技能：从"提示词按钮"升级为"可装载能力包"

`~/.trae/builtin_skills/TRAE-debugger/SKILL.md` 是一个完整样本（A 级证据），结构值得逐段拆：

```markdown
---
name: TRAE-debugger
description: 用于调试需要采集运行时证据的复杂、可复现问题……仅当用户直接要求调试、排查、诊断、定位根因或采集运行时证据……（很长的"何时不用"）
---

# Debugger Skill

## Pre-Activation Intent Gate        ← 意图门槛：只说"卡顿/空白/崩溃"不算调试
## Pre-Activation Selection Gate     ← 选择门槛：有专用技能/用户偏好时先让位
## Pre-Activation Complexity Gate    ← 复杂度门槛：静态分析能定位就不启用
## Activation Boundary               ← 三条都满足才启用
## Post-Selection Bootstrap Protocol ← 启用后第一步必须做什么（禁止改业务逻辑、先建 debug-<id>.md、先插桩）
```

四个设计点：

1. **frontmatter 只有 `name` + `description`**：目录里能看到的只有这两项，正文按需读取——这就是"渐进披露"的成本模型：N 个技能 = N 行描述，而不是 N 篇提示词；
2. **description 同时写"何时用"和"何时不用"**：把误触发挡在装载之前；
3. **准入门槛（gates）是正文的第一等公民**：高风险技能（调试、评审、生成小程序）都要求模型先自证意图，避免"看到关键词就开工"；
4. **启用后强制第一步**：建记录文件、列假设、只允许插桩——把流程约束写进技能，而不是靠模型自觉。

配套的状态管理（`~/.trae/skill-config.json`）：

| 字段 | 作用 |
|---|---|
| `disabledSkills` / `deletedSkills` | 用户级禁用与删除 |
| `managedSkills`（`marketplace`） | 来自市场的技能 |
| `builtinSkillStatus` | 内置技能灰度（如 `TRAE-dynamic-ui: false`） |
| `trial_store`（Rust 侧） | **试用技能只在本轮有效**，下轮要重新 `SkillRecommend` 安装 |

还有 `enable_compact_skill_content`：技能正文也可以被压缩，避免"装了技能反而挤掉任务上下文"。

> Luma 现状（A 级证据）：[AISkillLibrary.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Services/AI/AISkillLibrary.swift#L21-L40) 是一个 `static let skills: [AISkill]`，字段是 `title/summary/prompt/writes`，`prompt` 是完整指令。它解决的是"用户点一下怎么说"，不是"模型按需装载能力"。结果是：技能不能分模块装载、不能灰度、不能只注入描述、也没法给高风险技能设门槛。

## 5. 记忆：三层 + 检索注入

`~/.trae/memory` 的结构（A 级证据）值得直接抄：

```
memory/
├── user_profile.md                          # 跨项目用户画像（沟通风格、数据偏好、审美偏好……）
└── projects/
    └── <编码后的项目路径>/
        ├── project_memory.md                # 项目级规则、约束、约定（代码里叫 project_memento）
        └── 20261201/
            ├── topics.md                    # 当天主题摘要；每条带 [session_id: xxx | 时间]
            └── session_memory_<id>.jsonl    # 会话级逐条记录（任务、文件、决策）
```

三个关键点：

1. **分层**：用户画像（跨项目）→ 项目记忆（跨会话）→ 会话记忆（单次）。不同层的注入时机不同，不是一锅端；
2. **检索而不是全量注入**：`topics.md` 是索引，命中关键词后再下钻 `session_memory_*.jsonl`；Rust 侧有 `contextfs/memory_provider`、`shallow_memento`、`condense_shallow_memento`（浅记忆压缩）；
3. **模型可写**：`manage_core_memory` 工具让模型自己决定"这条值得长期记住"，并落成文件；`project_memento_cut_length` / `refresh_project_memento_mode` 控制写入策略。

> Luma 现状（A 级证据）：[LibraryStore+AIMemory.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/AI/LibraryStore+AIMemory.swift#L25-L60) 是单文件 `memory.json`，最多 20 条，上限 200 字，全部拼进提示词。它更像"用户偏好便签"，缺**图库级记忆**（这个库的命名习惯、常用相簿、家庭成员、雷区）与**会话摘要**（上次聊到哪）。

## 6. 成果物：版本化 + 可固定

`local_artifact` / `local_artifact_version` 两张表（A 级证据）：

```sql
local_artifact(artifact_id, entry_key, display_name, latest_version,
               latest_mime_type, latest_size, latest_mtime, pinned_at,
               thumbnail_uri, creator_session_id, creator_turn_id)
local_artifact_version(artifact_id, version, path, hash, mtime, mime_type,
                       size, writer_type, writer_session_id, writer_turn_id)
```

含义：**每个成果物是"逻辑对象 + 多版本"**，可 pin、可回溯、可知道是哪一轮写出来的。`revert_message` 里还有 "local artifact apply failed; main revert continues"，说明成果物回滚与文件回滚是同一套阶段化机制。

Luma 已有成果物（相簿 / 片单 / 报告 / 回忆影片），但没有版本概念——重新生成会覆盖，无法对比、无法回滚。

## 7. 小结

| 能力 | Trae / dsh | Luma 现状 | 差距 |
|---|---|---|---|
| 提示词装配 | 命名 section + 动态上下文快照 + 变更通知 | 拼接长字符串（工具描述写死在代码里） | 大 |
| 历史压缩 | 微压缩 / 摘要 / 截断 / 压缩后恢复 / 异步 | 按轮数截断 | **最大** |
| 工具结果预算 | 去重 / 单体上限 / 落盘 / 媒体预算 | 部分截断，无统一预算 | 中 |
| 技能 | SKILL.md + 描述级披露 + 门槛 + 灰度 + 试用 | 静态 prompt 按钮 | 大 |
| 记忆 | 用户 / 项目 / 会话三层 + 检索注入 | 单文件 20 条偏好 | 大 |
| 成果物 | 逻辑对象 + 版本 + pin | 单版本 | 中 |