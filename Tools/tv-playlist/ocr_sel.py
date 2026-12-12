import json, os, sys, concurrent.futures as cf

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)

import ocr as O

# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
REPORT = json.load(open(BASE + '/select_report.json'))
POOL = json.load(open(BASE + '/pool.json'))
OLD = json.load(open(BASE + '/ocr4.json'))
OUT = BASE + '/ocr_sel.json'


def cand_of(slot_keys, url):
    for k in slot_keys:
        c = next((c for c in POOL[k]['cands'] if c[0] == url), None)
        if c:
            return c
    return None


if __name__ == '__main__':
    done = json.load(open(OUT)) if os.path.exists(OUT) else {}
    jobs = []
    for ch in REPORT:
        for u in ch['urls']:
            if u in done:
                continue
            o = OLD.get(u)
            if o and o['verdict'] == 'match':
                continue
            c = cand_of(ch['src_keys'], u)
            ua = (c[2] if c else None) or ('AptvPlayer-UA' if '101.35.240.114' in u else None)
            ref = c[3] if c else None
            jobs.append((ch['key'], ch['name'], ch['key'], u, ua, ref, len(done) + len(jobs)))
    print('待核', len(jobs), '已核', len(done), flush=True)
    out = dict(done)
    with cf.ThreadPoolExecutor(max_workers=10) as p:
        futs = {p.submit(O.ocr_line, j): j for j in jobs}
        n = 0
        for f in cf.as_completed(futs):
            key, url, v, text, frames = f.result()
            out[url] = {'key': key, 'verdict': v, 'text': text, 'frames': frames}
            n += 1
            if n % 20 == 0:
                from collections import Counter
                print('进度', n, Counter(x['verdict'] for x in out.values()), flush=True)
                json.dump(out, open(OUT, 'w'), ensure_ascii=False)
    json.dump(out, open(OUT, 'w'), ensure_ascii=False)
    from collections import Counter
    print('完成', Counter(x['verdict'] for x in out.values()))