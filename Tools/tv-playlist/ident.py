#!/usr/bin/env python3
"""频道身份与合并规则：清单 / App / 文档共用的一套定义。

- `keys_of()`：同名台合并键（与 App 的 `M3UPlaylist.merge()` 对齐）
- `group_order()`：栏目顺序（央视 → 卫视 → 地方 → 港澳 → 台湾 → …）
- `assign_numbers()`：台号规则（央视 01~17、央视系 18 起、其余 100 起）
- `canonical_url()`：判断两条线路是不是同一路流（忽略 http/https 与追踪参数）

`matrix.py`（文档）、`normalize.py`（清单定稿）都从这里取规则，避免三份实现漂移。
"""
import re
from urllib.parse import urlsplit, parse_qsl, unquote

import geo

TRAD = str.maketrans({'濟': '济', '衛': '卫', '視': '视', '臺': '台', '灣': '湾',
                      '廣': '广', '東': '东', '鳳': '凤', '麗': '丽', '現': '现'})
CN_NUM = dict(zip('一二三四五六七八九十', range(1, 11)))
CN_NUM.update({'十一': 11, '十二': 12, '十三': 13, '十四': 14, '十五': 15,
               '十六': 16, '十七': 17})

# 只是播放统计 / 防爬标记，不影响取流；同一台同一路径带不带它们算同一条线。
TRACK_PARAMS = {
    'zheild', 'zjiangsd', 'zzhed', 'zsicd', '_upt', 'zjild', 'zxinjd',
    'fbl', 'zzhongqd', 'zzhed', 'auth',
}


def channel_key(name):
    """台名归一：繁转简、去括号说明、去画质后缀、央视折成 cctvN。"""
    s = name.translate(TRAD)
    text = re.split(r'[\(（]', s)[0].strip()
    for w in ('超清', '高清', '标清', '蓝光', 'HDTV', '1080P', '1080p', '720P', '720p',
              'FHD', 'UHD', 'HEVC', 'H.265', 'H264', '4K', '8K', 'HD', 'hd'):
        text = text.replace(w, '')
    text = re.sub(r'\s+', '', text).replace('-', '').replace('·', '').replace('_', '')
    text = re.sub(r'(?i)\d{2,3}\s*fps', '', text)
    lower = s.lower()
    if 'cctv' in lower or '央视' in s or '中央' in s:
        if '8k' in lower:
            return 'cctv8k'
        if '4k' in lower:
            return 'cctv4k'
        m = re.match(r'^央视([一二三四五六七八九十]+)套', s)
        num = CN_NUM.get(m.group(1)) if m else None
        if num is None:
            m = re.search(r'cctv[-_ ]?(\d{1,2})(?!\d)', lower)
            num = int(m.group(1)) if m else None
        regional = any(v in lower for v in (
            '4k', '8k', 'uhd', 'america', 'asia', 'europe', '香港', '澳门', '美洲', '欧洲', '非洲', '亚洲'))
        if num is not None and not regional:
            plus = 'plus' in lower or '+' in s or '＋' in s
            return f"cctv{num}{'plus' if plus else ''}"
    return text.lower()


def normalized_id(raw):
    if not raw:
        return None
    text = raw.strip().lower().replace('+', 'plus')
    cleaned = re.sub(r'\[[^\]]*\]', '', text).split('@')[0].split('.')[0]
    cleaned = re.sub(r'[^a-z0-9\u4e00-\u9fff]', '', cleaned)
    return cleaned if len(cleaned) >= 3 and not cleaned.isdigit() else None


def _province_prefix(name):
    return next((p for p in geo.PROVINCES if name.startswith(p)), None)


