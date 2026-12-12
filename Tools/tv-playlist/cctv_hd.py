"""央视 1080 补线：探活 → 量真实分辨率 → 抓帧核台 → 60s 连播验收 → data/cctv_hd.json

第二轮（2026-12-12）新增。历史管线从 40 份 m3u 里选线，央视有好几个台只能拿到 720/576；
这里单独把央视 17 个台的「1080 线路」重新找一遍，两条路并行：

  1. 新源：面板站（gslb/dsdq*、zbdq5 这类不带 id 校验的分发器）、浙江广电 CDN 等，
     候选写在 CAND 里，逐个探活 + 量分辨率；
  2. 旧源不通的排查：112.27.5.218 这类站只认 `AptvPlayer-UA`，换任何别的 UA 都直接
     不回包（表现为超时 000），不是源坏了 —— 这就是上一版央视多条线路「打不开」的原因，
     pick.py 里 UA_HOST 会给这些线路补上 http-user-agent。

跑法：
    python3 cctv_hd.py            # 全部重跑（约 10 分钟）
    python3 cctv_hd.py 60         # 连播验收时长改成 60s（默认 45s，省时间）

只把「验过 + 1080 + 不是别的台 + 连播跑满」的线路写进 data/cctv_hd.json；
pick.py 会把它们并进央视各台，并保证 1080 排在最前面。
"""
import json, os, re, subprocess, sys, tempfile, threading, time, urllib.parse
import concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
OUT = os.path.join(HERE, 'data', 'cctv_hd.json')
OCR = os.path.join(HERE, 'bin', 'ocr_one')
FFMPEG = os.path.join(ROOT, 'Vendor/ffmpeg/ffmpeg')
TMP = os.path.join(BASE, 'cctv_hd')
os.makedirs(TMP, exist_ok=True)

