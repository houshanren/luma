#!/usr/bin/env python3
"""rqbit 流端点播放链路基准。

只测事实，不做推断：
- 首帧：从发起请求到 ffmpeg 解出第 1 帧的墙钟时间
- 冷拖动：本地没有该区间时，-ss 起流到首帧的时间
- 首段：按 StreamPlanner 的 fMP4 HLS 参数起流，到 init + 首片落盘的时间
- 吞吐：rqbit stats 的下载速率，以及顺序读流的实际字节速率

用法：
    python3 Tools/dev/torrent_bench.py --api http://127.0.0.1:3030 --torrent 0 --file 1 \
        --duration 596 --seek 300
"""

import argparse
import json
import os
import shutil
import subprocess
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FFMPEG = os.path.join(ROOT, "Vendor/ffmpeg/ffmpeg")
FFPROBE = os.path.join(ROOT, "Vendor/ffmpeg/ffprobe")


def stream_url(api, torrent, file_id, host_mode=False):
    if host_mode:
        return f"{api}/v1/torrent/stream?id={torrent}&file={file_id}"
    return f"{api}/torrents/{torrent}/stream/{file_id}"


def api_json(url):
    with urllib.request.urlopen(url, timeout=10) as response:
        return json.loads(response.read().decode("utf-8"))


def stats(api, torrent, host_mode=False):
    try:
        if host_mode:
            # 主机 /v1/torrents 已经把引擎的 stats 归一成同一组字段。
            for item in api_json(f"{api}/v1/torrents").get("torrents", []):
                if item.get("id") == torrent:
                    return {
                        "state": "finished" if item.get("finished") else "live",
                        "progress_bytes": item.get("progressBytes"),
                        "total_bytes": item.get("totalBytes"),
                        "finished": item.get("finished"),
                        "download_speed": item.get("downloadSpeed"),
                        "peers": item.get("peers"),
                    }
            return {"error": "torrent not found"}
        data = api_json(f"{api}/torrents/{torrent}/stats/v1")
    except Exception as error:  # 会话刚建时 stats 可能还不可读
        return {"error": str(error)}
    live = data.get("live") or {}
    snapshot = live.get("snapshot") or {}
    peer_stats = snapshot.get("peer_stats") or {}
    return {
        "state": data.get("state"),
        "progress_bytes": data.get("progress_bytes"),
        "total_bytes": data.get("total_bytes"),
        "finished": data.get("finished"),
        "download_speed": (live.get("download_speed") or {}).get("human_readable"),
        "download_mbps": (live.get("download_speed") or {}).get("mbps"),
        "peers": peer_stats.get("live"),
        "seeders": peer_stats.get("live_seeders"),
    }


def probe(url):
    started = time.monotonic()
    result = subprocess.run(
        [FFPROBE, "-v", "error", "-print_format", "json", "-show_format", "-show_streams", url],
        capture_output=True, timeout=120,
    )
    elapsed = time.monotonic() - started
    if result.returncode != 0:
        return {"error": result.stderr.decode("utf-8", "replace")[-400:], "elapsed": elapsed}
    info = json.loads(result.stdout.decode("utf-8"))
    fmt = info.get("format") or {}
    video = next((s for s in info.get("streams", []) if s.get("codec_type") == "video"), {})
    audio = next((s for s in info.get("streams", []) if s.get("codec_type") == "audio"), {})
    return {
        "elapsed": round(elapsed, 2),
        "container": fmt.get("format_name"),
        "duration": float(fmt.get("duration") or 0),
        "size": int(fmt.get("size") or 0),
        "video": video.get("codec_name"),
        "width": video.get("width"),
        "height": video.get("height"),
        "audio": audio.get("codec_name"),
        "channels": audio.get("channels"),
    }


def first_frame(url, seek=None):
    args = [FFMPEG, "-hide_banner", "-v", "error"]
    if seek is not None:
        # 与 StreamPlanner 的拷贝模式一致：输入侧 -ss + -noaccurate_seek，从关键帧起流。
        args += ["-ss", f"{seek:.3f}", "-noaccurate_seek"]
    args += ["-i", url, "-map", "0:v:0", "-frames:v", "1", "-f", "null", "-"]
    started = time.monotonic()
    try:
        result = subprocess.run(args, capture_output=True, timeout=180)
        elapsed = time.monotonic() - started
        return {
            "elapsed": round(elapsed, 3),
            "exit": result.returncode,
            "stderr": result.stderr.decode("utf-8", "replace").strip()[-300:] or None,
        }
    except subprocess.TimeoutExpired:
        # 该区间在 swarm 里拿不到：如实记为超时，而不是当成 0。
        return {"elapsed": 180.0, "exit": None, "stderr": "timeout: 180s"}


