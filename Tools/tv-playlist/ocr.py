import json, os, re, subprocess, sys, urllib.parse, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
OCR = os.path.join(HERE, 'bin', 'ocr_one')
TMP = os.path.join(BASE, 'frames')
os.makedirs(TMP, exist_ok=True)


def fetch(url, ua=None, timeout=8):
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


def norm(s):
    return re.sub(r'[（）()\s·\-_|/]', '', s)


def tokens(name, tvg):
    out = set()
    m = re.match(r'(?i)cctv[-_ ]?(\d{1,2})', tvg or '')
    if m:
        n = m.group(1)
        out |= {f'CCTV{n}', f'央视{n}'}
    n = norm(name)
    out.add(n)
    for suf in ('新闻综合', '综合频道', '综合', '新闻', '生活', '影视', '公共', '都市', '经济',
                '科教', '文旅', '体育', '少儿', '法治', '民生', '资讯', '娱乐', '卫视'):
        if n.endswith(suf) and len(n) > len(suf) + 1:
            out.add(n[:-len(suf)])
    for k in (4, 3, 2):
        if len(n) >= k:
            out.add(n[:k])
    return {t for t in out if len(t) >= 2}


PROV = ['北京', '天津', '河北', '山西', '内蒙古', '辽宁', '吉林', '黑龙江', '上海', '江苏', '浙江',
        '安徽', '福建', '江西', '山东', '河南', '湖北', '湖南', '广东', '广西', '海南', '重庆',
        '四川', '贵州', '云南', '西藏', '陕西', '甘肃', '青海', '宁夏', '新疆', '深圳', '厦门',
        '东南', '海峡', '大湾区', '延边', '三沙', '康巴', '安多']
ALIEN = ['购物', '欢乐购', '中天', '东森', '三立', '民视', '台视', '华视', 'TVB', '翡翠台',
         '明珠台', '澳视', '莲花卫视', 'STANDBY', 'UPCOMING', '测试卡', '彩条']


def verdict(name, tvg, text):
    flat = norm(text.replace('noframe', ''))
    if not flat.strip('|'):
        return 'unknown'
    if any(t in flat for t in tokens(name, tvg)):
        return 'match'
    up = flat.upper()
    if any(t.upper() in up and t not in norm(name) for t in ALIEN):
        return 'alien'
    if '卫视' in flat:
        own = [p for p in PROV if p in name]
        others = [p for p in PROV if p in flat and p not in own]
        if others:
            return 'alien'
    return 'unknown'


def ocr_line(job):
    key, name, tvg, url, ua, ref, idx = job
    body, eff = fetch(url, ua)
    segs, eff = chain(body, eff, ua)
    segs = [s for s in segs if '\x00' not in s]
    if len(segs) < 2:
        return key, url, 'dead', '', 0
    picks = [segs[0], segs[len(segs) // 2], segs[-1]] if len(segs) >= 4 else segs
    path = os.path.join(TMP, f'{idx}.ts')
    texts = []
    for n, s in enumerate(picks[:3]):
        u = urllib.parse.urljoin(eff, s)
        args = ['curl', '-sSL', '-m', '10', '-A', ua or 'Mozilla/5.0']
        if ref:
            args += ['-H', f'Referer: {ref}']
        r = subprocess.run(args + [u], capture_output=True)
        if len(r.stdout) < 20000:
            continue
        p = os.path.join(TMP, f'{idx}_{n}.ts')
        open(p, 'wb').write(r.stdout)
        out = subprocess.run([OCR, p, '3'], capture_output=True, text=True).stdout.strip()
        os.remove(p)
        texts.append(out)
    if not texts:
        os.path.exists(path) and os.remove(path)
        return key, url, 'dead', '', 0
    text = ' | '.join(texts)
    return key, url, verdict(name, tvg, text), text[:160], len(texts)


if __name__ == '__main__':
    pool = json.load(open(os.path.join(BASE, 'pool.json')))
    probe = json.load(open(os.path.join(BASE, 'probe.json')))
    ocr_path = os.path.join(BASE, 'ocr.json')
    done = json.load(open(ocr_path)) if os.path.exists(ocr_path) else {}
    jobs = []
    for key, items in probe.items():
        meta = pool.get(key)
        if not meta:
            continue
        for r in items:
            if not r['ok'] or r['url'] in done:
                continue
            cand = next((c for c in meta['cands'] if c[0] == r['url']), None)
            if not cand:
                continue
            jobs.append((key, meta['name'], meta['tvg'] or '', r['url'], cand[2], cand[3], len(done) + len(jobs)))
    print('待核', len(jobs), '已核', len(done), flush=True)
    out = dict(done)
    with cf.ThreadPoolExecutor(max_workers=12) as p:
        futs = {p.submit(ocr_line, j): j for j in jobs}
        n = 0
        for f in cf.as_completed(futs):
            key, url, v, text, frames = f.result()
            out[url] = {'key': key, 'verdict': v, 'text': text, 'frames': frames}
            n += 1
            if n % 50 == 0:
                from collections import Counter
                print('进度', n, Counter(x['verdict'] for x in out.values()), flush=True)
    json.dump(out, open(ocr_path, 'w'), ensure_ascii=False)
    from collections import Counter
    print('完成', Counter(x['verdict'] for x in out.values()))