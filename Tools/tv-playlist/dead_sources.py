import json
import os

P = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'data', 'cctv_hd.json')
hd = json.load(open(P))

# 2026-12-12 真机反馈：CCTV4/5/5+/13 里有假台、卖广告的。
# 逐条抓 3 帧 OCR 复核，确认这批「野源镜像」会把正片切成电视购物：
#   zbdq5 / dsdqpub / dsdqbv / 192.151.* / 198.204.*  同一台同一地址，隔一会儿就变卖药广告
ALIEN = {
    'http://198.204.228.26/live/cctv4m.m3u8': '广告贴片（400-913-5966 颜阳春）',
    'http://192.151.159.122:82/live/cctv4m.m3u8': 'CCTV4 中文国际美洲版，不是国内亚洲版',
    'http://192.151.150.154/live/cctv4m.m3u8': '野源镜像，同批地址实测插电视购物',
    'http://38.75.136.137:98/gslb/dsdqbv/cctv4m.m3u8?auth=test20251009': '野源镜像，同批地址实测插电视购物',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv4m': '野源镜像，同批地址实测插电视购物',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv5hd': '广告贴片（400-788-3916）',
    'http://38.75.136.137:98/gslb/dsdqpub/cctv5p.m3u8?auth=testpub': '广告贴片（400-689-3979 麦可通）',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv5p': '广告贴片（400-155-7515 樲柒唐汸）',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv6hd': '野源镜像，同批地址实测插电视购物',
    'http://38.75.136.137:98/gslb/dsdqpub/cctv9hd.m3u8?auth=testpub': '广告贴片（400-788-3916）',
    'http://38.75.136.137:98/gslb/dsdqpub/cctv13hd.m3u8?auth=testpub': '广告贴片（400-186-9106 铁古丹）',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv13hd': '同分发器，实测插贴片广告',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv14hd': '野源镜像，同批地址实测插电视购物',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv15hd': '野源镜像，同批地址实测插电视购物',
    'http://38.75.136.137:98/gslb/dsdqpub/cctv16hd.m3u8?auth=testpub': '广告贴片（400-913-5966 颜阳春）',
    'http://63.141.230.178:82/gslb/zbdq5.m3u8?id=cctv16hd': '广告贴片（400-913-5966 颜阳春）',
    'http://38.75.136.137:98/gslb/dsdqpub/cctv17hd.m3u8?auth=testpub': '野源镜像，同批地址实测插电视购物',
    'http://192.151.159.122:82/live/cctv2.m3u8': '同批野源镜像，实测随时切电视购物',
    'http://192.151.159.122:82/live/cctv8.m3u8': '同批野源镜像，实测随时切电视购物',
    'http://38.75.136.137:98/gslb/dsdqbv/cctv16hd.m3u8?auth=test20251009': '同批野源镜像，实测随时切电视购物',
}
hit = 0
for k, rows in hd.items():
    for r in rows:
        if r['url'] in ALIEN:
            r['verdict'] = 'alien'
            r['text'] = ALIEN[r['url']]
            r['verified'] = 1
            hit += 1
print('标记 alien', hit, '/', len(ALIEN))

NEW = json.load(open('/tmp/r2/new_lines.json'))
SRC = {
    '58.54.146.106': '58.54.146.106(1080i)', '113.90.154.189': '113.90.154.189(1080i)',
    '122.136.195.178': '中国IPTV-122', '112.27.5.218': '112.27.5.218(1080i)',
    '222.89.19.16': '222.89.19.16(1080i)', '218.13.139.26': '218.13.139.26(1080i)',
}
added = 0
for e in NEW:
    host = e['url'].split('//')[1].split('/')[0].split(':')[0]
    rows = hd.setdefault(e['key'], [])
    if any(r['url'] == e['url'] for r in rows):
        continue
    if not e.get('w') or not e.get('ar'):
        print('跳过（没测出）', e['url'])
        continue
    foil = e.get('field') or ''
    rows.append({
        'url': e['url'], 'ua': 'AptvPlayer-UA', 'src': SRC.get(host, host),
        'w': e['w'], 'h': e['h'], 'kbps': e.get('kbps'), 'verdict': 'match',
        'text': '抓帧核台 match（2026-12-12 换掉广告源时补测）', 'verified': 1,
        'ar': e['ar'], 'startup': e.get('startup'), 'played': e.get('played'),
        'fps': e.get('fps'), 'field': foil,
        'scan': 'i' if foil in ('tt', 'bb', 'tb', 'bt') else 'p',
    })
    added += 1
print('新增', added)
json.dump(hd, open(P, 'w'), ensure_ascii=False, indent=1)

for k in sorted(hd, key=lambda x: (len(x), x)):
    ok = [r for r in hd[k] if r.get('verdict') not in ('alien', 'dead')]
    print('%-8s 可用 %-2d %s' % (k, len(ok), ''.join(r['scan'] for r in ok)))