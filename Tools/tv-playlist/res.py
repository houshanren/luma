import json, os, re, subprocess, urllib.parse, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
VZ = os.path.join(HERE, 'bin', 'video_size')
TMP = os.path.join(BASE, 'rs')
os.makedirs(TMP, exist_ok=True)
probe = json.load(open(os.path.join(BASE, 'probe2.json')))
OUT = os.path.join(BASE, 'res2.json')
UA_DEFAULT = 'Mozilla/5.0'


def fetch(url, ua, timeout=10):
    r = subprocess.run(['curl', '-sSL', '-m', str(timeout), '--max-time', str(timeout), '-A', ua,
                        '-w', '\n@@%{url_effective}', url], capture_output=True, text=True, errors='ignore')
    body, _, eff = r.stdout.rpartition('@@')
    return body, eff.strip()


def measure(item):
    idx, url = item
    ua = 'AptvPlayer-UA' if '101.35.240.114' in url else UA_DEFAULT
    body, eff = fetch(url, ua)
    if '#EXTM3U' not in body:
        return idx, None
    if '#EXT-X-STREAM-INF' in body:
        subs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
        if not subs:
            return idx, None
        body, eff = fetch(urllib.parse.urljoin(eff, subs[0]), ua)
    segs = [s.strip() for s in body.splitlines() if s.strip() and not s.startswith('#')]
    segs = [s for s in segs if '\x00' not in s]
    if not segs:
        return idx, None
    path = os.path.join(TMP, f'{idx}.ts')
    got = 0
    with open(path, 'wb') as f:
        for s in segs[-2:]:
            u = urllib.parse.urljoin(eff, s)
            r = subprocess.run(['curl', '-sSL', '-m', '12', '--max-time', '12', '-A', ua, u], capture_output=True)
            f.write(r.stdout)
            got += len(r.stdout)
    if got < 40000:
        os.remove(path)
        return idx, None
    v = subprocess.run([VZ, path], capture_output=True, text=True).stdout.strip()
    os.remove(path)
    if 'x' not in v:
        return idx, None
    parts = v.split()
    wh = parts[0].split('x')
    kbps = int(re.sub(r'\D', '', parts[1])) if len(parts) > 1 else 0
    return idx, (int(wh[0]), int(wh[1]), kbps)


if __name__ == '__main__':
    old = {x['url']: x for x in json.load(open(OUT))} if os.path.exists(OUT) else {}
    urls = []
    for rows in probe.values():
        for r in rows:
            if r['ok'] and r['url'] not in old:
                urls.append(r['url'])
    urls = sorted(set(urls))
    print('待测分辨率', len(urls), flush=True)
    items = [(i, u) for i, u in enumerate(urls)]
    res = {}
    with cf.ThreadPoolExecutor(max_workers=14) as p:
        n = 0
        for idx, r in p.map(measure, items):
            n += 1
            if r:
                res[idx] = r
            if n % 100 == 0:
                print('进度', n, '成功', len(res), flush=True)
    out = list(old.values())
    for idx, u in items:
        r = res.get(idx)
        out.append({'url': u, 'w': r[0] if r else 0, 'h': r[1] if r else 0, 'kbps': r[2] if r else 0})
    json.dump(out, open(OUT, 'w'), ensure_ascii=False)
    print('测出', len(res), '/', len(urls))