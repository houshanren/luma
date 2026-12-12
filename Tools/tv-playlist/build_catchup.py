import json, os, re, subprocess, urllib.parse, datetime, time, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
pool = json.load(open(os.path.join(BASE, 'pool.json')))
UAS = ['AptvPlayer-UA', 'iPhone', 'aliplayer', 'Mozilla/5.0']


def fetch(url, ua, timeout=12):
    r = subprocess.run(['curl', '-sSL', '-m', str(timeout), '--max-time', str(timeout), '-A', ua,
                        '-w', '\n@@%{url_effective}', url], capture_output=True, text=True, errors='ignore')
    body, _, eff = r.stdout.rpartition('@@')
    return body, eff.strip()


def playlist(body, eff, ua, depth=0):
    if '#EXTM3U' not in body or depth > 2:
        return [], 0.0
    if '#EXT-X-STREAM-INF' in body:
        subs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
        if not subs:
            return [], 0.0
        b2, e2 = fetch(urllib.parse.urljoin(eff, subs[0]), ua)
        return playlist(b2, e2, ua, depth + 1)
    segs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
    durs = [float(x) for x in re.findall(r'#EXTINF:([\d.]+)', body)]
    return segs, sum(durs)


def check(key):
    meta = pool[key]
    urls = [c[0] for c in meta['cands'] if '101.35.240.114' in c[0]]
    if not urls:
        return None
    url = urls[0]
    ua_ok = None
    for ua in UAS:
        b, e = fetch(url, ua)
        segs, dur = playlist(b, e, ua)
        if len(segs) >= 2:
            ua_ok = ua
            break
    if not ua_ok:
        return None
    s = (datetime.datetime.now() - datetime.timedelta(minutes=90)).replace(second=0, microsecond=0)
    e_t = s + datetime.timedelta(minutes=30)
    f = '%Y%m%d%H%M%S'
    cu = url + f'&playseek={s.strftime(f)}-{e_t.strftime(f)}'
    b1, e1 = fetch(cu, ua_ok, 20)
    s1, d1 = playlist(b1, e1, ua_ok)
    if not s1:
        return {'key': key, 'name': meta['name'], 'url': url, 'ua': ua_ok, 'live': False}
    time.sleep(3)
    b2, e2 = fetch(cu, ua_ok, 20)
    s2, d2 = playlist(b2, e2, ua_ok)
    vod = bool(s2) and s1[:1] == s2[:1] and d1 > 600 and abs(d1 - d2) < 60
    return {'key': key, 'name': meta['name'], 'url': url, 'ua': ua_ok, 'live': vod,
            'dur': round(d1), 'segs': len(s1)}


if __name__ == '__main__':
    keys = [k for k, v in pool.items() if any('101.35.240.114' in c[0] for c in v['cands'])]
    print('待测咪咕台', len(keys), flush=True)
    out = {}
    with cf.ThreadPoolExecutor(max_workers=6) as p:
        for r in p.map(check, keys):
            if not r:
                continue
            print(('回看' if r['live'] else '直播'), r['name'], r['ua'], r.get('dur'), r.get('segs'), flush=True)
            if r['live']:
                out[r['key']] = {'url': r['url'], 'ua': r['ua'], 'days': 3}
    json.dump(out, open(os.path.join(BASE, 'catchup_ok.json'), 'w'), ensure_ascii=False)
    print('回看可用', len(out))