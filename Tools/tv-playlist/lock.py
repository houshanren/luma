#!/usr/bin/env python3
"""清单快照：定稿 / 校验 / 恢复。

`pick.py` 的输出依赖 `work/` 里的一批实测文件（pool / probe / ocr / res / accept），
这些中间态一旦变化，重跑 pick 的台数就会漂（实测过 298 → 299 / 331）。
把定稿清单存成快照后：

- `python3 lock.py save`    当前 luma_tv.json + identities → `data/lock/`
- `python3 lock.py check`   当前清单与快照逐台比对（台名 / 台号 / 线路），有差异返回 1
- `python3 lock.py restore` 用快照恢复清单，再跑 normalize 重算身份

加台 / 加线时：`restore` 保证基线 → 改数据跑 pick → `normalize` → `check` 看差异
→ 确认后 `save`。
"""
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
IDENT = os.path.join(HERE, 'data', 'channel_identities.json')
LOCK = os.path.join(HERE, 'data', 'lock')


def load_ident(path):
    rows = json.load(open(path, encoding='utf-8'))
    if isinstance(rows, dict):
        rows = rows.get('channels', [])
    return {c['name']: c for c in rows}


def save():
    if not os.path.isdir(LOCK):
        os.makedirs(LOCK)
    shutil.copy2(ASSET, os.path.join(LOCK, 'luma_tv.json'))
    shutil.copy2(IDENT, os.path.join(LOCK, 'channel_identities.json'))
    rows = load_ident(IDENT)
    print(f'快照 {len(rows)} 台 / {sum(c["lines"] for c in rows.values())} 条 → {LOCK}')


def check():
    snap = load_ident(os.path.join(LOCK, 'channel_identities.json'))
    now = load_ident(IDENT)
    added = sorted(set(now) - set(snap))
    removed = sorted(set(snap) - set(now))
    renamed = [(n, snap[n]['no'], now[n]['no']) for n in snap if n in now
               and str(snap[n]['no']) != str(now[n]['no'])]
    line_diff = [(n, snap[n]['lines'], now[n]['lines']) for n in snap if n in now
                 and snap[n]['lines'] != now[n]['lines']]
    url_diff = [(n, [u for u in snap[n]['urls'] if u not in now[n]['urls']]) for n in snap
                if n in now and snap[n]['urls'] != now[n]['urls']]

    print(f'快照 {len(snap)} 台，当前 {len(now)} 台')
    for title, rows in (('新增台', added), ('删除台', removed),
                        ('台号变化', renamed), ('线路数变化', line_diff),
                        ('线路地址变化', url_diff)):
        print(f'{title}: {len(rows)}')
        for row in rows[:20]:
            print('   ', row)
    bad = any((added, removed, renamed, line_diff, url_diff))
    return 1 if bad else 0


def restore():
    for name in ('luma_tv.json', 'channel_identities.json'):
        src = os.path.join(LOCK, name)
        if not os.path.exists(src):
            sys.exit(f'没有快照：{src}')
    shutil.copy2(os.path.join(LOCK, 'luma_tv.json'), ASSET)
    subprocess.run([sys.executable, os.path.join(HERE, 'normalize.py')], check=True)
    print('已从快照恢复')


if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'check'
    if cmd == 'save':
        save()
    elif cmd == 'restore':
        restore()
    elif cmd == 'check':
        sys.exit(check())
    else:
        sys.exit('用法：lock.py save | check | restore')