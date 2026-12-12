#!/usr/bin/env python3
"""扫每条线路的清单形态：直播滑窗 / 点播（有 ENDLIST）/ 拉不到。

直播间里偶尔混进「某节目的录像」（`#EXT-X-ENDLIST` + 总时长几十分钟以上），
播放器会把它当直播一直播下去，看着像频道其实不是。这个脚本只做标注，不改清单。
"""
import json, os, re, subprocess, urllib.parse, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
OUT = os.path.join(HERE, 'data/stream_kind.json')


def fetch(u, timeout=8):
    r = subprocess.run(['curl', '-sSL', '-m', str(timeout), '-A', 'AptvPlayer-UA',
                        '-w', '\n@@%{url_effective}', u],
                       capture_output=True, text=True, errors='ignore')
    body, _, eff = r.stdout.rpartition('\n@@')
    return body, eff.strip()


def media(u, depth=0):
    body, eff = fetch(u)
    if depth < 3 and '#EXT-X-STREAM-INF' in body:
        m = re.search(r'#EXT-X-STREAM-INF[^\n]*\n\s*(\S+)', body)
        if m:
            return media(urllib.parse.urljoin(eff, m.group(1)), depth + 1)
    return body


def check(u):
    try:
        body = media(u)
    except Exception:
        return u, 'fail', 0
    if '#EXTM3U' not in body:
        return u, 'fail', 0
    mins = sum(float(x) for x in re.findall(r'#EXTINF:([\d.]+)', body)) / 60
    if '#EXT-X-ENDLIST' in body and mins > 5:
        return u, 'vod', round(mins)
    return u, 'live', round(mins)


if __name__ == '__main__':
    doc = json.load(open(ASSET))
    urls = [l for l in doc['items'][0]['inlinePlaylist'].splitlines()
            if l.strip() and l.startswith('http')]
    urls = list(dict.fromkeys(urls))
    print('待扫', len(urls), flush=True)
    out = {}
    with cf.ThreadPoolExecutor(max_workers=16) as pool:
        for u, kind, mins in pool.map(check, urls):
            out[u] = {'kind': kind, 'min': mins}
    json.dump(out, open(OUT, 'w'), ensure_ascii=False, indent=0)
    from collections import Counter
    print(dict(Counter(v['kind'] for v in out.values())))
    for u, v in out.items():
        if v['kind'] == 'vod':
            print('点播', v['min'], '分钟', u[:100])
