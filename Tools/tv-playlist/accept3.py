import json, os, re, subprocess, sys, tempfile, threading, time, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
FFMPEG = os.path.join(ROOT, 'Vendor/ffmpeg/ffmpeg')
OUT = os.path.join(BASE, 'accept3.json')
REPORT = json.load(open(os.path.join(BASE, 'select_report.json')))
POOL = json.load(open(os.path.join(BASE, 'pool.json')))
MAIN = ('央视', '卫视', '港澳', '台湾')


def meta_of(ch, url):
    """从 pool 里反查这条线路自己的 UA / Referer。"""
    for k in ch['src_keys']:
        c = next((c for c in POOL[k]['cands'] if c[0] == url), None)
        if c:
            return c[2], c[3]
    return None, None


def run(url, ua, ref, duration, timeout):
    args = [FFMPEG, '-nostdin', '-hide_banner', '-loglevel', 'info', '-re']
    if ua:
        args += ['-user_agent', ua]
    if ref:
        args += ['-referer', ref]
    args += ['-rw_timeout', '15000000', '-i', url, '-t', str(duration), '-c', 'copy',
             '-f', 'null', '-', '-progress', 'pipe:1']
    t0 = time.time()
    errf = tempfile.NamedTemporaryFile('w+', suffix='.log', delete=False)
    # 这台 Mac 上 ffmpeg 的 CA 包是空的，必须显式给一份，否则 https 线路全被误判成证书错误
    env = dict(os.environ, SSL_CERT_FILE='/etc/ssl/cert.pem')
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=errf, text=True, errors='ignore', env=env)
    killer = threading.Timer(duration + 40, p.kill)
    killer.start()
    first = None
    last_out = 0.0
    max_lag = 0.0
    last_wall = t0
    for line in p.stdout:
        k, _, v = line.strip().partition('=')
        if k == 'out_time_ms' and v.lstrip('-').isdigit():
            out = int(v) / 1e6
            now = time.time()
            if out > 0 and first is None:
                first = now - t0
            if out > 0:
                lag = (now - last_wall) - (out - last_out)
                if lag > max_lag:
                    max_lag = lag
                last_wall, last_out = now, out
    p.wait(timeout=15)
    killer.cancel()
    errf.seek(0)
    err = errf.read()
    errf.close()
    os.unlink(errf.name)
    return {
        'url': url,
        'ok': p.returncode == 0 and last_out >= duration - 6,
        'startup': round(first, 2) if first is not None else None,
        'played': round(last_out, 1),
        'wall': round(time.time() - t0, 1),
        'lag': round(max_lag, 2),
        'errors': len(re.findall(r'(?i)error|failed|timed out|reconnect', err)),
        'tail': err[-300:] if p.returncode else '',
    }


def job(item):
    url, ua, ref, dur = item
    try:
        return run(url, ua, ref, dur, dur + 60)
    except Exception as e:
        return {'url': url, 'ok': False, 'startup': None, 'played': 0, 'wall': 0,
                'lag': 0, 'errors': 1, 'tail': str(e)[:200]}


if __name__ == '__main__':
    done = json.load(open(OUT)) if os.path.exists(OUT) else {}
    prev = json.load(open(os.path.join(BASE, 'accept2.json')))
    probe = json.load(open(os.path.join(BASE, 'probe2.json')))
    jobs = []
    seen = set()
    for key, rows in probe.items():
        for r in rows:
            u = r['url']
            if not r['ok'] or u in done or u in seen:
                continue
            seen.add(u)
            if prev.get(u, {}).get('ok'):
                continue
            if prev.get(u):
                pass  # 上一轮失败的，低并发复测
            ua = None
            ref = None
            for k2, meta in POOL.items():
                c = next((c for c in meta['cands'] if c[0] == u), None)
                if c:
                    ua, ref = c[2], c[3]
                    break
            if '101.35.240.114' in u and not ua:
                ua = 'AptvPlayer-UA'
            jobs.append((u, ua, ref, 40))

    print('待测', len(jobs), flush=True)
    res = dict(done)
    workers = 8
    with cf.ThreadPoolExecutor(max_workers=workers) as p:
        futs = {p.submit(job, j): j for j in jobs}
        n = 0
        for f in cf.as_completed(futs):
            j = futs[f]
            r = f.result()
            res[j[0]] = r
            n += 1
            if n % 10 == 0:
                ok = sum(1 for v in res.values() if v['ok'])
                print('进度', n, '/', len(jobs), '通过', ok, flush=True)
                json.dump(res, open(OUT, 'w'), ensure_ascii=False)
    json.dump(res, open(OUT, 'w'), ensure_ascii=False)
    ok = [v for v in res.values() if v['ok']]
    print('通过', len(ok), '/', len(res))
    st = [v['startup'] for v in ok if v['startup']]
    if st:
        st.sort()
        print('起播 中位 %.2fs  90分位 %.2fs  最大 %.2fs' % (
            st[len(st) // 2], st[int(len(st) * 0.9)], max(st)))