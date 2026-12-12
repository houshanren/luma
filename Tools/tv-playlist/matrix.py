#!/usr/bin/env python3
"""生成「频道线路矩阵」：台号 / 台名 / 分组 / 源数 / 线路数 / 每条分辨率和码率 / 排序 / 节目单 / 回看。

数据全部来自仓库里的实测文件，不猜：
- Luma.Android/tv/src/main/assets/luma_tv.json   清单本身（顺序 = 展示顺序）
- data/res2.json                                947 条线路的分辨率 / 码率
- data/cctv_hd.json                             央视补线的 ffprobe 结果（含 fps / field_order）
- data/cctv_aspect.json                         有效画面比例（cropdetect）
- data/accept2.json / accept3.json              连播验收（起播 / 播了多久）
- data/epg_cover.json                           EPG 覆盖（epg_cov 实测结果）
"""
import json, os, re, csv
from collections import Counter, OrderedDict
from urllib.parse import urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
D = lambda n: os.path.join(HERE, 'data', n)
OUT_DIR = os.path.join(ROOT, 'docs/product')
OUT_MD = os.path.join(OUT_DIR, '频道线路矩阵-2026-12-12.md')
OUT_CSV = os.path.join(OUT_DIR, '频道线路矩阵-2026-12-12.csv')


def load_json(path, default):
    return json.load(open(path)) if os.path.exists(path) else default


# ---------- 实测数据 ----------
meta = {}
for row in load_json(D('res2.json'), []):
    meta.setdefault(row['url'], {}).update(
        w=row.get('w'), h=row.get('h'), kbps=row.get('kbps'))
for rows in load_json(D('cctv_hd.json'), {}).values():
    for row in rows:
        u = row.get('url')
        if not u:
            continue
        cur = meta.setdefault(u, {})
        for k in ('w', 'h', 'kbps', 'scan', 'fps', 'field', 'startup', 'played', 'verdict'):
            if row.get(k) is not None:
                cur[k] = row[k]
for u, ar in load_json(D('cctv_aspect.json'), {}).items():
    meta.setdefault(u, {})['ar'] = ar
acc = {}
for name in ('accept2.json', 'accept3.json'):
    acc.update(load_json(D(name), {}))
epg_covered = set(load_json(D('epg_cover.json'), {}).get('covered', []))
stream_kind = load_json(D('stream_kind.json'), {})

# ---------- 解析清单 ----------
doc = json.load(open(ASSET))
lines = [l for l in doc['items'][0]['inlinePlaylist'].splitlines() if l.strip()]
channels = []
for i, line in enumerate(lines):
    if not line.startswith('#EXTINF'):
        continue
    if i + 1 >= len(lines) or not lines[i + 1].startswith('http'):
        continue
    url = lines[i + 1]
    name = re.search(r'tvg-name="([^"]*)"', line)
    group = re.search(r'group-title="([^"]*)"', line)
    tvg = re.search(r'tvg-id="([^"]*)"', line)
    cap = re.search(r'catchup-source="([^"]*)"', line)
    item = dict(
        name=name.group(1) if name else '?',
        group=group.group(1) if group else '',
        tvg=tvg.group(1) if tvg else '',
        url=url,
        catchup=cap.group(1) if cap else None,
    )
    if channels and channels[-1]['name'] == item['name'] and channels[-1]['group'] == item['group']:
        channels[-1]['lines'].append(item)
    else:
        channels.append(dict(name=item['name'], group=item['group'], tvg=item['tvg'], lines=[item]))

# ---------- 台号：与 TvLive.numberById 同一套规则 ----------
def cctv_no(tvg, name):
    s = f'{tvg} {name}'
    if re.search(r'CCTV[-_ ]?(4K|8K)', s, re.I):
        return None
    m = re.search(r'CCTV[-_ ]?(\d{1,2})(?!\d)', s, re.I)
    return int(m.group(1)) if m and 1 <= int(m.group(1)) <= 17 else None


def is_plus(ch):
    return bool(re.search(r'CCTV[-_ ]?5\+|5PLUS|体育赛事', f"{ch['tvg']} {ch['name']}", re.I))