def keys_of(ch):
    keys = ['n:' + channel_key(ch['name'])]
    nid = normalized_id(ch.get('tvg') or '')
    if nid:
        if nid == 'cctv5' and ('+' in ch['name'] or 'PLUS' in ch['name'].upper() or '五套+' in ch['name']):
            nid = 'cctv5plus'
        keys.append('id:' + nid)
    text = f"{ch.get('group', '')} {ch['name']} {ch.get('tvg') or ''}".lower()
    if 'cctv' in text or '央视' in text or 'cgtn' in text:
        base = ch['name']
        for prefix in ('央视', '中央'):
            if base.startswith(prefix):
                base = base[len(prefix):]
        keys.append('cv:' + channel_key(base))
    if '卫视' in text or 'satellite' in text:
        prov = _province_prefix(ch['name'])
        base = ch['name'][len(prov):] if prov else ''
        if len(base) >= 3:
            key = channel_key(base)
            if key and key != '卫视':
                keys.append('n:' + key)
    prov = geo.province_of_group(ch.get('group', '')) or _province_prefix(ch['name'])
    if prov:
        base = ch['name'][len(prov):] if ch['name'].startswith(prov) else ch['name']
        keys.append(f"l:{prov}|{channel_key(base)}")
    return keys


def group_order(group):
    if '央视' in group or '中央' in group:
        return 0
    if '卫视' in group:
        return 1
    if '地方' in group:
        return 2
    if any(k in group for k in ('香港', '澳门', '港澳')):
        return 3
    if '台湾' in group:
        return 4
    if '日本' in group:
        return 5
    if '韩国' in group:
        return 6
    if '日韩' in group:
        return 6
    if any(k in group for k in ('欧美', '美国', '欧洲')):
        return 7
    if '新加坡' in group:
        return 8
    if '泰国' in group:
        return 9
    if '体育' in group:
        return 10
    if '新闻' in group or '财经' in group:
        return 11
    if any(k in group for k in ('影视', '电影', '剧场')):
        return 12
    if any(k in group for k in ('少儿', '动漫', '动画')):
        return 13
    if any(k in group for k in ('纪录', '纪实')):
        return 14
    if '音乐' in group:
        return 15
    if '国际' in group or '海外' in group:
        return 16
    if any(p in group for p in geo.PROVINCES):
        return 2
    return 17


def canonical_url(url):
    """同一路流的判据：忽略 http/https、默认端口、追踪参数，并把 query 值解码。"""
    p = urlsplit(url)
    port = p.port
    if port in (None, 80, 443):
        port = 0
    query = []
    for key, value in parse_qsl(p.query, keep_blank_values=True):
        if key in TRACK_PARAMS:
            continue
        query.append((key, unquote(value)))
    return (p.hostname or '', port, p.path, tuple(sorted(query)))


def _line_score(entry):
    """同一条流有两种写法时，优先留带回看模板 / 请求头更完整的那个。"""
    score = 0
    if entry.get('catchup'):
        score += 4
    if entry.get('ua'):
        score += 2
    if entry.get('referrer'):
        score += 1
    return score


def merge_entries(entries):
    """按并台键把同一个台的多行合成一台；线路按 canonical_url 去重。

    返回的每个频道：
    `{name, group, tvg, logo, order, lines: [entry, ...]}`
    `entry` 保留原始 url / ua / referrer / catchup 等字段，写回清单时逐行使用。
    """
    parent = list(range(len(entries)))

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    seen = {}
    for idx, ch in enumerate(entries):
        for key in keys_of(ch):
            previous = seen.get(key)
            if previous is None:
                seen[key] = idx
            else:
                a, b = root(previous), root(idx)
                if a != b:
                    parent[b] = a

    buckets = {}
    for idx, ch in enumerate(entries):
        buckets.setdefault(root(idx), []).append(ch)

    channels = []
    for members in buckets.values():
        members.sort(key=lambda c: c['order'])
        display = members[0]
        by_url = {}
        order_urls = []
        for m in members:
            key = canonical_url(m['url'])
            old = by_url.get(key)
            if old is None:
                by_url[key] = m
                order_urls.append(key)
            elif _line_score(m) > _line_score(old):
                by_url[key] = m
        channels.append(dict(
            name=display['name'], group=display['group'], tvg=display.get('tvg') or '',
            logo=display.get('logo') or '', order=display['order'],
            lines=[by_url[k] for k in order_urls],
        ))
    return channels


