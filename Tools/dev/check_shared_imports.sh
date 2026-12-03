#!/bin/sh
# 共享包 import 门禁：
# - LumaMobileKit 只放纯逻辑，不允许 SwiftUI / AppKit；
# - LumaMobileUI 是视图层，但不允许 AppKit（Mac 专属能力留在 LumaDesktopUI）；
# - LumaDesign / LumaGrid 要能被 iPhone / iPad 链接，AppKit 只允许出现在
#   `#if canImport(AppKit)` 分支里，不许无条件 import。
# LumaMobileKit 尚未建立时直接跳过，保证 A3 可以先落地。
set -eu
cd "$(dirname "$0")/../.."

STATUS=0

check_dir() {
    DIR="$1"
    LABEL="$2"
    PATTERN="$3"
    [ -d "$DIR" ] || return 0
    HITS=$(grep -rnE "$PATTERN" "$DIR" 2>/dev/null || true)
    if [ -n "$HITS" ]; then
        printf '%s\n' "[$LABEL] 出现不允许的 import："
        printf '%s\n' "$HITS"
        STATUS=1
    fi
}

# AppKit 只允许写在 `#if canImport(AppKit)` 分支里：紧邻上一行必须是那条条件。
check_conditional_appkit() {
    DIR="$1"
    LABEL="$2"
    [ -d "$DIR" ] || return 0
    for FILE in "$DIR"/*.swift; do
        [ -f "$FILE" ] || continue
        HITS=$(awk '
            /^[[:space:]]*import[[:space:]]+AppKit/ {
                if (prev !~ /canImport\(AppKit\)/) printf "%s:%d: %s\n", FILENAME, FNR, $0
            }
            { prev = $0 }
        ' "$FILE")
        if [ -n "$HITS" ]; then
            printf '%s\n' "[$LABEL] AppKit 必须包在 #if canImport(AppKit) 里："
            printf '%s\n' "$HITS"
            STATUS=1
        fi
    done
}

check_dir "Sources/LumaMobileKit" "LumaMobileKit" '^[[:space:]]*import[[:space:]]+(SwiftUI|AppKit)'
check_dir "Sources/LumaMobileUI" "LumaMobileUI" '^[[:space:]]*import[[:space:]]+AppKit'
check_conditional_appkit "Sources/LumaDesign" "LumaDesign"
check_conditional_appkit "Sources/LumaGrid" "LumaGrid"

if [ "$STATUS" -ne 0 ]; then
    echo "check_shared_imports 失败：共享包边界被破坏"
    exit 1
fi

echo "check_shared_imports OK"