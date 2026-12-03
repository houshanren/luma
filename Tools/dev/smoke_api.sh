#!/usr/bin/env bash
# `/v1` 冒烟：起联调主机 → 配对 → 翻一页 → 取一张缩略图 → 校验 401。
# 用法：Tools/dev/smoke_api.sh [图库目录]（默认 docs/design/assets/photos）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="${1:-$ROOT/docs/design/assets/photos}"
PORT="${PORT:-8790}"
LOG="$(mktemp -t luma-hostdev)"
BASE="http://127.0.0.1:$PORT"

cd "$ROOT"
swift run LumaHostDev --library "$LIB" --port "$PORT" >"$LOG" 2>&1 &
HOST_PID=$!
trap 'kill "$HOST_PID" 2>/dev/null || true' EXIT

CODE=""
for _ in $(seq 1 90); do
  CODE="$(grep -o 'LUMA_PAIR_CODE=[0-9]*' "$LOG" | cut -d= -f2 || true)"
  [ -n "$CODE" ] && break
  sleep 1
done
if [ -z "$CODE" ]; then
  echo "主机没有起来："
  tail -20 "$LOG"
  exit 1
fi

TOKEN="$(curl -sf -X POST -H 'Content-Type: application/json' \
  -d "{\"code\":\"$CODE\",\"deviceID\":\"smoke-$RANDOM\",\"deviceName\":\"smoke\",\"deviceKind\":\"mac\"}" \
  "$BASE/v1/pair" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')"

TOTAL="$(curl -sf -H "Authorization: Bearer $TOKEN" "$BASE/v1/info" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["assetCount"])')"
if [ "$TOTAL" -le 0 ]; then
  echo "图库为空：$LIB"
  exit 1
fi

PAGE="$(curl -sf -H "Authorization: Bearer $TOKEN" "$BASE/v1/query?offset=0&limit=3")"
ID="$(printf '%s' "$PAGE" | python3 -c 'import sys,json;print(json.load(sys.stdin)["items"][0]["id"])')"
COUNT="$(printf '%s' "$PAGE" | python3 -c 'import sys,json;print(len(json.load(sys.stdin)["items"]))')"

THUMB="/tmp/luma-smoke-thumb.jpg"
curl -sf -o "$THUMB" -H "Authorization: Bearer $TOKEN" "$BASE/v1/thumb?id=$ID&size=320"
file "$THUMB" | grep -q JPEG || { echo "缩略图不是 JPEG"; exit 1; }

# 详情：字段必须是契约里的 HostAssetDetail，且 id 回填一致。
curl -sf -H "Authorization: Bearer $TOKEN" "$BASE/v1/asset/detail?id=$ID" \
  | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['id']=='$ID', d" \
  || { echo "detail 响应不合法"; exit 1; }

# 播放票据 → 相对地址；带 Range 只取 2 字节，断言 206 与 Content-Range。
MEDIA="$(curl -sf -H "Authorization: Bearer $TOKEN" "$BASE/v1/playback?id=$ID" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["url"])')"
RANGE_CODE="$(curl -s -o /tmp/luma-smoke-range.bin -D /tmp/luma-smoke-range.hdr \
  -w '%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Range: bytes=0-1' "$BASE$MEDIA")"
[ "$RANGE_CODE" = "206" ] || { echo "Range 请求应返回 206，实际 $RANGE_CODE（$MEDIA）"; exit 1; }
grep -qi 'content-range: bytes 0-1/' /tmp/luma-smoke-range.hdr \
  || { echo "缺少 Content-Range"; exit 1; }
[ "$(wc -c < /tmp/luma-smoke-range.bin | tr -d ' ')" = "2" ] \
  || { echo "Range 响应体不是 2 字节"; exit 1; }

UNAUTH="$(curl -s -o /dev/null -w '%{http_code}' "$BASE/v1/query?offset=0&limit=1")"
[ "$UNAUTH" = "401" ] || { echo "未带令牌应返回 401，实际 $UNAUTH"; exit 1; }

echo "smoke-api OK · 图库 $TOTAL 项 · 本页 $COUNT 条 · 缩略图 $(wc -c < "$THUMB" | tr -d ' ') 字节 · detail/playback/range 通过 · 无令牌 401"