# 02 · Agent 运行时：循环、工具、审批与回滚

## 1. 一次"任务"的最小单位

Trae 的数据库与事件名显示，它把会话拆成四层（与 dsh 的 turn/step 同构）：

| 概念 | 证据 | 含义 |
|---|---|---|
| Session | `chat_session`、`history_v2_id` | 一段对话；可 fork、可恢复、可导出 |
| Turn | `chat_turn`、`turn_id`、`turn_record` | 一次用户输入到"不再欠模型请求"之间 |
| Step | `struct ToolStep`、`last_batch_seq` | 一次模型请求 + 它发出的所有工具调用 |
| ToolCall | `toolcall_*` 事件、`tool_call_id` | 单个工具调用，带参数摘要、结果、耗时、审批结论 |

关键设计：**Step 开始时冻结工具集**。字符串里有 `struct ToolStep` 与 "A step uses the tools set before it starts"，配合 `tool_cache`、`strict_parallel_tool_executor`：同一批工具调用并行执行，但工具**定义**在本步内不再变化。这样模型不会"看到 A 版 schema、调到 B 版实现"。

## 2. 工具清单（从符号表还原）

按目录统计（`domain/toolcall/tools/*`），可直接看出它的工具面有多大：

| 分组 | 工具 | 说明 |
|---|---|---|
| 文件 | `read` `write_to_file` `edit` `multi_edit` `apply_patch` `delete_file` `safe_rm` `ls` `view_folder` `view_file` `file_search` `glob` `grep` `search_codebase` | 读、改、搜三条线分开；`safe_rm` 走回收站 |
| 终端 | `run_command` `shell_tool` `check_command_status` `check_command_status_v3` `exec` `codex_exec_command` `codex_write_stdin` `background_task` `monitor_task` | 长命令后台化，状态另查 |
| 网络 | `web_search` `web_fetch` | 检索与抓取分离 |
| 浏览器 | `browser_use`（含 `browser_lock/unlock/record/auto_screenshot`） | 独占锁 + 用户接管 |
| 元能力 | `tool_search` `skill` `skill_recommend` `run_agent` `task_create` `todo_write` `schedule` `workflow` `finish` `agent_finish` `request_user_input` `request_authorization` | 发现工具、装技能、建子任务、维护待办、定时、结束 |
| MCP | `run_mcp` `list_mcp_resources` `list_mcp_resource_templates` | MCP 资源也能直接读 |
| 多模态 | `view_image` `read_image` `read_video` `generate_image` `grounding` `poppler` | 图片走独立预算；PDF 用 poppler |
| 记忆 | `manage_core_memory` `condense_shallow_memento` | 长记忆的写入口 |
| 诊断 | `special_get_diagnostics_after_finish` | 改完必须看诊断（见下） |

两个细节值得注意：

1. **`finish` 与 `agent_finish` 分开**：`finish` 带 `watermark` 子模块，用于"防假完成"——没真正落地就结束会被标记；`agent_finish` 用于子任务代理收口。
2. **`tool_search` 是两段式工具暴露**：字符串里有 `NativeToolSearchCall`、`tool_search_call` / `tool_search_output`，以及工具描述 "Execute a tool discovered by ToolSearch using its returned name and object parameters."。也就是说：**常驻给模型的不是全部工具，而是一小撮 + 一个"搜索工具"的工具**；搜到之后才拿到具体 schema 并执行。这是"工具总数不随模块增长"的另一条路（Luma 走的是 `operate` 动作注册表 + `help`，见 05 章对比）。

## 3. 工具执行流水线

```
模型 tool_call
  → 参数校验（空路径、非法 ref 直接拒绝）
  → 权限判定：Allow / Ask / Deny（命令 AST 检查、脚本静态审查、MCP 规则、企业黑名单）
  → 审批形态：User Review / Auto Review（LLM 复核器） / Sandbox 降级重试
  → 沙箱策略：进程规则、文件读写白名单、网络 deny、dry-run 记录
  → 执行（并行批、超时、可取消；长任务转后台）
  → 结果投影：截断、去重、落盘引用（output_file）、媒体 token 预算
  → 冻结结果 + 审计（toolcall 记录、Slack/遥测）
```

