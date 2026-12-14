#!/usr/bin/env python3
"""清单定稿：并台 → 线路去重 → 地方台省市排序 → 台号写死（tvg-chno）。

`pick.py` 只负责从候选池里挑台挑线；这一步把「身份」固定下来：
- 同一台的多行合并成一行台（12 组跨省重名不再各占一个台号）；
- 同一条流的不同写法（http/https、`?_upt=`、`id=湖北卫视` 的 URL 编码）只留一条；
- 地方台按「省台 → 省会 → 地市 → 区县」排；
- 每个台写入 `tvg-chno`，App 与 `matrix.py` 都直接读，不再各自算一遍。

以后加台 / 加线：改完清单跑一次 `python3 normalize.py` 即可，老台号不变。
"""
import json
import os
import re

import ident

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
IDENTITIES = os.path.join(HERE, 'data', 'channel_identities.json')

ATTR = re.compile(r'([A-Za-z0-9_-]+)="([^"]*)"')
# 这几个属性由 normalize 统一重写，其余原样保留（UA / Referer / 回看模板）。
FIXED_ATTRS = {'tvg-id', 'tvg-name', 'tvg-logo', 'group-title', 'tvg-chno'}

# 同一个台被两个名字各收了一遍（地址归一后是同一条流）：合并到保留名。
# 只收「地址完全同一条流」的；不同 CDN 的备用线不在此列。
SAME_AS = {
    '河北': '河北卫视',                    # live101 就是河北卫视
    '第一财经': '上海第一财经',
    '九台': '九台综合',
    '舒兰新闻': '吉林舒兰新闻综合',
    '双辽': '双辽综合',
    '辉南新闻': '吉林辉南新闻综合',
    '通化县': '通化县综合',
    '汪清': '汪清综合',
    '珲春新闻': '珲春新闻综合',
    '哈尔滨都市咨询': '哈尔滨资讯',
    '句容影院频道': '江苏句容影视频道',
    '上虞1新闻综合': '上虞新闻综合',
    '上虞3新商都': '上虞新商都',
    '上虞文化影院': '上虞經濟文化',
    '兵团八师石河子新闻综合': '新疆石河子新闻综合',
    '玛纳斯': '玛纳斯综合',
    '永城新闻': '永城综合',
}

# 名字和地址对不上、又没有自己的线路：整台删。
# 地图上一查就知道：甘南在齐齐哈尔、嘉兴在浙江、嵊泗在舟山，地址却是别处的。
DROP_CHANNELS = {
    '甘南县综合': '地址是哈尔滨资讯的 zxpd',
    '嘉兴新闻综合': '地址是井研融媒的 channel104452',
    '嵊泗综合': '地址是嵊州新闻综合的 SXshengzhou1',
}

# 台是真的，但其中一条备用线其实是别的台：只删那条线。
DROP_LINES = {
    '延边新闻综合': ['http://stream5.jlntv.cn/ps/sd/live.m3u8'],  # /ps/ 是磐石
    # 这条是源里把两条地址用分号粘在一起，视频轨没有有效参数（实测无画面）。
    '新疆卫视': ['http://218.84.12.186:8001/hls/main/playlist.m3u8?zxinjd;'
                 'http://218.84.12.186:8001/hls/main/playlist.m3u8zxinjd'],
}


def split_head(line):
    """按「引号外的第一个逗号」切开属性区与展示名。"""
    quoted = False
    for i, ch in enumerate(line):
        if ch == '"':
            quoted = not quoted
        elif ch == ',' and not quoted:
            return line[:i], line[i + 1:]
    return line, ''


