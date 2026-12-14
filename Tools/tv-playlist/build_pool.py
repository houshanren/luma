import json, os, re, glob
from collections import defaultdict, OrderedDict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
SUFFIX = ['广播电视台', '电视台', '电视', '频道', '高清', '超清', '标清', '蓝光', 'HD', 'SD', '4K', '8K']
BLOCK_HOST = ['107.150.60.122', '173.208.212.130', '74.91.26.218', '204.12.221.218',
              '63.141.230.178', '192.151.150.154', '198.204.228.26', 'cctvplus']
GENERIC_ID = {'playlist', 'index', 'master', 'live', 'hls', 'stream', 'tv', 'vod', 'main',
              'default', 'm3u8', 'play', 'channel', 'null', 'test'}

CN_NUM = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9,
          '十': 10, '十一': 11, '十二': 12, '十三': 13, '十四': 14, '十五': 15, '十六': 16, '十七': 17}


NOISE = re.compile(
    r'(?i)(\d{3,4}p|50\s*fps|hevc|h\.?26[45]|ipv[46]|geo-?blocked|not\s*24/7)')


def norm(s):
    s = s.replace('（', '(').replace('）', ')')
    s = re.sub(r'\([^)]*\)', '', s)
    s = re.sub(r'\[[^\]]*\]', '', s)
    for t in SUFFIX:
        s = s.replace(t, '')
    s = NOISE.sub('', s)
    s = re.sub(r'[\s\-_·.・]', '', s)
    return s.lower()


def cctv_key(name, tvg):
    blob = (name + ' ' + tvg).upper()
    if re.search(r'CCTV[^\d]{0,3}(4K|8K)', blob) or '4K' in blob or '8K' in blob:
        return None
    if re.search(r'CCTV[^\d]{0,3}5\+|CCTV5PLUS|体育赛事', blob):
        return 'cctv5plus'
    m = re.search(r'CCTV[^\d]{0,3}(\d{1,2})(?!\d)', blob)
    if m and 1 <= int(m.group(1)) <= 17:
        return f'cctv{int(m.group(1))}'
    m = re.match(r'央视([一二三四五六七八九十]{1,3})套', name)
    if m and m.group(1) in CN_NUM:
        return f'cctv{CN_NUM[m.group(1)]}'
    return None


WS = ['北京卫视', '天津卫视', '上海卫视', '重庆卫视', '河北卫视', '山西卫视', '辽宁卫视',
      '吉林卫视', '黑龙江卫视', '江苏卫视', '浙江卫视', '安徽卫视', '福建卫视', '江西卫视',
      '山东卫视', '河南卫视', '湖北卫视', '湖南卫视', '广东卫视', '广西卫视', '海南卫视',
      '四川卫视', '贵州卫视', '云南卫视', '西藏卫视', '陕西卫视', '甘肃卫视', '青海卫视',
      '宁夏卫视', '新疆卫视', '内蒙古卫视', '东南卫视', '海峡卫视', '厦门卫视', '深圳卫视',
      '三沙卫视', '康巴卫视', '安多卫视', '延边卫视', '大湾区卫视', '农林卫视', '山东教育卫视',
      '兵团卫视', '南方卫视', '香港卫视', '澳门卫视', '莲花卫视', '星空卫视', '珠江卫视',
      '东方卫视', '内蒙古蒙古语卫视', '内蒙古蒙语卫视', '新疆维吾尔语卫视', '新疆哈萨克语卫视',
      '西藏藏语卫视', '四川康巴卫视']


def key_of(name, tvg):
    k = cctv_key(name, tvg)
    if k:
        return k
    # 同一家卫视在各地列表里写法不一（`BRTV 北京卫视 (1080p)` / `北京卫视 50 FPS`），
    # 先按已知卫视名做归并，再退回台名归一。
    for w in WS:
        if w in name:
            return 'ws:' + w
    for w, key in (('凤凰卫视中文台', '凤凰中文'), ('凤凰中文', '凤凰中文'),
                   ('凤凰卫视资讯台', '凤凰资讯'), ('凤凰资讯', '凤凰资讯'),
                   ('凤凰卫视香港台', '凤凰香港'), ('凤凰香港', '凤凰香港')):
        if w in name:
            return 'ws:' + key
    return norm(name)


