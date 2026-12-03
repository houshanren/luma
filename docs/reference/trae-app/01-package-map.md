# 01 · 包结构与模块边界

## 1. 应用壳

Trae 是 VSCode 分支，AI 部分只占壳的一小片：

| 路径 | 大小 | 内容 |
|---|---:|---|
| `Contents/Resources/app/out/` | 61 MB | VSCode 主进程与工作台（`main.js` 3.3 MB，`vs/` 51 MB） |
| `Contents/Resources/app/extensions/` | 174 MB | 109 个内置扩展；AI 相关有 `ai-completion`（45 MB）、`byted-solo.builtin-mcp`（8.9 MB）、`byted-icube.integrations-extended`（32 MB） |
| `Contents/Resources/app/modules/` | 577 MB | **真正的 AI 内核**：`ai-agent` / `sandbox` / `ckg` / `browser-bridge` |
| `Contents/Resources/app/node_modules/` | 242 MB | Electron 主进程依赖 |

`package.json` 里的关键信息可以直接读出来：产品名 `Trae`、版本 `1.107.1`、`main: ./out/main.js`、Electron `@aha-kit/electron@39.2.7`，以及一堆 `@byted-icube/*` 内部包（`ai-modules-chat`、`trae-network-client`、`solo-lite`、`mcp` 客户端）。也就是说：**聊天 UI 走内部 Web 组件，Agent 能力走本地模块服务**，不是纯前端插件。

## 2. 四个本地模块

```
Contents/Resources/app/modules/
├── ai-agent/          Agent 服务：Rust 动态库 + start.sh + ctx-cli
│   ├── libharness.dylib      ~196 MB   Agent 循环 / 上下文装配 / 压缩 / 审批复核
│   ├── libai_agent.dylib     ~252 MB   产品域：plan / toolcall / skill / memory / schedule / ckg
│   ├── libtoolhost.dylib     ~63 MB    OS 侧执行器客户端（工具宿主）
│   ├── libsscronet.dylib      7 MB     网络栈（TTNet）
│   ├── bin/ctx-cli            5.4 MB   ContextFS 命令行（ls/cat/write/grep/glob/mkdir/rm）
│   ├── start.sh                        启动脚本：设置 DB_PATH、FILE_BASE_DIR、AI_NATIVE_ENV
│   └── checkpoint.sh                   注入式"上下文自检"脚本（见 03 章）
├── sandbox/           trae-sandbox + libsandbox.dylib + crashpad
├── ckg/               代码知识图谱二进制（跨文件检索/索引）
└── browser-bridge/    浏览器自动化桥（browser_use 工具的执行端）
```

`start.sh` 暴露了几个关键设计：

- `DB_PATH=$ICUBE_MODULAR_DATA_DIR/ai-agent/database.db`：会话、消息、工具调用、技能、记忆全部落 SQLite；
- `FILE_BASE_DIR=.../ai-agent/snapshot`：**文件快照目录**，撤销/回滚的物理载体；
- `AI_NATIVE_ENV=desktop | plugin_remote | desktop_ssh`：同一份内核跑本地、远程插件与 SSH 三种形态（为云端/远程开发准备的"执行面可替换"）。

`meta.json` 里 `connections.socket.port = 40005`：Electron 主进程通过本地 socket 与 Agent 服务通信，**Agent 可以脱离 UI 独立存活**（这也是后台任务、定时任务、云端任务能成立的前提）。

## 3. 三层执行面（这是 Trae 最值得学的地方）

模型要"动东西"，Trae 不直接调 Node API，而是分成三层：

| 层 | 组件 | 职责 | 对模型的可见形态 |
|---|---|---|---|
| 虚拟文件层 | ContextFS + `ctx-cli` | 把工作区、附件、产物、记忆映射成 `context://` 虚拟路径，统一 `ls/cat/grep/glob/write` | `read` / `ls` / `grep` / `glob` / `write` 等工具 |
| 工具宿主层 | `libtoolhost`（`toolhost::icube::{file,terminal,search,mcp,skill,browser,ckg}`） | 真正的 OS 操作：进程、终端、ripgrep、MCP 转发、快照 | `run_command` / `check_command_status` / `run_mcp` / `browser_use` |
| 沙箱层 | `trae-sandbox` + `libsandbox.dylib` | 进程级限制、文件读写白名单、网络 deny、回收站与 dry-run | 不是工具，是执行前的策略拦截 |

好处很直接：**换执行环境（本地 → 远程 → VM）不需要改工具定义**。`start.sh` 里 `AI_NATIVE_ENV` 的三态、`sandbox_mode` 的 `in_sandbox / out_sandbox`，以及 `shell_execute_strategy=tool_host` 的日志字符串，都指向同一件事：工具是契约，执行面是可插拔后端。

