#!/usr/bin/env python3
"""把定稿清单导出成 Apple 端（Mac / iPhone / iPad）导入用的分享包，不内置进 App。

三端吃同一份清单：台号读 `tvg-chno`、顺序读清单行序、回看读 `catchup-*`、
节目单读 `epgURLString`。Apple 端不再自己并台 / 重排，所以这份文件里只搬
`luma_tv.json` 里已有的 item（一份源一个地区），不再额外接别的源——多接别的源会把
重排和错台问题一起带回来。台号在整份文件内唯一，数字键直选不会被地区撞号。

自检（任何一项不通过直接退出 1）：
- 每个台都有台号，且台号在整份文件内唯一；
- 台号 / 台名与 `data/channel_identities.json` 逐台一致；
- 行数、台数写进输出，肉眼可核。

用法：`python3 export_source.py`（重建清单后重跑一次）
"""
import datetime
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
IDENTITIES = os.path.join(HERE, 'data', 'channel_identities.json')
TARGET = os.path.join(ROOT, 'StreamSource', 'Luma-网络电视.json')


def channels_of(playlist):
    """按行序取台：同一台的多条线路只算一次。"""
    rows, last = [], None
    for line in playlist.splitlines():
        if not line.startswith('#EXTINF'):
            continue
        name = line.rsplit(',', 1)[-1].strip()
        m = re.search(r'tvg-chno="([^"]*)"', line)
        no = m.group(1).strip() if m else ''
        if last != (no, name):
            rows.append((no, name))
            last = (no, name)
    return rows


def main():
    doc = json.load(open(ASSET, encoding='utf-8'))
    identities = json.load(open(IDENTITIES, encoding='utf-8'))
    want = {item['no']: item['name'] for item in identities}

    problems, out_items, all_rows = [], [], []
    for source in doc['items']:
        if not source.get('isEnabled', source.get('isPreferred', False)):
            continue
        playlist = source['inlinePlaylist'].replace('\r\n', '\n').rstrip('\n') + '\n'
        rows = channels_of(playlist)
        all_rows.extend(rows)

        missing = [name for no, name in rows if not no]
        if missing:
            problems.append(f'没有台号：{missing[:5]}')

        out_items.append({
            'id': source.get('id') or 'F71657D3-7298-410B-8E1F-23C2AE60DC87',
            'name': source.get('name') or '优选 · 电视直播',
            'urlString': source.get('urlString') or 'inline://luma-tv-hd',
            'region': source.get('region') or 'mainland',
            'isEnabled': True,
            'isPreferred': True,
            'epgURLString': source.get('epgURLString') or '',
            'inlinePlaylist': playlist,
        })

    seen = {}
    for no, name in all_rows:
        if no in seen:
            problems.append(f'台号重复 {no}：{seen[no]} / {name}')
        seen[no] = name
    got = dict(seen)
    if got != want:
        only_asset = {k: v for k, v in got.items() if want.get(k) != v}
        only_ident = {k: v for k, v in want.items() if got.get(k) != v}
        problems.append(f'与身份表不一致：清单 {list(only_asset.items())[:3]} '
                        f'身份表 {list(only_ident.items())[:3]}')
    if problems:
        print('\n'.join(problems))
        return 1

    out = {
        'format': 'luma.sources',
        'version': 1,
        'scope': 'television',
        'exportedAt': datetime.datetime.now().astimezone().isoformat(timespec='seconds'),
        'items': out_items,
    }
    os.makedirs(os.path.dirname(TARGET), exist_ok=True)
    with open(TARGET, 'w', encoding='utf-8') as f:
        json.dump(out, f, ensure_ascii=False, indent=2)
        f.write('\n')

    summary = '、'.join(f"{item['name']} {len(channels_of(item['inlinePlaylist']))} 台"
                       for item in out_items)
    print(f'{os.path.relpath(TARGET, ROOT)}：{len(all_rows)} 台，{summary}，与身份表一致')
    return 0


if __name__ == '__main__':
    sys.exit(main())