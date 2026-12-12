import os
import json, re, sys, xml.etree.ElementTree as ET

SKIP = ['广播电视台', '广播电台', '电视台', '电视', '频道', '广播', '有线', '数字', '高清', '超清', '标清', 'hd', 'sd']
CN_NUM = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9, '十': 10,
          '十一': 11, '十二': 12, '十三': 13, '十四': 14, '十五': 15, '十六': 16, '十七': 17}


def name_key(s):
    s = s.strip().lower()
    s = re.sub(r'[（(][^）)]*[）)]', '', s)
    for t in SKIP:
        s = s.replace(t, '')
    s = re.sub(r'^(.{2,6}?)市', '', s)
    return re.sub(r'[\s\-_·\u3000]', '', s)


def cctv_no(s):
    t = s.upper().replace(' ', '')
    m = re.search(r'CCTV[-_]?(5\+|\d{1,2})', t)
    if m:
        return m.group(1).replace('+', 'PLUS')
    m = re.match(r'央视([一二三四五六七八九十]{1,3})套', s)
    if m and m.group(1) in CN_NUM:
        return str(CN_NUM[m.group(1)])
    if 'CCTV5PLUS' in t:
        return 'PLUS'
    return None


def keys_for(name, tvg):
    ks = set()
    ks.add(name_key(name))
    ks.add(tvg.lower().replace('-', ''))
    n = cctv_no(name)
    if n:
        ks.add('cctv' + n.lower())
        ks.add(n.lower() + 'cctv')
    return {k for k in ks if k}


if __name__ == '__main__':
    rep = json.load(open(os.path.join(BASE, 'select_report.json')))
    idx = {}
    for p in sys.argv[1:]:
        for _, el in ET.iterparse(p, events=('end',)):
            if el.tag == 'channel':
                for d in el.findall('display-name'):
                    for k in keys_for(d.text or '', el.get('id') or ''):
                        idx.setdefault(k, 1)
                    n = cctv_no(d.text or '')
                    if n:
                        idx.setdefault('cctv' + n.lower(), 1)
                el.clear()
    print('EPG 键', len(idx))
    hit, miss = [], []
    for ch in rep:
        ks = keys_for(ch['name'], next((t for t in [] ), ''))
        ks |= {'cctv' + (cctv_no(ch['name']) or '').lower()} if cctv_no(ch['name']) else set()
        if ks & set(idx):
            hit.append(ch)
        else:
            miss.append(ch)
    print('匹配 %d / %d = %.0f%%' % (len(hit), len(rep), 100 * len(hit) / len(rep)))
    from collections import Counter
    print('命中分组', Counter(c['group'] for c in hit).most_common(20))
    print('未命中分组', Counter(c['group'] for c in miss).most_common(20))