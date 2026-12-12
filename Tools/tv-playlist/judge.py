import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
pool = json.load(open(os.path.join(BASE, 'pool.json')))
ocr = json.load(open(os.path.join(BASE, 'ocr3.json')))

PROV = ['北京', '天津', '河北', '山西', '内蒙古', '辽宁', '吉林', '黑龙江', '上海', '江苏', '浙江',
        '安徽', '福建', '江西', '山东', '河南', '湖北', '湖南', '广东', '广西', '海南', '重庆',
        '四川', '贵州', '云南', '西藏', '陕西', '甘肃', '青海', '宁夏', '新疆', '深圳', '厦门',
        '东南', '海峡', '大湾区', '延边', '三沙', '康巴', '安多']
ALIEN = ['购物', '欢乐购', '中天', '东森', '三立', '民视', '台视', '华视', 'tvb', '翡翠', '明珠',
         '澳视', '莲花卫视', 'standby', 'upcoming', '测试卡', '彩条', 'test card']


def flat(s):
    return re.sub(r'[（）()\s·\-_|/:：]', '', s).lower()


def tokens(meta):
    out = set()
    for n in meta.get('names', [meta['name']]):
        f = flat(n)
        out.add(f)
        m = re.search(r'cctv(\d{1,2})', f)
        if m:
            out.add('cctv' + m.group(1))
            out.add('央视' + m.group(1))
        for suf in ('新闻综合', '综合频道', '综合', '新闻', '生活', '影视', '公共', '都市', '经济',
                    '科教', '文旅', '体育', '少儿', '法治', '民生', '资讯', '娱乐'):
            if f.endswith(suf) and len(f) > len(suf) + 1:
                out.add(f[:-len(suf)])
        for k in (4, 3):
            if len(f) >= k:
                out.add(f[:k])
    return {t for t in out if len(t) >= 2}


def judge(key, meta, text):
    f = flat(text.replace('noframe', ''))
    if not f.strip('|'):
        return 'unknown'
    if any(t in f for t in tokens(meta)):
        return 'match'
    if any(t in f and t not in flat(meta['name']) for t in ALIEN):
        return 'alien'
    if '卫视' in f:
        own = [p for p in PROV if p in meta['name']]
        others = [p for p in PROV if p in f and p not in own]
        if others:
            return 'alien'
    return 'unknown'


if __name__ == '__main__':
    out = {}
    from collections import Counter
    c = Counter()
    for url, v in ocr.items():
        key = v['key']
        meta = pool.get(key)
        if not meta or v['verdict'] == 'dead':
            out[url] = v
            c['dead'] += 1
            continue
        j = judge(key, meta, v['text'])
        out[url] = dict(v, verdict=j)
        c[j] += 1
    json.dump(out, open(os.path.join(BASE, 'ocr4.json'), 'w'), ensure_ascii=False)
    print(c)

