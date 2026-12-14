#!/usr/bin/env python3
"""缺台巡检：候选池里那些「暂时没有可用线路」的台，过几天有没有复活。

用法：
    python3 watch_missing.py                # 默认查天津/山东/四川/海南卫视
    python3 watch_missing.py 天津卫视 厦门卫视

对每条候选拉 5 秒视频（不只看 m3u8 是否 200——实测有面板返回切片列表、切片却 404），
能解出视频轨就打印实际分辨率，提示可以走 pick 入库。
"""
import concurrent.futures as cf
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
FFMPEG = os.path.join(ROOT, 'Vendor/ffmpeg/ffmpeg')
POOL = os.path.join(BASE, 'pool.json')
DEFAULT = ['ws:天津卫视', 'ws:山东卫视', 'ws:四川卫视', 'ws:海南卫视']


def check(url):
    env = dict(os.environ, SSL_CERT_FILE='/etc/ssl/cert.pem')
    try:
        p = subprocess.run([FFMPEG, '-hide_banner', '-loglevel', 'info', '-rw_timeout', '10000000',
                            '-i', url, '-t', '5', '-f', 'null', '-'],
                           capture_output=True, text=True, errors='ignore', env=env, timeout=40)
    except subprocess.TimeoutExpired:
        return None
    m = re.search(r'Video:\s+\w+.*?,\s*(\d{3,4})x(\d{3,4})', p.stderr)
    return (int(m.group(1)), int(m.group(2))) if m else None


def main():
    pool = json.load(open(POOL, encoding='utf-8'))
    keys = sys.argv[1:] or DEFAULT
    for key in keys:
        slot = pool.get(key)
        if not slot:
            print(f'{key}: 候选池里没有这个台')
            continue
        urls = [c[0] for c in slot['cands']]
        print(f'{key}: {len(urls)} 条候选')
        with cf.ThreadPoolExecutor(6) as ex:
            results = list(ex.map(check, urls))
        alive = [(u, r) for u, r in zip(urls, results) if r]
        if not alive:
            print('   仍然全灭')
            continue
        for u, (w, h) in alive:
            print(f'   ✅ {w}x{h}  {u}')


if __name__ == '__main__':
    main()