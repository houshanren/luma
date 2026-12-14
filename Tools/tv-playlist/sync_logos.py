#!/usr/bin/env python3
"""本地台标跟随清单自动生成：`tvlogo/NN-台名.png` 与 `tvlogo/index.txt` 一起重排。

以 `channel_identities.json` 为全集（当前 301 台）：
- 已有的图（index 旧条目、`台名.png`、`*-台名.png`）重命名成 `台号-台名.png`；
- 没有图的台，从清单里的 `tvg-logo` 远程地址下载一张存进 assets（断网也有台标）；
- index.txt 按 `TvLogoKit.fileName` 的 key 重写，App 不用改查找逻辑。

用法：`python3 normalize.py && python3 sync_logos.py`
"""
import glob
import json
import os
import re
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
IDENTITIES = os.path.join(HERE, 'data', 'channel_identities.json')
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')
LOGO_DIR = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/tvlogo')
INDEX = os.path.join(LOGO_DIR, 'index.txt')

CN_NUM = dict(zip('一二三四五六七八九十', range(1, 11)))
CN_DIGIT = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '七': 7, '八': 8, '九': 9}
FETCH_LIMIT = 80  # 一次最多补这么多张，防止某个源挂住整条管线


def chinese_number(text):
    """与 TvLogoKit.chineseNumber 对齐：十一 / 十七 这种两位也要认。"""
    if text == '十':
        return 10
    if text.startswith('十'):
        return 10 + (CN_DIGIT.get(text[1:]) or 0)
    if text.endswith('十'):
        d = CN_DIGIT.get(text[:-1])
        return d * 10 if d else None
    if '十' in text:
        tens, ones = text.split('十', 1)
        d = CN_DIGIT.get(tens)
        return d * 10 + (CN_DIGIT.get(ones) or 0) if d else None
    return CN_DIGIT.get(text)


def logo_key(name):
    """与 TvLogoKit.fileName 对齐：央视折成 CCTVn，其余去画质后缀。"""
    clean = re.split(r'[\(（]', name)[0].replace(' ', '').strip()
    if not clean:
        return None
    m = re.match(r'^(?:央视|中央)?([一二三四五六七八九十]{1,3})套(\+)?', clean)
    if m and chinese_number(m.group(1)):
        return f"CCTV{chinese_number(m.group(1))}{m.group(2) or ''}"
    m = re.match(r'^CCTV[- ]?(\d{1,2})(\+)?', clean, re.I)
    if m:
        return f"CCTV{m.group(1)}{m.group(2) or ''}"
    stripped = clean
    for suffix in ('高清', '超清', 'HD'):
        if stripped.endswith(suffix):
            stripped = stripped[:-len(suffix)]
    return stripped or clean


def safe(name):
    return name.replace('/', '／').replace('\n', '')


def read_index():
    rows = {}
    if not os.path.exists(INDEX):
        return rows
    for line in open(INDEX, encoding='utf-8').read().splitlines():
        if '\t' in line:
            key, old = line.split('\t', 1)
            rows[key] = old
    return rows


def load_logos():
    """清单里每台的 tvg-logo：{台名: url}。"""
    doc = json.load(open(ASSET, encoding='utf-8'))
    out = {}
    for line in doc['items'][0]['inlinePlaylist'].splitlines():
        if not line.startswith('#EXTINF'):
            continue
        name = line.rsplit(',', 1)[-1].strip()
        m = re.search(r'tvg-logo="([^"]*)"', line)
        if m and m.group(1):
            out[name] = m.group(1)
    return out


def scan_dir():
    """磁盘上已有的台标：`NN-台名.png` / `台名.png` → {logo_key: 文件名}。

    不依赖 index.txt，所以旧号、旧台名（`11-央视十一套.png`）也能认回来。
    """
    found = {}
    for f in os.listdir(LOGO_DIR):
        if not f.lower().endswith('.png'):
            continue
        stem = re.sub(r'^\d+\+?-', '', f[:-4])
        key = logo_key(stem)
        if key:
            found.setdefault(key, f)
    return found


def find_existing(name, index, key, on_disk):
    """按顺序找这张台标：index 旧名 → 目录里同 key → 台名.png → *-台名.png。"""
    for cand in (index.get(key), on_disk.get(key), f'{name}.png'):
        if cand and os.path.exists(os.path.join(LOGO_DIR, cand)):
            return cand
    hits = glob.glob(os.path.join(LOGO_DIR, f'*-{name}.png'))
    return os.path.basename(hits[0]) if hits else None


def download(url):
    """只收真正的图片（不少台标服务器 404 时回一张 HTML）。"""
    safe_url = urllib.parse.quote(url, safe=':/?&=%#')
    req = urllib.request.Request(safe_url, headers={'User-Agent': 'Mozilla/5.0'})
    with urllib.request.urlopen(req, timeout=15) as r:
        data = r.read(2_000_000)
    if len(data) < 512:
        return None
    if data[:8] == b'\x89PNG\r\n\x1a\n' or data[:2] == b'\xff\xd8' or data[8:12] == b'WEBP':
        return data
    return None


def prune(used):
    """删掉「号-台名.png」里已经不对应任何台的旧图（合并/删台留下的）。"""
    removed = []
    for f in os.listdir(LOGO_DIR):
        if not f.lower().endswith('.png') or f in used:
            continue
        if re.match(r'^\d+\+?-', f):
            os.remove(os.path.join(LOGO_DIR, f))
            removed.append(f)
    return removed


def main():
    channels = json.load(open(IDENTITIES, encoding='utf-8'))
    logos = load_logos()
    index = read_index()
    on_disk = scan_dir()
    fetched, renamed, kept = 0, 0, 0
    rows = []
    for ch in channels:
        key = logo_key(ch['name'])
        if not key:
            continue
        target = f"{safe(ch['no'])}-{safe(ch['name'])}.png"
        old = find_existing(ch['name'], index, key, on_disk)
        if old and old != target:
            src = os.path.join(LOGO_DIR, old)
            dst = os.path.join(LOGO_DIR, target)
            if os.path.exists(dst):
                os.remove(src)
            else:
                os.rename(src, dst)
            renamed += 1
        elif not old:
            url = logos.get(ch['name'])
            if url and fetched < FETCH_LIMIT:
                try:
                    data = download(url)
                except Exception:
                    data = None
                if data:
                    open(os.path.join(LOGO_DIR, target), 'wb').write(data)
                    fetched += 1
                else:
                    kept += 1
                    continue
            else:
                kept += 1
                continue
        rows.append((key, target))

    with open(INDEX, 'w', encoding='utf-8') as f:
        for key, name in rows:
            f.write(f'{key}\t{name}\n')
    removed = prune({name for _, name in rows})
    print(f'台标条目 {len(rows)}（重命名 {renamed}，新下载 {fetched}，没有图 {kept}，清掉旧图 {len(removed)}）')


if __name__ == '__main__':
    main()