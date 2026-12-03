# Trae 桌面端 AI Agent 架构参考（反编译记录）

对 `/Applications/Trae.app` 的静态还原，用于对照 Luma 自有 AI 助手（`Sources/LumaAI` + `Sources/Luma/Store/AI`）找差距。**这是架构级还原**：包结构、进程与模块边界、工具清单、权限模型、上下文与记忆策略；不含业务源码，也没有可直接复用的实现片段。

- 抓取日期：2026-12-01
- 应用版本：Trae `1.107.1`（`product.json` / `package.json`，VSCode 分支 `1.107.1`）
- 运行时：Electron `39.2.7`（`@aha-kit/electron`），主进程 `Resources/app/out/main.js`
- AI 内核：`Resources/app/modules/ai-agent` 下的 Rust 动态库（`libharness` 206 MB、`libai_agent` 264 MB、`libtoolhost` 66 MB）
- 数据目录：`~/.trae`（技能、插件、权限、记忆、工具宿主）
- 参照对象：[deepseek-ai/deepseek-harness](https://github.com/deepseek-ai/deepseek-harness)（下称 dsh）

> 用途声明：只做架构学习与产品对标，不复制其代码、提示词全文或资源文件。

## 一句话结论

Trae 的 AI 能力**不在 Electron 壳里**，而是一个独立的 Rust Agent 服务：

```
VSCode 分支壳（UI / 编辑器 / 扩展）
   │  socket :40005（RPC + 事件流）
   ▼
ai-agent（Rust）：会话 / 计划 / 工具调用 / 权限 / 压缩 / 记忆 / 技能 / 成果物
   ├─ libharness    Agent 循环、上下文装配、压缩、审批复核（harness/*）
   ├─ libai_agent   产品域服务：plan / toolcall / skill / memory / schedule / ckg（modules/ai-agent/*）
   └─ libtoolhost   OS 侧执行器：文件、终端、搜索、MCP、浏览器、快照
        ├─ ContextFS（context:// 虚拟路径 + ctx-cli）
        ├─ sandbox（trae-sandbox / libsandbox.dylib，进程与文件限制）
        └─ ckg（代码知识图谱）/ browser-bridge（浏览器自动化）
```

它的工程重心不是"模型更聪明"，而是**上下文治理**：分区提示词、按步冻结工具集、工具结果预算、微压缩 + 摘要 + 压缩后恢复、技能渐进披露、三层记忆、成果物版本化。这恰好是 Luma 2.2 之后最值得补的一层。

## 文档索引

| 文档 | 内容 |
|---|---|
| [01-package-map.md](01-package-map.md) | 解包结果：包结构、模块边界、原生库职责、`~/.trae` 数据目录 |
| [02-agent-runtime.md](02-agent-runtime.md) | 运行时：turn/step、工具清单、执行流水线、审批与沙箱、快照回滚、后台任务与目标循环 |
| [03-context-and-memory.md](03-context-and-memory.md) | 上下文工程：提示词分区、上下文解析器、压缩策略、记忆三层、技能渐进披露、成果物版本 |
| [04-deepseek-harness.md](04-deepseek-harness.md) | dsh 架构精读：Cordis 插件树、profile/bundle/patch、session log 单一事实源、capability seam、工具流水线 |
| [05-borrow-list.md](05-borrow-list.md) | **对 Luma 的借鉴清单**：P0/P1/P2 排序、现状证据、代码落点、验收口径、不建议照搬项 |

## 证据与口径

| 等级 | 含义 | 本文用法 |
|---|---|---|
| A | 本机可读文件：`product.json`、`package.json`、`~/.trae/*` 配置、`SKILL.md`、原生库符号表 | 作为事实依据，可复现 |
| B | 官方公开文档 | dsh 架构、Trae 官网产品说明 |
| C | 符号名与日志字符串推断 | 明确标注"推断"，不作为唯一依据 |

反编译手段（可复现）：

```bash
# 1) 包结构与版本
cat /Applications/Trae.app/Contents/Resources/app/package.json
cat /Applications/Trae.app/Contents/Resources/app/product.json | head -60

# 2) Rust 模块与工具清单（符号表里的源码路径最诚实）
strings -a -n 160 .../modules/ai-agent/libai_agent.dylib > /tmp/ai_agent.txt
strings -a -n 160 .../modules/ai-agent/libharness.dylib  > /tmp/harness.txt
strings -a -n 160 .../modules/ai-agent/libtoolhost.dylib > /tmp/toolhost.txt

# 3) 运行时数据目录（真正的提示词与策略在这里）
ls ~/.trae && cat ~/.trae/permission/global.json
cat ~/.trae/builtin_skills/*/SKILL.md
```

## 与 dsh 的关系

两者是同一类系统的两个样本，可交叉验证：

- **dsh** 把"一切皆插件"做到了极致（Cordis 插件树 + profile/bundle/patch 分层），适合看**边界怎么切**；
- **Trae** 是产品化落地（Rust 服务 + 权限/沙箱 + 技能市场 + 遥测），适合看**工程怎么收口**。

对 Luma 的价值排序：Trae 的**上下文压缩与技能/记忆工程** > dsh 的**单一事实源会话日志与工具流水线** > 两者的插件化（Luma 是原生单机应用，全插件化属于过度设计）。