def is_cctv_family(ch):
    return ch['group'] == '央视' or 'CCTV' in (ch['tvg'] + ch['name']).upper() or ch['name'].startswith('央视')


taken, next_extra, next_free = set(), 18, 100
for ch in channels:
    n = cctv_no(ch['tvg'], ch['name'])
    if n is not None:
        if n in taken and not is_plus(ch):
            ch['no'] = None
        else:
            taken.add(n)
            ch['no'] = f'{n:02d}+' if is_plus(ch) else f'{n:02d}'
    elif is_cctv_family(ch):
        while next_extra in taken:
            next_extra += 1
        taken.add(next_extra)
        ch['no'] = str(next_extra)
        next_extra += 1
    else:
        while next_free in taken:
            next_free += 1
        taken.add(next_free)
        ch['no'] = str(next_free)
        next_free += 1


# ---------- 回看口径 ----------
def cntv_supported(ch):
    s = f"{ch['tvg']} {ch['name']}".upper()
    if re.search(r'CCTV[-_ ]?(4K|8K)', s):
        return False
    if re.search(r'CCTV[-_ ]?5\+|CCTV5PLUS|体育赛事', s):
        return True
    m = re.search(r'CCTV[-_ ]?(\d{1,2})(?![0-9])', s)
    return bool(m and 1 <= int(m.group(1)) <= 17)


def catchup_kind(ch):
    if ch['lines'][0]['catchup']:
        return '是 · 显式模板 3 天'
    if cntv_supported(ch):
        return '是 · 央视官方 VOD'
    if '?' in ch['lines'][0]['url']:
        return '尝试（playseek 兜底，探测后决定）'
    return '否（源未声明且非面板地址）'


def grade(m):
    h, kbps = m.get('h'), m.get('kbps') or 0
    if not h:
        return '未测'
    if h >= 1080 and kbps >= 2500:
        return '优秀'
    if h >= 1080:
        return '好'
    if h >= 720 and kbps >= 1200:
        return '好'
    if h >= 720:
        return '一般'
    return '偏低'


def fps_text(m):
    if m.get('fps'):
        scan = {'tt': '隔行', 'bb': '隔行', 'tb': '隔行', 'bt': '隔行'}.get(
            m.get('field') or '', '逐行' if m.get('scan') == 'p' else '')
        return f"{m['fps']} {'50 场' if scan == '隔行' else scan}".strip()
    return '未测'


def kind_text(u):
    v = stream_kind.get(u)
    if not v:
        return '—'
    if v['kind'] == 'live':
        return '直播'
    if v['kind'] == 'vod':
        return f"点播 {v.get('min', 0)}′（不是直播）"
    return '拉不到'


def host_of(u):
    return urlparse(u).netloc or u[:30]


def short_url(u, n=64):
    p = urlparse(u)
    s = (p.netloc + p.path) if p.netloc else u
    return s if len(s) <= n else s[:n - 1] + '…'


def acc_text(u):
    a = acc.get(u)
    if not a:
        return '—', '—'
    st = f"{a['startup']:.2f}s" if a.get('startup') is not None else '—'
    if a.get('ok'):
        return st, f"通过 {a.get('played', 0):.0f}s"
    return st, f"未通过（{a.get('errors', 0)} 次错误）"


# ---------- 输出 ----------
total_lines = sum(len(c['lines']) for c in channels)
explicit = [c for c in channels if c['lines'][0]['catchup']]
grp = Counter(c['group'].split('·')[0] for c in channels)
grp_lines = Counter()
for c in channels:
    grp_lines[c['group'].split('·')[0]] += len(c['lines'])
dist = Counter(len(c['lines']) for c in channels)
with_epg = [c for c in channels if c['name'] in epg_covered]
hosts = {host_of(l['url']) for c in channels for l in c['lines']}

md = []
md.append('# 频道线路矩阵 · 2026-12-12\n')
md.append(f'`luma_tv.json` 当前内置直播源的完整对照表：**{len(channels)} 个频道 / {total_lines} 条线路 / '
          f'{len(hosts)} 个源主机**。数字与排序都直接从清单和实测文件算出来，不是手抄。\n')
