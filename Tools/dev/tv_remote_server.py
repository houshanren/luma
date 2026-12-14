#!/usr/bin/env python3
"""Luma TV 手机遥控器。

Mac 上跑一个极小的 HTTP 服务，把手机页面上的按键转成 `adb shell input keyevent`，
于是 iPhone 打开网页、加到主屏幕，就是一个遥控器。只监听局域网，仅给本机模拟器 / 真机用。

用法：
    python3 Tools/dev/tv_remote_server.py
然后在 iPhone Safari 打开终端打印的地址。
"""

import json
import os
import socket
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

DEFAULT_PORT = int(os.environ.get("LUMA_TV_PORT", "8770"))

ADB_CANDIDATES = [
    "/usr/local/share/android-commandlinetools/platform-tools/adb",
    "/Users/lijialong/Library/Android/sdk/platform-tools/adb",
    "/opt/homebrew/bin/adb",
    "/usr/local/bin/adb",
]

# 只放行白名单里的键，避免这个服务变成任意命令入口。
KEYS = {
    "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT", "DPAD_CENTER",
    "BACK", "MENU", "HOME",
    "MEDIA_PLAY_PAUSE", "MEDIA_REWIND", "MEDIA_FAST_FORWARD",
    "VOLUME_UP", "VOLUME_DOWN", "VOLUME_MUTE",
}

ADB = next((path for path in ADB_CANDIDATES if os.path.isfile(path)), None)


def run_adb(*args, timeout=8):
    command = ([ADB] if ADB else ["adb"]) + list(args)
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    except Exception as error:  # noqa: BLE001 - 直接把失败原因回给手机页面
        return subprocess.CompletedProcess(command, 1, "", str(error))


def current_device():
    result = run_adb("devices")
    for line in result.stdout.splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            return parts[0]
    return None


def send_key(code, long_press=False):
    if code not in KEYS:
        return False, "未知按键"
    device = current_device()
    if not device:
        return False, "没有已连接的设备"
    args = ["-s", device, "shell", "input", "keyevent"]
    if long_press:
        args.append("--longpress")
    args.append(code)
    result = run_adb(*args)
    if result.returncode != 0:
        return False, (result.stderr or "adb 执行失败").strip()
    return True, "ok"


def lan_address():
    """取本机在局域网里的地址：不发包，只让系统选一张出口网卡。"""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.connect(("8.8.8.8", 80))
            return probe.getsockname()[0]
    except OSError:
        return "127.0.0.1"