def parse(path):
    """返回 [(name, tvg, group, logo, url, ua, ref, catchup)]，头部 catchup 作为默认值。"""
    out = []
    head_cap = None
    pend = None
    for raw in open(path, errors='ignore'):
        line = raw.strip()
        if not line:
            continue
        if line.startswith('#EXTM3U'):
            m = re.search(r'catchup-source="([^"]*)"', line)
            if m:
                head_cap = m.group(1)
            continue
        if line.startswith('#EXTINF'):
            name = line.rsplit(',', 1)[-1].strip()
            attrs = dict(re.findall(r'([A-Za-z0-9_-]+)="([^"]*)"', line))
            pend = {
                'name': name,
                'tvg': attrs.get('tvg-id', ''),
                'group': attrs.get('group-title', ''),
                'logo': attrs.get('tvg-logo', ''),
                'ua': attrs.get('http-user-agent'),
                'ref': attrs.get('http-referrer') or attrs.get('http-referer'),
                'catchup': attrs.get('catchup-source') or head_cap,
            }
            continue
        if line.startswith('#'):
            continue
        if pend:
            u = line
            # 有的源把两条地址用分号粘在一行（`...?zxinjd;http://...`），播放器会拿到一个
            # 谁也解析不了的 URL；按第一条取。
            if ';http' in u:
                u = u.split(';http', 1)[0]
            if u.startswith('http'):
                out.append((pend['name'], pend['tvg'], pend['group'], pend['logo'], u,
                            pend['ua'], pend['ref'], pend['catchup']))
            pend = None
    return out


def usable(u):
    if any(b in u for b in BLOCK_HOST):
        return False
    host = u.split('//', 1)[-1].split('/', 1)[0]
    if host == '38.75.136.137:98':
        m = re.search(r'/([A-Za-z0-9_]+)\.m3u8', u)
        if m and m.group(1).lower() in GENERIC_ID:
            return False
    return True


if __name__ == '__main__':
    files = sorted(glob.glob(os.path.join(BASE, '*.m3u')))
    pool = OrderedDict()
    stat = []
    for f in files:
        entries = parse(f)
        if not entries:
            stat.append((os.path.basename(f), 0, 0))
            continue
        hit = 0
        for name, tvg, group, logo, url, ua, ref, cap in entries:
            if not usable(url):
                continue
            k = key_of(name, tvg)
            if not k:
                continue
            meta = pool.setdefault(k, {'name': name, 'tvg': tvg, 'group': group,
                                       'logo': logo, 'cands': [], 'names': []})
            if name not in meta['names']:
                meta['names'].append(name)
            # 台名优先取「央视一套（综合）」这种完整写法，logo 同理
            if len(name) > len(meta['name']):
                meta['name'] = name
            if not meta['logo'] and logo:
                meta['logo'] = logo
            meta['cands'].append([url, os.path.basename(f), ua, ref, cap])
            hit += 1
        stat.append((os.path.basename(f), len(entries), hit))

    for s in stat:
        print(f'{s[0]:<26} entries={s[1]:<6} 命中={s[2]}')
    total = sum(len(v['cands']) for v in pool.values())
    print('台', len(pool), '候选线路', total)

    # 去重（同台同 URL）
    for k, v in pool.items():
        seen, uniq = set(), []
        for c in v['cands']:
            if c[0] in seen:
                continue
            seen.add(c[0])
            uniq.append(c)
        v['cands'] = uniq
    print('去重后线路', sum(len(v['cands']) for v in pool.values()))
    json.dump(pool, open(os.path.join(BASE, 'pool.json'), 'w'), ensure_ascii=False)
    print('pool.json 已写')