md.append('## 怎么读\n')
md.append('- **台号**：与 App 里一致。央视 17 套按台号（`05+` 与 05 共用），央视系无台号的从 18 起，'
          '卫视 / 地方 / 其它从 100 起按清单顺序排。')
md.append('- **排序**：`#1` 即默认首选，换线按顺序回退（`#1` 也是信号源面板里的第一条）。')
md.append('- **质量**：`优秀` = ≥1080p 且 ≥2500kbps；`好` = ≥1080p 或（≥720p 且 ≥1200kbps）；'
          '`一般` = ≥720p；`偏低` = <720p；`未测` = 没有实测记录。')
md.append('- **帧率**：`50 场` = 1080i50（`field_order=tt/bb`，MBAFF 也算）；`逐行` = 25p。'
          '没跑过 ffprobe 的线路写「未测」，不猜。')
md.append('- **有效比**：cropdetect 实测的画面比例，<1.6 表示 1080 帧里装 4:3 画面（左右黑边）。')
md.append('- **节目单**：按 `data/epg_cover.json`（2026-12-12 19:30 实测，3 个可用 EPG 源合并）判断。')
md.append('- **回看**：`显式模板` = 清单里写了 `catchup-source`（22 台）；`央视官方 VOD` = 走 `CntvCatchUp`；'
          '`尝试` = 走 `defaultCatchUpTemplate()` 的 playseek 兜底，点开先探测。\n')
md.append('## 一、概览\n')
md.append('| 指标 | 数值 |\n|---|---|')
md.append(f'| 频道数 | {len(channels)} |')
md.append(f'| 线路数 | {total_lines} |')
md.append(f'| 源主机数 | {len(hosts)} |')
kind_cnt = Counter(stream_kind[l['url']]['kind'] for c in channels for l in c['lines'] if l['url'] in stream_kind)
md.append(f"| 线路形态（扫描 {sum(kind_cnt.values())} 条） | 直播 {kind_cnt.get('live', 0)}、"
          f"点播 {kind_cnt.get('vod', 0)}、拉不到 {kind_cnt.get('fail', 0)} |")
md.append(f'| 线路数分布 | ' + '、'.join(f'{k} 条 {v} 台' for k, v in sorted(dist.items())) + ' |')
md.append(f'| 显式回看模板 | {len(explicit)} 台 |')
md.append(f'| 有节目单 | {len(with_epg)} / {len(channels)}（{len(with_epg) * 100 // len(channels)}%） |')
md.append('\n| 分组 | 频道数 | 线路数 |\n|---|---:|---:|')
for g, n in grp.most_common():
    md.append(f'| {g} | {n} | {grp_lines[g]} |')
md.append('\n## 二、每台总表\n')
md.append('| 台号 | 频道 | 分组 | 源数 | 线路数 | 可用线路 | 首条画质 | 最好线路 | 回看 | 节目单 |')
md.append('|---|---|---|---:|---:|---:|---|---|---|---|')
for c in channels:
    ms = [meta.get(l['url'], {}) for l in c['lines']]
    best = max(ms, key=lambda m: ((m.get('h') or 0), (m.get('kbps') or 0)))
    first = ms[0]
    first_q = f"{first.get('h')}p/{first.get('kbps')}k" if first.get('h') else '未测'
    best_q = f"{best.get('h')}p/{best.get('kbps')}k" if best.get('h') else '未测'
    srcs = len({host_of(l['url']) for l in c['lines']})
    alive = sum(1 for l in c['lines'] if stream_kind.get(l['url'], {}).get('kind') != 'fail')
    md.append(f"| {c['no']} | {c['name']} | {c['group']} | {srcs} | {len(c['lines'])} | {alive} | "
              f"{first_q} | {best_q} | {catchup_kind(c)} | {'有' if c['name'] in epg_covered else '无'} |")
