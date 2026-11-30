#!/bin/sh
# 文档口径 lint：对外文案必须用「11 个基础能力 + 41 个动作」，
# 不允许再出现 2.2 的旧工具数量、十二类工具、多 Agent / 子 Agent / 角色等口径。
#
# 用法：./Tools/dev/doc_lint.sh
# 接入：build.sh 开头会先跑一次；CI 里可直接作为独立步骤。
set -eu
cd "$(dirname "$0")/../.."

PATTERN='86 个工具|87 个工具|55 个工具|31 个写|十二类|多 Agent|子 Agent|delegate_agent|馆员|影院管理员'

# 允许保留旧口径的历史记录；新增豁免必须在这里显式列出。
ALLOW='CHANGELOG.md|docs/ai/luma-ai-capability-architecture-2026-11.md|docs/ai/luma-ai-assistant-competitive-analysis-2026-11.md|docs/ai/luma-ai-assistant-competitive-analysis-2026-11.html'

if command -v rg >/dev/null 2>&1; then
    RAW=$(rg -n --no-heading --color never -e "$PATTERN" README.md AGENTS.md docs website || true)
else
    RAW=$(grep -rnE "$PATTERN" README.md AGENTS.md docs website || true)
fi

HITS=$(printf '%s\n' "$RAW" | grep -vE "$ALLOW" | grep -v '^$' || true)

if [ -n "$HITS" ]; then
    printf '%s\n' "文档 lint 失败：以下位置仍在使用旧口径（应为 11 个基础能力 + 41 个动作）。" ""
    printf '%s\n' "$HITS" ""
    printf '%s\n' "如属历史记录，请把文件加入 Tools/dev/doc_lint.sh 的 ALLOW。"
    exit 1
fi

printf '%s\n' "文档 lint 通过：README / AGENTS / docs / website 无旧口径。"
