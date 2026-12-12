import json, os, re, subprocess, urllib.parse, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
POOL = json.load(open(os.path.join(BASE, 'pool.json')))
OUT = os.path.join(BASE, 'probe.json')


def fetch(url, ua=None, ref=None, timeout=8):
    args = ['curl', '-sSL', '-m', str(timeout), '--max-time', str(timeout),
            '-w', '\n@@EFF@@%{url_effective} %{time_total} %{http_code}']
    args += ['-A', ua or 'Mozilla/5.0']
    if ref:
        args += ['-H', f'Referer: {ref}']
    args.append(url)
    r = subprocess.run(args, capture_output=True, text=True, errors='ignore')
    body, _, tail = r.stdout.rpartition('@@EFF@@')
    parts = tail.strip().split()
    return body, (parts[0] if parts else url), (float(parts[1]) if len(parts) > 1 else 0), (parts[2] if len(parts) > 2 else '')


def probe(item):
    key, url, src, ua, ref = item
    try:
        body, eff, t, code = fetch(url, ua, ref)
        if '#EXTM3U' not in body:
            return {'url': url, 'src': src, 'ok': False, 'err': f'no-m3u8({code},{len(body)}B)', 'ms': int(t * 1000)}
        bw, res = 0, None
        if '#EXT-X-STREAM-INF' in body:
            subs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
            for line in body.splitlines():
                if not line.startswith('#EXT-X-STREAM-INF'):
                    continue
                m = re.search(r'BANDWIDTH=(\d+)', line)
                r2 = re.search(r'RESOLUTION=(\d+)x(\d+)', line)
                if m and int(m.group(1)) > bw:
                    bw = int(m.group(1))
                    res = r2.groups() if r2 else res
            if not subs:
                return {'url': url, 'src': src, 'ok': False, 'err': 'empty-master', 'ms': 0}
            b2, e2, t2, c2 = fetch(urllib.parse.urljoin(eff, subs[0]), ua, ref)
            if '#EXTINF' not in b2:
                return {'url': url, 'src': src, 'ok': False, 'err': 'variant-fail', 'ms': 0, 'bw': bw // 1000}
            body = b2
        segs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
        durs = [float(x) for x in re.findall(r'#EXTINF:([\d.]+)', body)]
        return {'url': url, 'src': src, 'ok': len(segs) >= 2, 'segs': len(segs),
                'dur': round(sum(durs), 1), 'bw': bw // 1000,
                'w': int(res[0]) if res else 0, 'h': int(res[1]) if res else 0,
                'ms': int(t * 1000), 'err': ''}
    except Exception as e:
        return {'url': url, 'src': src, 'ok': False, 'err': str(e)[:40], 'ms': 0}


if __name__ == '__main__':
    items = []
    for k, v in POOL.items():
        for u, src, ua, ref, cap in v['cands']:
            items.append((k, u, src, ua, ref))
    old = {}
    if os.path.exists(OUT):
        for k, v in json.load(open(OUT)).items():
            for r in v:
                old[r['url']] = r
    todo = [it for it in items if it[1] not in old]
    print('待测', len(todo), '复用', len(items) - len(todo), flush=True)
    out = {}
    for k, v in POOL.items():
        for u, src, ua, ref, cap in v['cands']:
            if u in old:
                out.setdefault(k, []).append(old[u])
    with cf.ThreadPoolExecutor(max_workers=28) as p:
        futs = {p.submit(probe, it): it for it in todo}
        done = 0
        for f in cf.as_completed(futs):
            it = futs[f]
            out.setdefault(it[0], []).append(f.result())
            done += 1
            if done % 200 == 0:
                print('进度', done, flush=True)
    ok = sum(1 for v in out.values() for r in v if r['ok'])
    print('可用', ok, '/', len(items))
    json.dump(out, open(OUT, 'w'), ensure_ascii=False)