def parse_entries(text):
    lines = [l for l in text.splitlines() if l.strip()]
    entries = []
    order = 0
    for i, line in enumerate(lines):
        if not line.startswith('#EXTINF'):
            continue
        if i + 1 >= len(lines) or not lines[i + 1].startswith('http'):
            continue
        head, display = split_head(line)
        attrs = [(k, v) for k, v in ATTR.findall(head)]
        get = dict(attrs)
        entries.append(dict(
            name=(display or get.get('tvg-name') or '?').strip(),
            group=get.get('group-title') or '',
            tvg=get.get('tvg-id') or '',
            logo=get.get('tvg-logo') or '',
            ua=get.get('http-user-agent') or '',
            referrer=get.get('http-referrer') or '',
            catchup=get.get('catchup-source') or '',
            chno=get.get('tvg-chno') or '',
            attrs=[(k, v) for k, v in attrs if k not in FIXED_ATTRS],
            url=lines[i + 1],
            order=order,
        ))
        order += 1
    return entries


def build_head(ch, chno, entry):
    parts = [f'#EXTINF:-1 tvg-id="{ch["tvg"]}" tvg-name="{ch["name"]}"']
    if ch['logo']:
        parts.append(f' tvg-logo="{ch["logo"]}"')
    if chno:
        parts.append(f' tvg-chno="{chno}"')
    parts.append(f' group-title="{ch["group"]}"')
    for key, value in entry['attrs']:
        parts.append(f' {key}="{value}"')
    return ''.join(parts) + ',' + ch['name']


def main():
    doc = json.load(open(ASSET, encoding='utf-8'))
    entries = parse_entries(doc['items'][0]['inlinePlaylist'])
    channels = ident.merge_entries(entries)

    # CGTN 是央视旗下：归到「央视」组，台号 29~32 才会排在央视系后面，
    # 而不是显示在列表最末尾、号却回到前面。
    for ch in channels:
        if ch['name'].upper().startswith('CGTN'):
            ch['group'] = '央视'

    # 同一个台的两个名字：线路并到保留名，去重后删掉多余那条。
    by_name = {ch['name']: ch for ch in channels}
    for drop, keep in SAME_AS.items():
        src, dst = by_name.get(drop), by_name.get(keep)
        if not src or not dst:
            continue
        have = {ident.canonical_url(e['url']) for e in dst['lines']}
        for entry in src['lines']:
            key = ident.canonical_url(entry['url'])
            if key not in have:
                dst['lines'].append(entry)
                have.add(key)
        channels.remove(src)
        del by_name[drop]

    # 名字与地址对不上、又没有自己的线：整台删。
    for name in DROP_CHANNELS:
        ch = by_name.get(name)
        if ch:
            channels.remove(ch)
            del by_name[name]

    # 台是真的，但某条备用线是别的台：只删那条线。
    for name, urls in DROP_LINES.items():
        ch = by_name.get(name)
        if not ch:
            continue
        bad = {ident.canonical_url(u) for u in urls}
        ch['lines'] = [e for e in ch['lines'] if ident.canonical_url(e['url']) not in bad]

    channels = ident.sort_channels(channels)
    # 上一版已经写死在清单里的台号：同一个台继续用，新台只追加空号，
    # 这样往中间插台 / 加线路都不会让后面的台整体漂移。
    previous = {}
    for entry in entries:
        if entry.get('chno'):
            previous.setdefault(ident.channel_key(entry['name']), entry['chno'])
    numbers = ident.assign_numbers_reusing(channels, previous)

    lines = []
    for ch, chno in zip(channels, numbers):
        for entry in ch['lines']:
            lines.append(build_head(ch, chno, entry))
            lines.append(entry['url'])

    item = doc['items'][0]
    item['inlinePlaylist'] = '\n'.join(lines) + '\n'
    json.dump(doc, open(ASSET, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)

    identities = [
        dict(no=chno, name=ch['name'], group=ch['group'], lines=len(ch['lines']),
             urls=[e['url'] for e in ch['lines']])
        for ch, chno in zip(channels, numbers)
    ]
    json.dump(identities, open(IDENTITIES, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)

    from collections import Counter
    print('台', len(channels), '线路', sum(len(c['lines']) for c in channels))
    print('线路数分布', dict(sorted(Counter(len(c['lines']) for c in channels).items())))
    print('分组', dict(Counter(c['group'] for c in channels).most_common(12)))
    print('写出', ASSET)
    print('写出', IDENTITIES)


if __name__ == '__main__':
    main()