def sort_channels(channels):
    """栏目顺序 + 地方台「省台 → 省会 → 地市 → 区县」+ 省内城市序。"""
    def key(ch):
        base = group_order(ch['group'])
        if ch['group'].startswith('地方'):
            province = geo.province_of_group(ch['group'])
            rank = geo.PROVINCES.index(province) if province else 99
            if province:
                level, city_rank, _ = geo.place_of(ch['name'], ch['group'])
                return (base, rank, level, city_rank, ch['order'])
            return (base, rank, 3, 99, ch['order'])
        return (base, 0, 0, 0, ch['order'])

    return sorted(channels, key=key)


def cctv_no(ch):
    s = f"{ch.get('tvg') or ''} {ch['name']}"
    if re.search(r'CCTV[-_ ]?(4K|8K)', s, re.I):
        return None
    m = re.search(r'央视([一二三四五六七八九十]+)套', ch['name'])
    if m and m.group(1) in CN_NUM:
        return CN_NUM[m.group(1)]
    m = re.search(r'CCTV[-_ ]?(\d{1,2})(?!\d)', s, re.I)
    return int(m.group(1)) if m and 1 <= int(m.group(1)) <= 17 else None


def is_plus(ch):
    return bool(re.search(r'CCTV[-_ ]?5\+|5PLUS|体育赛事', f"{ch.get('tvg') or ''} {ch['name']}", re.I))


def is_cctv_family(ch):
    name = ch['name'].strip()
    return (ch['group'] == '央视' or 'CCTV' in (f"{ch.get('tvg') or ''}{ch['name']}").upper()
            or name.startswith(('央视', '中央', 'CGTN')))


def assign_numbers(channels):
    """按展示顺序算台号：央视 01~17（5+ 共用 05）、央视系 18 起、其余 100 起。"""
    taken, used = set(), set()
    next_extra, next_free = 18, 100
    result = []
    for ch in channels:
        number = cctv_no(ch)
        if number is not None:
            if number in taken and not is_plus(ch):
                label = ''
            else:
                taken.add(number)
                label = f'{number:02d}+' if is_plus(ch) else f'{number:02d}'
        elif is_cctv_family(ch):
            while next_extra in taken:
                next_extra += 1
            taken.add(next_extra)
            label = str(next_extra)
            next_extra += 1
        else:
            while next_free in taken:
                next_free += 1
            taken.add(next_free)
            label = str(next_free)
            next_free += 1
        result.append(label)
    return result


def assign_numbers_reusing(channels, previous):
    """沿用旧台号：已经在上一版清单里的台保持原号，新台只追加空号。

    `previous` 是 `{台名归一: 台号}`（来自上一版清单的 `tvg-chno`）。
    排序插在中间也不会让后面的台整体漂移；新台要么拿它自己算出的号（没被占），
    要么取当前最大号 +1（央视系先找 18~99 的空位）。
    """
    fallback = assign_numbers(channels)
    result = [None] * len(channels)
    used = set()
    for i, ch in enumerate(channels):
        old = previous.get(channel_key(ch['name']))
        if old and old not in used:
            result[i] = old
            used.add(old)
    highest = max([int(n) for n in used if n.isdigit()] + [99])
    next_extra = 18
    for i, ch in enumerate(channels):
        if result[i] is not None:
            continue
        label = fallback[i]
        if label in used:
            if is_cctv_family(ch):
                while True:
                    next_extra += 1
                    if str(next_extra) not in used:
                        label = str(next_extra)
                        break
            else:
                highest += 1
                label = str(highest)
        result[i] = label
        used.add(label)
    return result