def page():
    return """<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover, user-scalable=no">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="theme-color" content="#0b0c10">
<title>Luma TV 遥控器</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  body {
    margin: 0; min-height: 100vh; background: #0b0c10; color: #f3efe6;
    font: 16px/1.4 -apple-system, "PingFang SC", system-ui, sans-serif;
    display: flex; flex-direction: column; align-items: center;
    padding: calc(env(safe-area-inset-top) + 18px) 18px calc(env(safe-area-inset-bottom) + 18px);
    user-select: none; -webkit-user-select: none;
  }
  h1 { margin: 0 0 2px; font-size: 15px; font-weight: 600; letter-spacing: .08em; }
  #status { font-size: 12px; color: #8b93a3; margin-bottom: 16px; }
  #status.ok { color: #7fd1b9; }
  #status.bad { color: #ef7b73; }
  .pad {
    display: grid; grid-template-columns: repeat(3, 74px); grid-template-rows: repeat(3, 74px);
    gap: 10px; margin-bottom: 18px;
  }
  .pad button:nth-child(1) { grid-area: 1 / 2; }
  .pad button:nth-child(2) { grid-area: 2 / 1; }
  .pad button:nth-child(3) { grid-area: 2 / 2; }
  .pad button:nth-child(4) { grid-area: 2 / 3; }
  .pad button:nth-child(5) { grid-area: 3 / 2; }
  button {
    border: 1px solid rgba(255,255,255,.12); background: #1c1f27; color: #f3efe6;
    border-radius: 20px; font-size: 16px; font-family: inherit;
    transition: transform .06s ease, background .12s ease;
  }
  button:active { transform: scale(.94); background: #2f6fd0; border-color: #7eb0ff; }
  .ok { font-weight: 600; font-size: 18px; background: #232733; }
  .rows { display: grid; gap: 10px; width: 100%; max-width: 320px; }
  .row { display: grid; grid-auto-flow: column; gap: 10px; }
  .row button { height: 52px; border-radius: 15px; font-size: 14px; }
  .hint { margin-top: 18px; font-size: 11px; color: #5d6474; text-align: center; line-height: 1.6; }
</style>
</head>
<body>
<h1>LUMA TV</h1>
<div id="status">连接中…</div>

<div class="pad">
  <button data-key="DPAD_UP">↑</button>
  <button data-key="DPAD_LEFT">←</button>
  <button data-key="DPAD_CENTER" class="ok">OK</button>
  <button data-key="DPAD_RIGHT">→</button>
  <button data-key="DPAD_DOWN">↓</button>
</div>

<div class="rows">
  <div class="row">
    <button data-key="BACK">返回</button>
    <button data-key="MENU">菜单</button>
    <button data-long="MENU">四宫格</button>
  </div>
  <div class="row">
    <button data-key="MEDIA_REWIND">⏪</button>
    <button data-key="MEDIA_PLAY_PAUSE">⏯</button>
    <button data-key="MEDIA_FAST_FORWARD">⏩</button>
  </div>
  <div class="row">
    <button data-key="VOLUME_DOWN">音量−</button>
    <button data-key="VOLUME_MUTE">静音</button>
    <button data-key="VOLUME_UP">音量＋</button>
  </div>
  <div class="row">
    <button data-key="HOME">首页</button>
  </div>
</div>

<div class="hint">控制的是 Mac 上正在运行的模拟器 / 已连接电视<br>点击无反应时先确认 adb devices 里有设备</div>

<script>
const statusEl = document.getElementById('status');
async function refresh() {
  try {
    const response = await fetch('/status', { cache: 'no-store' });
    const data = await response.json();
    statusEl.textContent = data.device ? '已连接 · ' + data.device : '没有设备';
    statusEl.className = data.device ? 'ok' : 'bad';
  } catch (error) {
    statusEl.textContent = '连不上 Mac 上的服务';
    statusEl.className = 'bad';
  }
}
document.querySelectorAll('button').forEach((button) => {
  button.addEventListener('click', async () => {
    const key = button.dataset.key;
    const long = button.dataset.long;
    const url = long ? '/long?code=' + long : '/key?code=' + key;
    try { await fetch(url, { cache: 'no-store' }); } catch (error) {}
    refresh();
  });
});
refresh();
setInterval(refresh, 5000);
</script>
</body>
</html>
"""


class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body, content_type="application/json; charset=utf-8"):
        payload = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):  # noqa: N802 - BaseHTTPRequestHandler 约定
        parsed = urlparse(self.path)
        query = parse_qs(parsed.query)
        if parsed.path == "/":
            self.reply(200, page(), "text/html; charset=utf-8")
        elif parsed.path == "/status":
            self.reply(200, json.dumps({"device": current_device(), "adb": ADB or "adb"}))
        elif parsed.path in ("/key", "/long"):
            code = (query.get("code") or [""])[0]
            ok, message = send_key(code, long_press=parsed.path == "/long")
            self.reply(200 if ok else 400, json.dumps({"ok": ok, "message": message}))
        else:
            self.reply(404, json.dumps({"ok": False, "message": "not found"}))

    def log_message(self, *args):  # 静默：终端只留启动时打印的地址
        return


def main():
    server = None
    port = DEFAULT_PORT
    # 8765 常被别的静态服务占着，这里顺着往后找一个空端口。
    for candidate in range(DEFAULT_PORT, DEFAULT_PORT + 10):
        try:
            server = ThreadingHTTPServer(("0.0.0.0", candidate), Handler)
            port = candidate
            break
        except OSError:
            continue
    if server is None:
        raise SystemExit("端口 %d-%d 都被占用" % (DEFAULT_PORT, DEFAULT_PORT + 9))
    host = socket.gethostname().split(".")[0]
    print("Luma TV 遥控器已启动")
    print("  手机打开：http://%s:%d" % (lan_address(), port))
    print("  备用地址：http://%s.local:%d" % (host, port))
    print("  adb：%s，设备：%s" % (ADB or "PATH 里的 adb", current_device()))
    print("  Ctrl+C 退出")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        server.shutdown()


if __name__ == "__main__":
    main()