字符串里的枚举能看出审批判定不止两档：

```
Run / AutoReview / Skip / Retry / AskUser / Unknown / Manual
```

`ToolWaitPolicy` 支持 `alwaysAsk` / `alwaysRun` / `wait` / `continue`，`ContextMeta` 里还有 `allowList` / `denyList`——即**策略可以按工具、按上下文、按等待行为三个维度组合**，而不是一个全局开关。

## 4. 权限模型：profile + 规则 + 场景

`~/.trae/permission/global.json` 是一份完整的权限 DSL（A 级证据，节选）：

```jsonc
{
  "customProfiles": {
    "defaultCustomProfile": {
      "shellSandbox": {
        "enable": true,
        "onRestrict": "request_permission_retry_sandbox"   // 沙箱拒绝后不是失败，而是申请提权重试
      },
      "approval": {
        "reviewer": "user",
        "sceneRules": {
          "commandAstDangerChecker": true,     // 命令 AST 危险检查
          "shellFileProtection": false,
          "deleteToolApproval": false,
          "mcpToolApproval": false
        }
      },
      "filesystem": { "default": "read_only" },  // 默认只读
      "network": { "default": "allow" }
    }
  },
  "rules": {
    "commandRules": {
      "git *":  { "approval": "allow", "execEnv": "host" },
      "rm *":   { "approval": "allow", "execEnv": "host" },
      "python3 *": { "approval": "allow", "execEnv": "host" }
    }
  },
  "resourceAuthorization": { "filesystem": { "readWrite": [], "readOnly": [] } },
  "activeProfileId": "full_access"
}
```

四个可借鉴点：

1. **默认最小权限**（文件只读、网络显式配置），"全权限"是一个命名 profile，而不是默认值；
2. **规则可学习、可持久化**：`python3 *` 这类"模式 → 结论"的规则，是用户点过"总是允许"之后沉淀下来的（`alwaysRun`），对应 Luma 现在只有"本次/总是"的弹窗，没有规则库；
3. **提权重试而不是硬失败**：`onRestrict: request_permission_retry_sandbox`——沙箱拒绝后转人工审批，批了就以放宽模式重试，工具实现不用感知；
4. **静态安全检查前置**：`commandAstDangerChecker`、`domain/permission/script_safety`——对脚本做 AST/危险操作扫描，危险命令不执行但要给模型解释（字符串里有 "The command has already executed... Do not execute, source, copy, move, or upload this script." 这类注入防护文案）。

## 5. Auto Review：让"审批疲劳"可解

`harness/auto-review/src/reviewer_workflow.rs` + `domain/plan/simple_service_v2/auto_review_*` 是一套"模型审模型"的机制：

| 字段 | 作用 |
|---|---|
| `target_tool_call_id` / `reviewer_agent_run_id` | 复核对象与复核者，二者隔离 |
| `verdict.outcome` | allow / ask / deny |
| `risk_level` | 风险分级，供 UI 与策略用 |
| `user_authorization` | 用户既有授权是否覆盖本次动作 |
| `rationale` | 给用户看的理由（可折叠） |
| `circuit_breaker_reason` | 复核循环熔断（防死循环） |
| `fallback_to_manual_confirmation` | 复核超时/异常时**回落到人工**，不是放行 |

日志字符串进一步说明了它的保守性：`[AutoReviewReviewer] finished without terminal decision, falling back to manual wait`、`[Guardian] timeout - falling back to manual confirmation`、`empty result - failed closed`。**"复核器挂了 = 按最严处理"** 是这条链路的核心原则。

## 6. 回滚：快照 + 反向补偿

`domain/snapshot/{snapshot_service,revert_files}` 与 `revert_message:*` 一串日志，能看出回滚是多资源协同：