md.append('\n> `可用线路` = 扫清单时能拉到 m3u8 的条数；「拉不到」多半是面板限速/临时超时，过一阵会恢复。\n')
# 异常台：完全不可用 / 首条不是直播
zero = [c for c in channels if all(stream_kind.get(l['url'], {}).get('kind') == 'fail' for l in c['lines'])]
first_bad = [c for c in channels
             if stream_kind.get(c['lines'][0]['url'], {}).get('kind') not in (None, 'live')
             and c not in zero]
md.append('## 三、需要处理的异常（扫清单时发现）\n')
md.append(f'- **完全不可用**：{len(zero)} 台' + ('：' + '、'.join(c['name'] for c in zero) if zero else ''))
md.append(f'- **首条不是直播**（有备用，但默认那条会先失败一次）：{len(first_bad)} 台')
for c in first_bad:
    md.append(f"  - `{c['no']}` {c['name']}："
              f"{kind_text(c['lines'][0]['url'])} · {short_url(c['lines'][0]['url'])}")
md.append('')
md.append('## 四、线路明细（按台的展示顺序）\n')
md.append('| 台号 | 频道 | # | 类型 | 源主机 | 路径 | 分辨率 | 码率 kbps | 帧率 | 有效比 | 质量 | 起播 | 连播验收 | 台标 |')
md.append('|---|---|---:|---|---|---|---|---:|---|---:|---|---|---|---|')
rows_csv = []
for c in channels:
    for idx, l in enumerate(c['lines'], 1):
        m = meta.get(l['url'], {})
        res = f"{m.get('w')}×{m.get('h')}" if m.get('w') and m.get('h') else '未测'
        kbps = m.get('kbps') or ''
        ar = m.get('ar')
        ar_t = f'{ar:.2f}{"（4:3）" if ar and ar < 1.6 else ""}' if ar else '—'
        st, ac = acc_text(l['url'])
        badge = m.get('verdict')
        badge_t = {'match': '一致', 'mismatch': '不一致', 'dead': '死链', 'alien': '野源'}.get(badge, '—')
        md.append(f"| {c['no']} | {c['name']} | #{idx} | {kind_text(l['url'])} | {host_of(l['url'])} | "
                  f"{short_url(l['url'])} | {res} | {kbps} | {fps_text(m)} | {ar_t} | {grade(m)} | {st} | {ac} | {badge_t} |")
        rows_csv.append([c['no'], c['name'], c['group'], idx, kind_text(l['url']), host_of(l['url']), l['url'],
                         res, kbps, fps_text(m), '' if ar is None else f'{ar:.2f}', grade(m), st, ac,
                         catchup_kind(c), '有' if c['name'] in epg_covered else '无'])
md.append('\n## 四、口径与已知空白\n')
md.append(f'- 分辨率 / 码率有实测记录的线路：{sum(1 for c in channels for l in c["lines"] if meta.get(l["url"], {}).get("h"))}'
          f' / {total_lines}；其余写「未测」（后补的央视 1080 面板线只测过 45 秒连播，没全量测分辨率）。')
md.append('- 帧率只有央视专项那批跑过 ffprobe（`data/cctv_hd.json`）；其它 host 没测，写「未测」而不是按 25 猜。')
md.append('- 台标核验只有央视专项那批有（`match/dead/alien`）；其它线路写「—」，不代表没核过台——'
          '它们是 OCR 全量核台（`ocr4.json`）选进来的，只是这里没逐条贴结论。')
md.append('- 回看「尝试」不等于能看：40 个 host 采样里 0 个真认 playseek（详见验收报告 §5）。')
md.append('- 节目单覆盖是 2026-12-12 19:30 的快照；`epg.aptv.app/xml` 已失效（403 HTML）。')

open(OUT_MD, 'w').write('\n'.join(md) + '\n')
with open(OUT_CSV, 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['台号', '频道', '分组', '线路#', '类型', '源主机', '完整地址', '分辨率', '码率kbps',
                '帧率', '有效比', '质量', '起播', '连播验收', '回看', '节目单'])
    w.writerows(rows_csv)
print('频道', len(channels), '线路', total_lines, '源主机', len(hosts))
print('显式回看', len(explicit), '有节目单', len(with_epg))
print('写出', OUT_MD)
print('写出', OUT_CSV)
