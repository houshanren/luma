#!/usr/bin/env bash
# 解析模拟器：按「机型名 + iOS 版本」找到就打印 UDID，找不到就现建一台。
# 用途：Makefile 与 smoke_ios.sh 共用，避免别人重置模拟器后构建直接断掉。
# 用法：Tools/dev/sim.sh "iPhone 17" 26.0
set -euo pipefail

NAME="${1:?用法: sim.sh <机型名> [iOS 版本]}"
OS="${2:-26.0}"

UDID="$(python3 - "$NAME" "$OS" <<'PY'
import json, subprocess, sys

name, version = sys.argv[1], sys.argv[2]

def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True)

# 运行时标识 → 版本号，避免拿标识串硬猜（`iOS-26-0` 与 `26.0` 不是一回事）。
versions = {r["identifier"]: r.get("version")
            for r in json.loads(simctl("list", "runtimes", "-j"))["runtimes"]}

devices = json.loads(simctl("list", "devices", "available", "-j"))["devices"]
hits = [item["udid"]
        for runtime, items in devices.items() if versions.get(runtime) == version
        for item in items if item["name"] == name and item.get("isAvailable", True)]
if hits:
    # 同名多台时固定取第一台，不再无脑新建。
    print(hits[0])
    sys.exit(0)

types = json.loads(simctl("list", "devicetypes", "-j"))["devicetypes"]
type_id = next((t["identifier"] for t in types if t["name"] == name), None)
runtime_id = next((i for i, v in versions.items() if v == version), None)
if not type_id or not runtime_id:
    sys.stderr.write(f"没有可用的机型或运行时：{name} / iOS {version}\n")
    sys.exit(1)
print(simctl("create", name, type_id, runtime_id).strip())
PY
)" || { echo "找不到也建不出模拟器：$NAME / iOS $OS" >&2; exit 1; }

echo "$UDID"