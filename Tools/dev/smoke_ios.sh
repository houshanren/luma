#!/usr/bin/env bash
# iOS 冒烟：起联调主机 → 装 iPhone 模拟器包 → 用环境变量自动配对 → 断言主机信息落盘。
# 用法：Tools/dev/smoke_ios.sh（可用 SIM_NAME / PORT 覆盖）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SIM_NAME="${SIM_NAME:-iPhone 18 Pro Max}"
# 同名模拟器存在多个 runtime，必须写死 OS，否则 xcodebuild 的 latest 会解析到没有该机型的运行时。
SIM_OS="${SIM_OS:-27.2}"
BUNDLE="ai.luma.LumaMobile"
PORT="${PORT:-8790}"
LIB="${1:-$ROOT/docs/design/assets/photos}"
LOG="$(mktemp -t luma-hostdev)"

cd "$ROOT"
# 机型名只是标签：真机 UDID 由 sim.sh 解析，模拟器被重置也能自建。
SIM_UDID="$(Tools/dev/sim.sh "$SIM_NAME" "$SIM_OS")"

swift run LumaHostDev --library "$LIB" --port "$PORT" >"$LOG" 2>&1 &
HOST_PID=$!
trap 'kill "$HOST_PID" 2>/dev/null || true' EXIT

CODE=""
for _ in $(seq 1 90); do
  CODE="$(grep -o 'LUMA_PAIR_CODE=[0-9]*' "$LOG" | cut -d= -f2 || true)"
  [ -n "$CODE" ] && break
  sleep 1
done
[ -n "$CODE" ] || { echo "主机没有起来："; tail -20 "$LOG"; exit 1; }

xcrun simctl boot "$SIM_UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null 2>&1 || true

# 注意：不能加 CODE_SIGNING_ALLOWED=NO——未签名的包写不了钥匙串，令牌无法跨启动保留。
xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile \
  -destination "id=$SIM_UDID" -quiet build

APP="$(find "$HOME/Library/Developer/Xcode/DerivedData"/Luma-*/Build/Products/Debug-iphonesimulator \
  -maxdepth 1 -name LumaMobile.app 2>/dev/null | head -1)"
[ -n "$APP" ] || { echo "没找到 LumaMobile.app"; exit 1; }

xcrun simctl uninstall "$SIM_UDID" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl install "$SIM_UDID" "$APP"
SIMCTL_CHILD_LUMA_DEV_PAIR_ADDRESS="127.0.0.1:$PORT" \
SIMCTL_CHILD_LUMA_DEV_PAIR_CODE="$CODE" \
  xcrun simctl launch --terminate-running-process "$SIM_UDID" "$BUNDLE" >/dev/null

sleep 12
xcrun simctl io "$SIM_UDID" screenshot /tmp/luma-smoke-ios.png >/dev/null 2>&1 || true
xcrun simctl terminate "$SIM_UDID" "$BUNDLE" >/dev/null 2>&1 || true

DATA="$(xcrun simctl get_app_container "$SIM_UDID" "$BUNDLE" data)"
PLIST="$DATA/Library/Preferences/$BUNDLE.plist"
[ -f "$PLIST" ] || { echo "没有写出偏好设置：$PLIST"; exit 1; }

HOST="$(python3 - "$PLIST" <<'PY'
import json, plistlib, sys
with open(sys.argv[1], "rb") as handle:
    prefs = plistlib.load(handle)
raw = prefs.get("luma.client.host.v1")
if not raw:
    print("")
else:
    print(json.loads(raw)["endpoint"]["host"])
PY
)"
[ "$HOST" = "127.0.0.1" ] || { echo "配对结果不对：host=$HOST"; exit 1; }

echo "smoke-ios OK · 已配对 127.0.0.1:$PORT · 截图 /tmp/luma-smoke-ios.png"