> 对照 Luma：`Sources/Luma/Store/AI/LibraryStore+AI*.swift` 里工具直接调用 Store 方法，进程内执行。单机场景没问题，但如果要做"iOS/Android/Windows 共用一套 AI 能力"或"远程图库/云端图库"的写操作，就需要先把执行面抽成协议，否则平台分叉会写进每个工具里。

## 4. `~/.trae` 数据目录

这是"提示词与策略"最集中的地方，也是反编译里信息密度最高的目录：

| 路径 | 作用 | 关键发现 |
|---|---|---|
| `permission/global.json` | 权限配置 | profile + 场景规则 + 命令规则 + 资源授权（详见 02 章） |
| `builtin_skills/<name>/SKILL.md` | 内置技能 | YAML frontmatter（`name` / `description`）+ 分级"准入门槛" |
| `skills/<name>/` | 用户/市场技能 | `marketplaceSkills` 里映射到 `trae/doc-page`、`trae/ppt-page` |
| `skill-config.json` | 技能开关 | 禁用列表、受管技能、内置技能灰度、已删除列表 |
| `plugins/trae-remote-official/<name>/<ver>/` | 插件包 | `manifest.json` + `connector.json` + `skills/` + 平台二进制（如 `lark-cli`） |
| `memory/user_profile.md` | 跨项目用户画像 | 中文偏好清单，按"沟通/数据/交付/架构"分组 |
| `memory/projects/<编码路径>/<日期>/topics.md` | 项目级主题摘要 | 每条带 `session_id` 与时间戳，可作为下钻索引 |
| `memory/projects/<编码路径>/<日期>/session_memory_*.jsonl` | 会话级记忆 | 逐条任务/文件/决策记录 |
| `toolhost/native-runcommand-snapshots/` | 终端快照 | 命令执行前后的环境快照 |
| `work/.trae/toolcall-output/` | 工具输出缓存 | 大输出落盘，模型只拿引用 |

一个值得注意的细节：`installed-plugins.json` 把插件能力拆成四种"可装载物"——`skills`、`connector`（OAuth 连接器）、`mcpServers`、`binaries`（带 sha256 与平台矩阵）。**插件不是一堆 if-else，而是"技能 + 连接器 + MCP + 二进制"四类声明**，装完即可被 Agent 发现。

## 5. 原生库里能读到的架构事实

`strings` 里的 Rust 源码路径是最可靠的证据（选取有解释力的）：

```
modules/ai-agent/src/domain/
├── plan/simple_service_v2/        主循环（assistant_session / tool_cache / strict_parallel_tool_executor / auto_review_*）
├── toolcall/tools/<tool>/         每个工具一个目录（read / edit / run_command / shell_tool / todo_write / skill / run_mcp ...）
├── toolcall/{file_read_state,media_budget,tool_policy,output_file}
├── context_resolver/resolvers/    rule / file_diff / mention / terminal ... 上下文解析器
├── permission/{command_policy,script_safety,resolver,adapter}
├── snapshot/{snapshot_service,revert_files}
├── skill/{builtin_loader,sync,generated_sync,trial_store,config}
├── memory/memento/{...}           core memory + shallow memento
├── ralph_loop/{evaluator,aggregation,restore,context_runtime}
├── todo_list / task / schedule / goal（chat_session_goal 表）
├── understanding/ckg/             代码知识图谱检索
├── rule/                          .trae/rules 等规则文件
└── plugin/{service,design/*}      插件与设计库导入

harness/
├── server/{turn,worktree,history,...}
├── auto-review/src/reviewer_workflow.rs   审批复核工作流
└── compaction_module（trim_context / new_context）
```

`libharness` 里还能读到 `harness_compaction_module::new_context` / `trim_context`，以及一批 `v3_*` 策略开关（下一章展开）。这说明**压缩不是边角料，而是一等模块**。

## 6. 小结

| 观察 | 对我们的意义 |
|---|---|
| AI 内核是独立服务，不是 UI 插件 | 会话/任务可以脱离窗口活；后台与定时任务是自然延伸 |
| 工具 → 工具宿主 → 沙箱 三层分离 | 能力契约与执行环境解耦，是多端复用的前提 |
| 一切落 SQLite（会话/工具/技能/记忆/成果物） | 可回放、可审计、可评测；不依赖内存状态 |
| 提示词与策略大量外置到 `~/.trae` | 产品可运营（技能市场、灰度、禁用），不必发版 |
| `start.sh` 的三种执行形态 | "本地优先、远程可选"是产品级需求，不是实验 |