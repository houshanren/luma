#!/usr/bin/env bash
# Android TV 冒烟：连设备 → 装包 → 启动 → 断言进程存活且应用在前台。
# 默认设备 192.168.0.91:5555（芝杜 Z9X）；换机器用 LUMA_TV_SERIAL 覆盖。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ADB="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"
APK="$ROOT/Luma.Android/tv/build/outputs/apk/debug/tv-debug.apk"
PKG="ai.luma.android.tv"
SERIAL="${LUMA_TV_SERIAL:-192.168.0.91:5555}"

"$ADB" connect "$SERIAL" >/dev/null 2>&1 || true
"$ADB" -s "$SERIAL" get-state >/dev/null 2>&1 || {
  echo "TV 未连接：${SERIAL}（确认设备已开 ADB 并在电视上授权）"
  exit 1
}
[ -f "$APK" ] || { echo "缺 APK：先 make android"; exit 1; }

"$ADB" -s "$SERIAL" install -r "$APK" >/dev/null
"$ADB" -s "$SERIAL" shell am force-stop "$PKG"
"$ADB" -s "$SERIAL" shell am start -n "$PKG/.MainActivity" >/dev/null
# Z9X 冷启动实测 10s 上下，刚装完还会 dexopt：轮询到窗口真正拿到焦点，最多等 30 秒。
for _ in $(seq 1 30); do
  FOCUS="$("$ADB" -s "$SERIAL" shell dumpsys window | grep 'mCurrentFocus' | grep "$PKG" | head -1 || true)"
  if [ -n "$FOCUS" ]; then
    break
  fi
  sleep 1
done

PID="$("$ADB" -s "$SERIAL" shell pidof "$PKG" | tr -d '\r')"
if [ -z "$PID" ]; then
  echo "失败：进程没有起来"
  exit 1
fi

if ! printf '%s' "$FOCUS" | grep -q "$PKG"; then
  echo "失败：应用不在前台（${FOCUS}）"
  exit 1
fi

# uiautomator 在部分国产固件上会偶发崩溃，文本断言只作附加信息，不阻断冒烟。
if "$ADB" -s "$SERIAL" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; then
  TEXT="$("$ADB" -s "$SERIAL" shell cat /sdcard/ui.xml | tr '>' '>\n' | grep -oE 'text="[^"]+"' | head -40)"
  if ! printf '%s' "$TEXT" | grep -q "首页"; then
    echo "警告：UI 树里没有读到主导航（Compose 节点可能未暴露）"
  fi
fi

echo "smoke-android-tv OK · $SERIAL · pid $PID"