import json, os, re, subprocess, urllib.parse, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
POOL = json.load(open(os.path.join(BASE, 'pool.json')))
PROBE = json.load(open(os.path.join(BASE, 'probe.json')))
OUT = os.path.join(BASE, 'probe_retry.json')

UAS = ['Mozilla/5.0']


def fetch(url, ua, ref=None, timeout=10):
    args = ['curl', '-sSL', '-m', str(timeout), '--max-time', str(timeout),
            '-w', '\n@@EFF@@%{url_effective} %{time_total} %{http_code} %{content_type}']
    args += ['-A', ua]
    if ref:
        args += ['-H', f'Referer: {ref}']
    args.append(url)
    r = subprocess.run(args, capture_output=True, text=True, errors='ignore')
    body, _, tail = r.stdout.rpartition('@@EFF@@')
    parts = tail.strip().split()
    return body, (parts[0] if parts else url), float(parts[1]) if len(parts) > 1 else 0, \
        (parts[2] if len(parts) > 2 else ''), (parts[3] if len(parts) > 3 else '')


def stream_ok(url, ua, ref):
    body, eff, t, code, ctype = fetch(url, ua, ref)
    if '#EXTM3U' in body:
        if '#EXT-X-STREAM-INF' in body:
            subs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
            if not subs:
                return None
            b2, e2, _, _, _ = fetch(urllib.parse.urljoin(eff, subs[0]), ua, ref)
            body = b2
            if '#EXTINF' not in body:
                return None
        segs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
        if len(segs) < 2:
            return None
        durs = [float(x) for x in re.findall(r'#EXTINF:([\d.]+)', body)]
        return {'url': url, 'src': 'retry', 'ok': True, 'segs': len(segs), 'dur': round(sum(durs), 1),
                'bw': 0, 'w': 0, 'h': 0, 'ms': int(t * 1000), 'err': ''}
    # 非 HLS：.flv / .ts 直连流，拿一小段能读到数据就算活
    low = url.lower()
    if code == '200' and ('video/' in ctype or 'octet-stream' in ctype or
                          low.endswith('.flv') or low.endswith('.ts')):
        r = subprocess.run(['curl', '-sS', '-m', '8', '-r', '0-60000', '-o', '/dev/null',
                            '-w', '%{http_code}', url], capture_output=True, text=True)
        if r.stdout.strip() == '206' or r.stdout.strip() == '200':
            return {'url': url, 'src': 'retry', 'ok': True, 'segs': 0, 'dur': 0, 'bw': 0,
                    'w': 0, 'h': 0, 'ms': int(t * 1000), 'err': 'flv'}
    return None


def job(item):
    key, url = item
    cand = next((c for c in POOL[key]['cands'] if c[0] == url), None)
    ref = cand[3] if cand else None
    for ua in UAS:
        try:
            r = stream_ok(url, ua, ref)
        except Exception:
            r = None
        if r:
            return key, r
    return key, None


if __name__ == '__main__':
    old = json.load(open(OUT)) if os.path.exists(OUT) else {}
    alive_hosts = {urllib.parse.urlparse(r['url']).netloc for rows in PROBE.values() for r in rows if r['ok']}
    items = []
    for key, rows in PROBE.items():
        for r in rows:
            if r['ok'] or r['url'] in old:
                continue
            host = urllib.parse.urlparse(r['url']).netloc
            # 整台一个活口都没有的主机不再重试（纯死站，省时间）
            if host not in alive_hosts and '101.35.240.114' not in host:
                continue
            items.append((key, r['url']))
    print('待重试', len(items), flush=True)
    got = dict(old)
    n = 0
    with cf.ThreadPoolExecutor(max_workers=28) as p:
        futs = {p.submit(job, it): it for it in items}
        for f in cf.as_completed(futs):
            key, r = f.result()
            n += 1
            if r:
                got[r['url']] = r
                print('+', POOL[key]['name'], r['url'][:70], flush=True)
            if n % 300 == 0:
                print('进度', n, '新活', len(got), flush=True)
                json.dump(got, open(OUT, 'w'), ensure_ascii=False)
    json.dump(got, open(OUT, 'w'), ensure_ascii=False)
    print('重试新增可用', len(got))