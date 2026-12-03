# 04 · deepseek-harness 架构精读（只取对 Luma 有用的部分）

来源：[dsh 架构文档](https://github.com/deepseek-ai/deepseek-harness/blob/master/docs/architecture.md)、`packages/core/system-prompt`、`packages/core/tools` 的 README（B 级证据）。dsh 目前是 developer preview，接口会变，这里只取**结构决策**，不取具体 API。

## 1. 骨架：一切皆插件（Cordis）

Cordis 的模型很小：

- 插件向共享 `ctx` 贡献三类东西：**service**、**typed event**、**reversible effect**；
- 注册是 effect，插件卸载时自动回滚；
- 没有"特权内核"，连模型适配器、工具注册表、会话日志、Agent 循环本身都是插件，都能被配置替换。

对 Luma 来说，这一层**不要照抄**（原生 Swift 单机应用做运行时插件树属于过度设计）。但它的两个推论值得记住：

1. **能力边界要能被卸载**：Luma 的模块开关（图库/影院/电视/网络）本质上就是"卸载一组能力"，如果能力注册是 effect 式的（注册即生效、注销即消失），模块关闭就不会留下半截工具；
2. **循环本身也是可替换件**：dsh 允许换掉 agent-loop。Luma 的 `runAITurn` 是 `LibraryStore` 的私有方法，改一次循环要动 Store，这也是为什么 05 章建议把"循环"抽成独立类型。

## 2. 组合方式：profile / bundle / patch

| 概念 | 含义 |
|---|---|
| profile | 一套命名组合（`web` / `headless` / `sdk` / `sdk-minimal` / `acp`），存在 Harness home，列出 bundle 顺序、外部插件、用户 patch |
| bundle | 分发行（config rows + 挂载代码），在 `package.json` 的 `dsh` 字段声明 |
| patch | 按 row id 整行替换配置或插入新行；分层顺序：profile → cordis.patch.yml → home patch → `--patch` 覆盖 |

`dsh-base` 是共享首层：模型适配器、工具、持久化、**sandbox 与审批策略**、设置、凭据、遥测；`dsh-web-app` / `dsh-headless` / `dsh-sdk-app` / `dsh-acp-app` 只是在上面加"入口形态"。

这个分法解决的是产品化问题：**同一套 Agent 内核，换个入口就是 IDE 助手 / 无头批处理 / SDK / 自动化协议**。Luma 的多端（macOS / iOS / Android / Windows / TV）迟早会遇到同一问题：核心能力一致，入口与执行面不同。

## 3. 七个核心包

| 包 | 负责 | 关键约束 |
|---|---|---|
| `core/session` | append-only `SessionEvent` 日志 + 内存 store | **模型可见 = 必须入日志**；`deriveMessages()` 从日志投影模型历史 |
| `core/system-prompt` | section 注册 + 工具 schema 装配 | section 有 order/name；支持完整替换与"下线通知"；动态上下文以 user 快照落盘，只有变化或压缩丢失才重写 |
| `core/tools` | 作用域工具注册表 + 受控执行流水线 | 每步冻结 `ToolStep`；权限/守门/包装/后处理分层；工具 guidance 随工具可见性渲染 |
| `core/agent` | `Agent` 接口、注册表、`agent/*` 事件 | 事件可观察、可拦截 |
| `core/agent-loop` | 默认驱动器 | turn/step 生命周期、重试、压缩后重建 system |
| `core/scope` | 按 Agent 的作用域注册原语 | 近者覆盖远者，卸载即恢复 |
| `llm/llm` | 消息与流式词表 + 适配器缝 | 换模型 = 换 provider |

其中 `session` 是最有借鉴价值的一个：**会话日志是唯一事实源，UI、评测、fork、转录、遥测全部从它派生**。Luma 现在的模型历史是"从 UI 消息数组推导 + 按轮数截断"，两套状态容易漂移。

## 4. turn / step 流程

dsh 把一次交互拆得很清楚：

```
turn/start
  claim 输入 → 快照模型选择 → 捕获 ToolStep → 装配 sections + 工具 schema
  → agent/pre-step（可 reject / rewrite）
  → step/start
      agent/request → prepareCall → 提交 system/message 更新
      → 追加 user/message → 从日志派生模型历史
      → 流式响应（agent/assistant-stream chunk*）
      → tool/call → tools/pre-execute → tools/execute → tools/post-execute → tool/result
  → step/end
  → 还有工具欠一次请求，或新输入到达 → 下一个 step
turn/end
```

三个细节：

- **重试保留装配与 ToolStep**，模型不会在重试时"看到不同的工具集"；
- **压缩后重建 system head**：`After a logged compaction summary ... replace the initial system node with the captured instructions`；
- **失败的 step 要记录缺失的工具结果**，避免历史里出现"有调用没结果"的结构破坏。

## 5. capability seam：可替换的不是"工具"，是"能力"

seam = Service Definition（接口）+ Service Provider（实现）+ Consumer（通常是模型可见工具）。文档里的例子很能说明价值：

> Filesystem 与 subprocess provider 共享同一个执行世界；把它们指向远程沙箱，Bash、PTY、LSP 会一起搬走，不需要为每个 provider 分叉。

也就是说：**换执行环境不该改工具，只该换 provider**。Trae 的 `AI_NATIVE_ENV=desktop|plugin_remote|desktop_ssh` 是同一条思路的工业实现。

Luma 的可迁移版本（05 章会展开）：

| seam | 定义 | 本地实现 | 未来实现 |
|---|---|---|---|
| `SearchProvider` | 按 ref 检索 | 本地图库 / 影院 / 资源 | 云端索引、远程图库 |
| `PlaybackProvider` | 播放与控制 | PlaybackCore | 远程/投屏 |
| `ArtifactSink` | 成果物落盘 | 本地成果物 | 云同步 |
| `PermissionResolver` | 动作 → 风险/审批 | 本地策略 | 企业策略下发 |

## 6. 工具包：定义、守门、流水线

`defineTool` 的字段很克制：`name`、`description`、`parameters`（带类型 DSL）、`output`（schema + render）、`execute`。几个设计决策值得抄：

1. **`guidance` 是提示词 section**：只有该工具对当前 Agent 可见时才渲染。工具下线，说明文字一起消失，不会留下"模型知道有个工具但调不到"；
2. **注册表可组合**：`include()` 读另一个注册表的条目，来源保留所有权；同名冲突在查询/调用时显式失败（`INVALID_TOOL_COMPOSITION`）；
3. **按 Agent 收窄**：`restrict({allow, deny})` 取交集，被禁用的工具连 guidance 都不渲染；
4. **流水线分层且单调**：`tools/pre-execute`（可 allow/deny/ask）→ 注册的 **monotonic guard**（一旦 deny 不可被后续改写）→ `tools/execute`（超时/重试包装）→ `tools/post-execute`（替换内容、附加上下文）→ `finalizeContent` → `tools/result`（只观察）；
5. **错误不终止回合**：未知工具、参数非法、工具抛错都是结构化错误回给模型，回合继续；
6. **PTC（programmatic tool calling）**：另一种 root registry 只暴露 `run_code`，把工具声明成生成式 SDK，让模型写程序批量调用。适合"一次处理上千条"的场景，但要求执行环境可沙箱化。

## 7. 事件三分法

| 域 | 例子 | 用途 |
|---|---|---|
| session event | `turn/*`、`step/*`、`system/message`、`assistant/message`、`tool/*` | 必须活过重载的事实，落日志 |
| agent event | `agent/inbox`、`step`、`status`、`request`、`validation`、`continuation` | 观察/拦截飞行中的工作 |
| capability event | `fs/*`、`tools/*`、`telemetry/*` | 把策略与适配器挂到缝上，不 import 循环 |

Luma 现在用 Combine/SwiftUI 状态直接驱动 UI，缺的是"会话事实"这一层。dsh 的分法给出了一条低风险迁移路径：**先落 session event，再让 UI 与模型历史都从它投影**。

## 8. 其他可直接借用的积木

| 积木 | 说明 | 对 Luma 的用途 |
|---|---|---|
| `ctx.goals` | 同一会话内的目标，带 `objective` 与 `agent/*` 续跑 | 多轮任务"做到底" |
| `ctx.jobs` / `job_*` 工具 | 后台作业注册与读写 | 长任务、批量导入/导出 |
| `ctx.commands` | 人类命令，不经过模型回合 | "斜杠命令"式的确定性操作 |
| `ctx.webhookRuntime` | 外部 webhook 启动会话 | 定时/事件触发（Luma 已有 schedule，可对接） |
| `agent.inject()` | 把上下文注入下一次请求 | 上下文刷新（播放进度、选中变化） |
| fork | 按 turn 边界分叉，写入父前缀 | "从这里重来"、A/B 对比 |
| 会话持久化后端 | `create/open/stat/list/export` | 云端图库/多端同步会话 |

## 9. 对 Luma 的五条最小结论

1. **先有事实源，再有 UI**：session event log + `deriveMessages`，是压缩、fork、评测、审计的共同底座；
2. **提示词分区化**：section + 动态上下文快照，能力开关即 section 开关；
3. **工具治理成流水线**：权限 → 守门 → 执行 → 后处理，每层可单独演进；
4. **seam 化执行面**：为多端与远程图库预留，不在工具里写死 Store；
5. **不要为了架构而架构**：Cordis 的插件树、PTC 的代码执行、Agent Teams，对单机图库应用都是负收益（见 05 章"不建议照搬"）。