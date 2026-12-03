#!/usr/bin/env bash
# Android 手机冒烟：装包 → 启动 → 断言图库读到了主机条目。
# 前置：模拟器已启动、已配对过一台带图库的联调主机。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ADB="${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb"
APK="$ROOT/Luma.Android/mobile/build/outputs/apk/debug/mobile-debug.apk"
PKG="ai.luma.android.mobile"

"$ADB" get-state >/dev/null 2>&1 || { echo "没有模拟器/设备：先启动 luma-phone"; exit 1; }
[ -f "$APK" ] || { echo "缺 APK：先 make android"; exit 1; }

"$ADB" install -r "$APK" >/dev/null
"$ADB" shell am force-stop "$PKG"
"$ADB" shell am start -n "$PKG/.MainActivity" >/dev/null
sleep 8

"$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
TEXT="$("$ADB" shell cat /sdcard/ui.xml | tr '>' '>\n' | grep -oE 'text="[^"]+"' | head -12)"

if printf '%s' "$TEXT" | grep -q "还没有配对主机"; then
  echo "未配对：先在 App 里输入主机地址与配对码"
  exit 1
fi
if printf '%s' "$TEXT" | grep -q "连不上主机"; then
  echo "连不上主机：确认 LumaHostDev 在跑（make host-dev）"
  exit 1
fi
printf '%s' "$TEXT" | grep -qE '[0-9]+ 项' || { echo "没有读到条目数"; exit 1; }

echo "smoke-android OK · $(printf '%s' "$TEXT" | grep -oE '[0-9]+ 项[^"]*' | head -1)"