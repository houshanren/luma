"""给 cctv_hd.json 的每条线路补 scan 字段（i=隔行/50i，p=逐行），并把实测到的 1080i50 备选线路并进去。

用法： python3 scan_merge.py <hq_lines.json>
hq_lines.json 格式见 /tmp/r2/hq_verify.py 的输出：[{key,url,w,h,kbps,ar,fps,field,verdict,startup,played}, ...]
"""
import json, os, sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, 'data')
HD = os.path.join(DATA, 'cctv_hd.json')
sys.path.insert(0, '/tmp/r2')
from q_probe import probe  # noqa: E402


def scan_of(st):
    """i / p 按 ffprobe 的 field_order 判。

    1080i50 在 H.264 里可能是 r_frame_rate=50/1+tt（场编码），
    也可能是 25/1+tt（MBAFF，一帧两个场）。两种的显示场频都是 50 Hz，
    运动都跟 25p 完全是两回事；只有 field_order=progressive 才是真 25p。
    所以判据用 field_order，不看 r_frame_rate。
    """
    foil = (st.get('field_order') or '').lower()
    return 'i' if foil in ('tt', 'bb', 'tb', 'bt') else 'p'


def main():
    hd = json.load(open(HD))
    todo = []
    for k, rows in hd.items():
        for i, r in enumerate(rows):
            todo.append((k, i, r))

    def work(t):
        k, i, r = t
        p = probe((abs(hash(r['url'])) % 997, (k, r['url'])))
        return k, i, p

    with ThreadPoolExecutor(max_workers=4) as ex:
        results = list(ex.map(work, todo))

    miss = 0
    for k, i, p in results:
        r = hd[k][i]
        if 'err' in p:
            miss += 1
            print('ERR  %-8s %-6s %s' % (k, '', r['url'][:70]))
            continue
        s = scan_of(p)
        r['scan'] = s
        r['fps'] = p.get('r_frame_rate')
        r['w'] = p.get('width') or r.get('w')
        r['h'] = p.get('height') or r.get('h')
        print('%-8s %-4s %sx%s %-6s %-8s %-6s' % (k, s, p.get('width'), p.get('height'),
                                                  p.get('r_frame_rate'), p.get('field_order'), r['url'][:56]))

    if len(sys.argv) > 1:
        for e in json.load(open(sys.argv[1])):
            k = e['key']
            if not e.get('w') or not e.get('h'):
                continue
            rows = hd.setdefault(k, [])
            if any(r['url'] == e['url'] for r in rows):
                continue
            rows.append({
                'url': e['url'], 'ua': 'AptvPlayer-UA', 'src': '112.123.243.37(50i)',
                'w': e['w'], 'h': e['h'], 'kbps': e.get('kbps'),
                'verdict': e.get('verdict') or 'match', 'text': '抓帧核台 match',
                'verified': 1, 'ar': e.get('ar'), 'startup': e.get('startup'),
                'played': e.get('played'), 'scan': 'i', 'fps': e.get('fps'),
            })
            print('ADD  %-8s 50i ar=%s %s' % (k, e.get('ar'), e['url']))

    json.dump(hd, open(HD, 'w'), ensure_ascii=False, indent=1)
    print('probe miss =', miss)


if __name__ == '__main__':
    main()