```
revert_message: pre-hook state prepared, firing hook
revert_message: snapshot stage failed
revert_message: deletion plan apply failed
revert_message: local artifact apply failed; main revert continues   ← 单项失败不阻断整体
revert_message: failed to clear file read state
revert_message: cloud history sync ...
```

含义：

- 回滚对象不止文件，还包括**删除计划**与**本地成果物（local artifact）**；
- 每一步是独立阶段，单项失败记录后继续，最后给出"部分成功"的结论；
- 回滚后要清理 `file_read_state`（否则模型会以为文件还是旧内容）——这一点很容易漏。

Luma 已有检查点与撤销（`LibraryStore+AITurn.swift` 的 `checkpoint` 相关逻辑），但 Trae 这套"**阶段化 + 部分成功 + 读状态失效**"的写法值得直接对齐。

## 7. 后台、定时与"目标循环"

| 机制 | 证据 | 用途 |
|---|---|---|
| 后台任务 | `background_task` / `monitor_task` / `task_create` / `task/service_v2` | 长命令、子任务不阻塞对话 |
| 定时任务 | `schedule/{service,worker,local_backend}`、`scheduled_tasks` 表 | "每天 9 点生成图库日报"这类 |
| 目标 | `chat_session_goal`（`objective` / `status` / `tokens_used` / `rounds_used`）、日志 `No active goal found` | 同一会话内的持续目标，带预算 |
| 自动续跑 | `ralph_loop/{evaluator,aggregation,restore}`、`is_auto_continuation`、`ralph_loop_max_round` | 模型说"还没做完"时自动再来一轮，有轮数与 token 上限 |
| 待办 | `todo_write`、`merged_todo_list`、`history_todo_list` | 多步任务的进度对用户可见 |

这四件事组合起来，才是"一句话进去，几十分钟后回来看结果"的产品形态。Luma 已有任务中心与定时任务，但**目标（跨轮次的 objective + 预算）与自动续跑**还是空白，这是 05 章的 P1 项。

## 8. 结果治理：截断、去重、落盘、媒体预算

`toolcall/` 下有几个专门模块，说明"工具返回什么"被当成一等公民：

| 模块 | 作用 |
|---|---|
| `output_file` | 大输出落盘，模型只拿引用 + 预览，避免撑爆上下文 |
| `file_read_state/manager` | 记录"这个文件/这段内容已经读过"，重复读直接给摘要，防止模型循环读同一文件 |
| `media_budget` | 图片/视频的 token 估算与配额，超预算分批或降采样 |
| `v3_snippet_content_max_char_count`、`v3_ls_max_result_chars`、`v3_read_max_token_limit` | 各类结果的字符/token 上限 |
| `v3_read_dedup_enabled`、`v3_read_precheck_enabled` | 读前校验（路径、范围）与去重 |

再配合 `v3_require_get_diagnostics_after_edit`（改完必须拿诊断）与 `fix_lint_err_aft_fin`（收尾前修 lint），形成一条"**改 → 验 → 再改**"的闭环约束。

## 9. 小结

| 机制 | Trae 的做法 | 对我们的启发 |
|---|---|---|
| 工具面控制 | 小常驻集 + `tool_search` 两段式 | 动作多时用"发现→执行"，而不是全量 schema |
| 权限 | profile + 规则库 + 场景开关 + 沙箱提权重试 | 把"总是允许"沉淀成规则，而不是每次弹窗 |
| 审批 | 人工 / 模型复核（失败即转人工）/ 熔断 | 高风险写操作可用复核器降疲劳，但必须 fail-closed |
| 回滚 | 阶段化、部分成功、读状态失效 | 撤销要覆盖成果物与删除计划，不只是文件 |
| 长任务 | 后台任务 + 定时 + 目标 + 自动续跑 | 从"一轮对话"升级到"一个目标" |
| 结果 | 截断/去重/落盘/媒体预算/诊断闭环 | 上下文预算要从工具返回端就开始管 |