# (频道 key, 线路, 必须带的 UA, 来源说明)
# 面板站大都不校验 UA，但带上也不影响；112.27.5.218 不带 AptvPlayer-UA 会直接超时。
P = 'http://63.141.230.178:82/gslb/zbdq5.m3u8?id='
Q = 'http://38.75.136.137:98/gslb/'
CAND = [
    ('cctv1', 'http://112.27.5.218:9901/tsfile/live/0001_1.m3u8?key=txiptv&playlive=1&authid=0', 'AptvPlayer-UA', 'txiptv-面板'),
    ('cctv1', P + 'cctv1hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv2', 'http://101.35.240.114:88/live.php?id=CCTV2', 'AptvPlayer-UA', '咪咕面板(央视官方CDN)'),
    ('cctv3', 'http://112.27.5.218:9901/tsfile/live/0003_1.m3u8?key=txiptv&playlive=1&authid=0', 'AptvPlayer-UA', 'txiptv-面板'),
    ('cctv4', Q + 'dsdqpub/cctv4hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv5', Q + 'dsdqpub/cctv5hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv5', P + 'cctv5hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv5plus', Q + 'dsdqpub/cctv5p.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv5plus', P + 'cctv5p', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv6', P + 'cctv6hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv7', Q + 'dsdqpub/cctv7hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv7', P + 'cctv7hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv8', 'http://112.27.5.218:9901/tsfile/live/0008_1.m3u8?key=txiptv&playlive=1&authid=0', 'AptvPlayer-UA', 'txiptv-面板'),
    ('cctv8', P + 'cctv8hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv9', Q + 'dsdqpub/cctv9hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv9', P + 'cctv9hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv10', 'http://192.151.150.154/live/cctv10hd.m3u8', 'AptvPlayer-UA', 'live-镜像'),
    ('cctv11', 'http://192.151.150.154/live/cctv11hd.m3u8', 'AptvPlayer-UA', 'live-镜像'),
    ('cctv12', Q + 'dsdqpub/cctv12hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv12', 'http://192.151.150.154/live/cctv12hd.m3u8', 'AptvPlayer-UA', 'live-镜像'),
    ('cctv13', 'http://ali-m-l.cztv.com/channels/lantian/channel21/1080p.m3u8', None, '浙江广电CDN'),
    ('cctv13', Q + 'dsdqpub/cctv13hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv13', P + 'cctv13hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv14', P + 'cctv14hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv15', P + 'cctv15hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv16', Q + 'dsdqpub/cctv16hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv16', P + 'cctv16hd', 'AptvPlayer-UA', 'zbdq5-面板'),
    ('cctv17', Q + 'dsdqpub/cctv17hd.m3u8?auth=testpub', 'AptvPlayer-UA', 'dsdq-面板'),
    ('cctv17', P + 'cctv17hd', 'AptvPlayer-UA', 'zbdq5-面板'),
]

NAME = {'cctv5plus': '央视五套+（体育赛事）'}
TITLE = {1: '综合', 2: '财经', 3: '综艺', 4: '中文国际', 5: '体育', 6: '电影', 7: '国防军事',
         8: '电视剧', 9: '纪录', 10: '科教', 11: '戏曲', 12: '社会与法', 13: '新闻', 14: '少儿',
         15: '音乐', 16: '奥林匹克', 17: '农业农村'}


def fetch(url, ua=None, timeout=10):
    r = subprocess.run(['curl', '-sSL', '-m', str(timeout), '--max-time', str(timeout),
                        '-A', ua or 'Mozilla/5.0', '-w', '\n@@%{url_effective}', url],
                       capture_output=True, text=True, errors='ignore')
    body, _, eff = r.stdout.rpartition('@@')
    return body, eff.strip()


def chain(body, eff, ua, depth=0):
    if '#EXTM3U' not in body or depth > 2:
        return [], eff
    if '#EXT-X-STREAM-INF' in body:
        subs = [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')]
        if not subs:
            return [], eff
        b2, e2 = fetch(urllib.parse.urljoin(eff, subs[0]), ua)
        return chain(b2, e2, ua, depth + 1)
    return [l.strip() for l in body.splitlines() if l.strip() and not l.startswith('#')], eff


def segments(url, ua):
    body, eff = fetch(url, ua)
    segs, eff = chain(body, eff, ua)
    return [s for s in segs if '\x00' not in s], eff


def measure(url, ua, tag):
    segs, eff = segments(url, ua)
    if len(segs) < 2:
        return None
    path = os.path.join(TMP, f'{tag}.ts')
    got = 0
    with open(path, 'wb') as f:
        for s in segs[-2:]:
            r = subprocess.run(['curl', '-sSL', '-m', '12', '--max-time', '12', '-A', ua or 'Mozilla/5.0',
                                urllib.parse.urljoin(eff, s)], capture_output=True)
            f.write(r.stdout)
            got += len(r.stdout)
    if got < 40000:
        os.path.exists(path) and os.remove(path)
        return None
    v = subprocess.run([os.path.join(HERE, 'bin', 'video_size'), path], capture_output=True, text=True).stdout.strip()
    os.path.exists(path) and os.remove(path)
    if 'x' not in v:
        return None
    wh, _, kb = v.partition(' ')
    w, h = wh.split('x')
    return int(w), int(h), int(re.sub(r'\D', '', kb) or 0)


def norm(s):
    return re.sub(r'[（）()\s·\-_|/]', '', s)


def verdict(key, text):
    flat = norm(text.replace('noframe', '')).upper()
    n = '5' if key == 'cctv5plus' else key[4:]
    flat = flat.replace('CCTNV', 'CCTV').replace('CCTN', 'CCTV').replace('CCWV', 'CCTV')
    if not flat.strip('|'):
        return 'unknown'
    if ('CCTV%s' % n) in flat or ('央视%s' % n) in flat:
        return 'match'
    if any(t in flat for t in ('购物', '欢乐购', 'TVB', '翡翠台', '测试卡', '彩条', 'STANDBY', 'UPCOMING')):
        return 'alien'
    if '订购电话' in flat or '咨询热线' in flat:
        return 'alien'          # 药品/购物广告台，冒充央视
    return 'unknown'


def ocr(key, url, ua):
    segs, eff = segments(url, ua)
    if len(segs) < 2:
        return 'dead', ''
    picks = [segs[0], segs[len(segs) // 2], segs[-1]] if len(segs) >= 4 else segs
    texts = []
    for i, s in enumerate(picks[:3]):
        p = os.path.join(TMP, f'o{abs(hash(url)) % 99999}_{i}.ts')
        r = subprocess.run(['curl', '-sSL', '-m', '12', '-A', ua or 'Mozilla/5.0',
                            urllib.parse.urljoin(eff, s)], capture_output=True)
        if len(r.stdout) < 20000:
            continue
        open(p, 'wb').write(r.stdout)
        texts.append(subprocess.run([OCR, p, '3'], capture_output=True, text=True).stdout.strip())
        os.remove(p)
    if not texts:
        return 'dead', ''
    text = ' | '.join(texts)
    return verdict(key, text), text[:200]


def accept(url, ua, duration):
    """连播验收：读 out_time_ms，判断是否真的按实时速度跑满。"""
    args = [FFMPEG, '-nostdin', '-hide_banner', '-loglevel', 'info', '-re']
    if ua:
        args += ['-user_agent', ua]
    args += ['-rw_timeout', '15000000', '-i', url, '-t', str(duration), '-c', 'copy',
             '-f', 'null', '-', '-progress', 'pipe:1']
    t0 = time.time()
    errf = tempfile.NamedTemporaryFile('w+', suffix='.log', delete=False)
    env = dict(os.environ, SSL_CERT_FILE='/etc/ssl/cert.pem')
    p = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=errf, text=True, errors='ignore', env=env)
    killer = threading.Timer(duration + 40, p.kill)
    killer.start()
    first, last_out, last_wall, max_lag = None, 0.0, t0, 0.0
    for line in p.stdout:
        k, _, v = line.strip().partition('=')
        if k == 'out_time_ms' and v.lstrip('-').isdigit():
            out = int(v) / 1e6
            now = time.time()
            if out > 0 and first is None:
                first = now - t0
            if out > 0:
                max_lag = max(max_lag, (now - last_wall) - (out - last_out))
                last_wall, last_out = now, out
    p.wait(timeout=15)
    killer.cancel()
    errf.close()
    os.unlink(errf.name)
    wall = time.time() - t0
    speed = last_out / max(0.1, wall - (first or 0))
    return {'ok': p.returncode == 0 and last_out >= duration - 6 and speed >= 0.92,
            'startup': round(first, 2) if first is not None else None,
            'played': round(last_out, 1), 'wall': round(wall, 1), 'lag': round(max_lag, 2)}


def job(item):
    key, url, ua, src = item
    tag = re.sub(r'\W+', '', url)[-24:]
    m = measure(url, ua, tag)
    if not m:
        return dict(key=key, url=url, ua=ua, src=src, h=0, verdict='dead', text='', ok=False)
    w, h, kbps = m
    v, text = ocr(key, url, ua)
    return dict(key=key, url=url, ua=ua, src=src, w=w, h=h, kbps=kbps,
                verdict=v, text=text, ok=False, measured=True)


if __name__ == '__main__':
    duration = int(sys.argv[1]) if len(sys.argv) > 1 else 45
    print('待测', len(CAND), '条 · 连播验收', duration, 's', flush=True)
    rows = []
    with cf.ThreadPoolExecutor(max_workers=5) as p:
        for r in p.map(job, CAND):
            print('%-9s %-7s %-16s %s' % (r['key'], r['verdict'], r.get('h', 0), r['url'][:72]), flush=True)
            rows.append(r)
    # 只验「1080 + 不是死链/错台」的，验收都按低并发逐条跑，避免自己把带宽挤没
    good = [r for r in rows if r.get('h', 0) >= 1080 and r['verdict'] in ('match', 'unknown')]
    print('\n进入连播验收', len(good), '条', flush=True)
    for r in good:
        a = accept(r['url'], r['ua'], duration)
        r.update(a)
        print('%-9s %-6s 起播 %-5s 播放 %-5s 墙钟 %-5s' % (r['key'], a['ok'], a['startup'], a['played'], a['wall']), flush=True)
    out = {}
    for r in sorted((x for x in good if x['ok']), key=lambda x: (x['key'], -x['h'], -(x['kbps'] or 0))):
        out.setdefault(r['key'], []).append({k: r[k] for k in
                                             ('url', 'ua', 'src', 'w', 'h', 'kbps', 'verdict', 'text', 'startup', 'played')})
    json.dump(out, open(OUT, 'w'), ensure_ascii=False, indent=1)
    miss = ['cctv%d' % n for n in range(1, 18) if 'cctv%d' % n not in out]
    print('\n写入', OUT)
    print('每台 1080 条数', {k: len(v) for k, v in sorted(out.items())})
    if miss:
        print('仍无 1080：', miss)