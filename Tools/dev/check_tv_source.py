#!/usr/bin/env python3
"""电视清单一致性门禁：三端（Mac / iPhone / iPad / Android TV / Android 手机）吃同一份清单。

真源是仓库里的 `Luma.Android/tv/src/main/assets/luma_tv.json`（Android TV 内置资产，
随仓库走）。Apple 端不内置，用 `Tools/tv-playlist/export_source.py` 导出同名分享包；
本机存在 `StreamSource/Luma-网络电视.json` 时，额外核对两份逐台一致。

清单可以有多个 item（一份源一个地区）：台号在**整份文件内唯一**，
这样数字键直选在任何地区下都不会撞号。

检查项（任何一项不通过即退出 1）：
- 每行 `#EXTINF` 都有台号 `tvg-chno`，且能解析出台名；
- 台号唯一，台号格式为 `数字` 或 `数字+`（如 `05+`）；
- 总台数、首台与预期一致（清单更新时同步改这里）；
- 大陆源的节目单地址 `epgURLString` 非空；
- 本机有 Apple 分享包时，与资产逐台（台号 + 台名 + 行序）一致。

用法：
    python3 Tools/dev/check_tv_source.py
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
SHARE = os.path.join(ROOT, 'StreamSource/Luma-网络电视.json')

# 清单定稿口径：台数变化属于数据变更，必须同时更新这里，避免「悄悄少台」。
EXPECTED_CHANNELS = 331
EXPECTED_FIRST = '01'
EXPECTED_BY_REGION = {'mainland': 301, 'usa': 30}

CHNO = re.compile(r'tvg-chno="([^"]*)"')
VALID_NO = re.compile(r'^\d+\+?$')


def channels(playlist):
    """按行序取台：同一台的多条线路只算一次。返回 [(台号, 台名)]。"""
    rows, last = [], None
    for line in playlist.splitlines():
        if not line.startswith('#EXTINF'):
            continue
        name = line.rsplit(',', 1)[-1].strip()
        match = CHNO.search(line)
        no = match.group(1).strip() if match else ''
        if last != (no, name):
            rows.append((no, name))
            last = (no, name)
    return rows


def load_items(path):
    doc = json.load(open(path, encoding='utf-8'))
    return doc, doc.get('items') or []


def main():
    problems = []
    doc, items = load_items(ASSET)
    if not items:
        print('清单里没有 items')
        return 1
    if doc.get('scope') != 'television':
        problems.append(f"scope 应为 television，实际 {doc.get('scope')!r}")

    seen = {}
    all_rows = []
    for item in items:
        region = item.get('region') or 'mainland'
        playlist = (item.get('inlinePlaylist') or '').replace('\r\n', '\n')
        rows = channels(playlist)
        all_rows.extend(rows)

        missing = [name for no, name in rows if not no]
        if missing:
            problems.append(f'[{region}] 没有台号：{missing[:5]}（共 {len(missing)} 台）')
        bad = [no for no, _ in rows if no and not VALID_NO.match(no)]
        if bad:
            problems.append(f'[{region}] 台号格式不对（只允许 5 / 05+ 这类）：{bad[:5]}')
        for no, name in rows:
            if not name:
                problems.append(f'[{region}] 有台没有台名')
                break
            if no in seen:
                problems.append(f'台号重复 {no}：{seen[no]} / {name}')
            seen[no] = name

        want = EXPECTED_BY_REGION.get(region)
        if want is not None and len(rows) != want:
            problems.append(f'[{region}] 台数 {len(rows)}，预期 {want}（清单变更请同步口径）')

        if region == 'mainland':
            epg = (item.get('epgURLString') or '').strip()
            if not epg.startswith(('http://', 'https://')):
                problems.append('大陆源的 epgURLString 为空或不是 http(s) 地址')

        lines = sum(1 for line in playlist.splitlines() if line.startswith('#EXTINF'))
        span = f'{rows[0][0]}…{rows[-1][0]}' if rows else '空'
        print(f'[{region}] {len(rows)} 台 / {lines} 条线路，台号 {span}')

    if len(all_rows) != EXPECTED_CHANNELS:
        problems.append(f'总台数 {len(all_rows)}，预期 {EXPECTED_CHANNELS}（清单变更请同步口径）')
    if all_rows and all_rows[0][0] != EXPECTED_FIRST:
        problems.append(f'首台是 {all_rows[0][0]}，预期 {EXPECTED_FIRST}（央视一套）')

    # Apple 分享包只在本机导出（StreamSource/ 不入库），没有就跳过这一项。
    if os.path.exists(SHARE):
        _, shared_items = load_items(SHARE)
        shared = []
        for item in shared_items:
            shared.extend(channels((item.get('inlinePlaylist') or '').replace('\r\n', '\n')))
        if shared != all_rows:
            diff = next(((a, b) for a, b in zip(shared, all_rows) if a != b), None)
            problems.append(f'Apple 分享包与 Android 资产不一致（首个差异 {diff}），'
                            f'重跑 Tools/tv-playlist/export_source.py')
    else:
        print('跳过 Apple 分享包比对（本机没有 StreamSource/Luma-网络电视.json）')

    if problems:
        print('\n'.join(problems))
        print('\n电视清单一致性检查失败')
        return 1
    print('电视清单一致性 OK（台号唯一、台数与首台符合口径、EPG 有地址）')
    return 0


if __name__ == '__main__':
    sys.exit(main())