def hls_first_segment(url, workdir, seek=None):
    """按 StreamPlanner 的拷贝模式参数起一个 fMP4 HLS 会话，只等首段落盘。"""
    shutil.rmtree(workdir, ignore_errors=True)
    os.makedirs(workdir, exist_ok=True)
    args = [FFMPEG, "-y", "-v", "error",
            "-probesize", "2M", "-analyzeduration", "2M", "-readrate", "12",
            "-readrate_initial_burst", "8"]
    if seek is not None:
        args += ["-ss", f"{seek:.3f}", "-noaccurate_seek"]
    args += ["-i", url, "-map", "0:v:0", "-c:v", "copy", "-c:a", "copy",
             "-max_muxing_queue_size", "2048",
             "-f", "hls", "-hls_time", "2", "-hls_init_time", "0.5", "-hls_list_size", "0",
             "-hls_playlist_type", "event", "-hls_flags", "temp_file", "-hls_segment_type", "fmp4",
             "-hls_fmp4_init_filename", "init.mp4",
             "-hls_segment_filename", os.path.join(workdir, "seg%05d.m4s"),
             os.path.join(workdir, "live.m3u8")]
    started = time.monotonic()
    process = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    segment = os.path.join(workdir, "seg00000.m4s")
    init = os.path.join(workdir, "init.mp4")
    first = None
    while time.monotonic() - started < 120:
        if os.path.exists(init) and os.path.exists(segment):
            first = time.monotonic() - started
            break
        if process.poll() is not None:
            break
        time.sleep(0.02)
    process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
    return {
        "first_segment": round(first, 3) if first is not None else None,
        "exit": process.returncode,
        "stderr": process.stderr.read().decode("utf-8", "replace").strip()[-300:] or None,
    }


def read_throughput(url, seconds, max_bytes=32 * 1024 * 1024):
    """顺序读流，统计实际落到的字节速率。只读到 max_bytes 就不再往下拉，
    避免把整部片子拉完（几百 MB 的种子会跑很久）。"""
    request = urllib.request.Request(url, headers={"Range": f"bytes=0-{max_bytes - 1}"})
    started = time.monotonic()
    total = 0
    error = None
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            while time.monotonic() - started < seconds and total < max_bytes:
                chunk = response.read(1024 * 256)
                if not chunk:
                    break
                total += len(chunk)
    except Exception as failure:  # 冷种子会在等 piece 时超时，如实记录
        error = str(failure)
    elapsed = time.monotonic() - started
    return {
        "seconds": round(elapsed, 2),
        "bytes": total,
        "mib_per_second": round(total / max(elapsed, 0.001) / 1024 / 1024, 2),
        "error": error,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--api", default="http://127.0.0.1:3030")
    parser.add_argument("--torrent", type=int, required=True)
    parser.add_argument("--file", type=int, required=True)
    parser.add_argument("--duration", type=float, default=0)
    parser.add_argument("--seek", type=float, action="append", default=[])
    parser.add_argument("--throughput-seconds", type=float, default=10)
    parser.add_argument("--workdir", default=os.path.join(ROOT, "build/torrent-test/hls"))
    parser.add_argument("--host", action="store_true", help="经主机 /v1/torrent/stream 代理测")
    args = parser.parse_args()

    url = stream_url(args.api, args.torrent, args.file, host_mode=args.host)
    report = {"url": url, "before": stats(args.api, args.torrent, host_mode=args.host)}
    report["probe"] = probe(url)
    report["first_frame"] = first_frame(url)
    report["hls_first_segment"] = hls_first_segment(url, os.path.join(args.workdir, "play"))
    report["throughput"] = read_throughput(url, args.throughput_seconds)
    report["after_read"] = stats(args.api, args.torrent, host_mode=args.host)

    seeks = args.seek or ([args.duration * 0.8] if args.duration else [])
    report["seeks"] = []
    for seek in seeks:
        entry = {"seek": seek,
                 "stats_before": stats(args.api, args.torrent, host_mode=args.host)}
        entry["first_frame"] = first_frame(url, seek=seek)
        entry["hls_first_segment"] = hls_first_segment(
            url, os.path.join(args.workdir, f"seek-{int(seek)}"), seek=seek)
        entry["stats_after"] = stats(args.api, args.torrent, host_mode=args.host)
        report["seeks"].append(entry)

    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()