import json, os, re, urllib.parse, sys
from collections import Counter, OrderedDict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)

from build_pool import key_of

# 中间产物目录：默认 tools/tv-playlist/work，可用 LUMA_TV_WORK 指到别处
BASE = os.environ.get('LUMA_TV_WORK') or os.path.join(HERE, 'work')
ASSET = os.path.join(ROOT, 'Luma.Android/tv/src/main/assets/luma_tv.json')

# 台标源站 `live.fanmingming.com` / `.cn` 已下线（2026-12 实测 DNS 无响应），
# 同一份仓库在 jsDelivr 有镜像；生成清单时统一改写，避免再产出死链。
LOGO_MIRRORS = (
    ('https://live.fanmingming.com/tv/',
     'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/'),
    ('https://live.fanmingming.cn/tv/',
     'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/'),
)


def logo_url(value):
    if not value:
        return value
    for old, new in LOGO_MIRRORS:
        value = value.replace(old, new)
    return value


TARGET = 700
MAX_LINES = 6

# 清单形态扫描结果（scan_kind.py → data/stream_kind.json）。
# 有 #EXT-X-ENDLIST 且总时长 >5 分钟的是点播视频，不是直播：
# 湖南卫视曾把一条 175 分钟的点播录像当首选，进台先播的是别的片子。
STREAM_KIND = {}
_kind_path = os.path.join(HERE, 'data', 'stream_kind.json')
if os.path.exists(_kind_path):
    STREAM_KIND = json.load(open(_kind_path))


def is_vod(u):
    return (STREAM_KIND.get(u) or {}).get('kind') == 'vod'


# 蜻蜓FM 是广播（HLS 里只有 aac 音轨，没有视频），但一堆 m3u 把它挂在电视台名下。
# 这种台进电视就是黑屏放声音，属于「挂羊头卖狗肉」，一律不收。
AUDIO_HOSTS = ('qingting.fm',)


def is_audio(u):
    return any(h in u for h in AUDIO_HOSTS)


# 2026-12-12：`112.123.243.37:50085` 的路径编号和台号差 1~2（CCTV10 给的是 0011，
# 也就是 CCTV11），且实测 60 秒只播 20 秒。整台拉黑。
BAD_HOSTS = ('112.123.243.37',)


def is_bad_host(u):
    return any(h in u for h in BAD_HOSTS)


def catchup_attr(ci):
    """回看属性：把咪咕面板的绝对地址写成模板。

    咪咕 `live.php?id=<台>&playseek=<起>-<止>` 实测返回整段 VOD 清单
    （600 段 × 6s = 3600s，带 #EXT-X-ENDLIST）。这是央视 16 个台唯一实测可用的回看，
    txiptv 那批面板（58.54 / 112.123 / 113.90）**不认 playseek**，
    加参数只会返回同一条直播滑窗清单。
    """
    tmpl = ci['url'] + '&playseek=${(b)yyyyMMddHHmmss}-${(e)yyyyMMddHHmmss}'
    ua = ci.get('ua') or 'AptvPlayer-UA'
    # `catchup-user-agent` 单独写：咪咕面板不带 AptvPlayer-UA 一律回 HTML 404，
    # 而这条属性挂在直播线路上，不能污染直播请求（面板线路不认这个 UA 也照样能播）。
    return (f'catchup="append" catchup-source="{tmpl}" catchup-days="{ci.get("days") or 3}"'
            f' catchup-user-agent="{ua}"')


CN_RE = re.compile(r'[\u4e00-\u9fff]')
NOISE_RE = re.compile(r'(?i)(\bHD\b|\bSD\b|1080|720|\d{3,4}p|50 ?FPS|HEVC|Geo-?blocked|America|Europe|IPV4|IPV6|\[|\]|\(\))')

# 影视点播 / 春晚录像 / 外台占位：不是我们要的电视台
DROP_NAMES = {
    '七龙珠', '亮剑', '人在囧途', '人在囧途之泰囧', '人在囧途之港囧', '使徒行者',
    '倩女幽魂妖魔道', '倩女幽魂道道道', '名侦探柯南', '寒战', '我不是药神',
    '我是特种兵之利刃出鞘', '拆弹专家1', '拆弹专家2', '水浒传', '活佛济公3', '狂飙',
    '知否知否', '精灵宝可梦', '西游记', '让子弹飞', '闯关东', '龙门飞甲', '重温经典',
    '音乐现场', '1987年春晚', '1988年春晚', '1989年春晚', '春晚2024', '春晚2025', '2025年春晚',
    '特种兵之火凤凰', 'RT News（英语国际）', 'RT Arabic（阿语）', 'RT DE（德语）',
    'RT Español（西语）', 'RT Français（法语）', 'RT Balkan （塞尔维亚语）',
    # 台名信息不足，无法确定是哪一台（放上去就是错台）
    '央视', '新闻综合', '沈腾电影',
}
DROP_GROUP = ('点播电影', '电视剧频道', '春晚频道', 'Religious', 'Shopping', 'Undefined')

# iptv-org 那批用英文名收录的台，其实是中文台：折回中文名，和中文来源并成一台
EN_CN = {
    'Anhui TV': '安徽卫视',
    'Hebei TV': '河北卫视',
    'Nei Monggol TV': '内蒙古卫视',
    'Xizang TV Chinese': '西藏卫视',
    'Xiamen Star TV China': '厦门卫视',
    'Fujian Straits TV': '海峡卫视',
    'Baicheng TV': '白城新闻综合',
    'CETV-1': '中国教育一台',
    'CETV-3': '中国教育三台',
    'Chaozhou Public Channel': '潮州公共',
    'Chifeng Comprehensive News Chanel': '赤峰新闻综合',
    'Chuxiong News Channel': '楚雄新闻综合',
    'Dongguan Comprehensive News Channel': '东莞新闻综合',
    'Fujian Children\'s Channel': '福建少儿',
    'Guangxi Variety & Travel Channel': '广西综艺旅游',
    'Harbin Comprehensive News Channel': '哈尔滨新闻综合',
    'Harbin Movie Channel': '哈尔滨影视',
    'Hunan Economy Channel': '湖南经视',
    'Jiangsu Public & News Channel': '江苏公共新闻',
    'Jilin City Channel': '吉林市新闻综合',
    'Jilin Lifestyle Channel': '吉林市生活',
    'Jilin Movie Channel': '吉林市影视',
    'Jilin Rural Channel': '吉林市乡村',
    'Jingmen Comprehensive News Channel': '荆门新闻综合',
    'Lanzhou Comprehensive News Channel': '兰州新闻综合',
    'Lanzhou Culture & Tourism Channel': '兰州文旅',
    'Nei Monggol TV 2 Mongolian Culture Channel': '内蒙古蒙语文化',
    'Siping TV': '四平新闻综合',
    'Tonghua TV': '通化新闻综合',
    'Xinjiang TV 2': '新疆2台',
    'Xinjiang TV 3': '新疆3台',
    'Xinjiang TV 5': '新疆5台',
    'Xinjiang TV 8': '新疆8台',
    'Xizang TV Tibetan': '西藏藏语卫视',
    'Yanbian Cinese Comprehensive Channel': '延边新闻综合',
    'Yichang Sanxia General Channel': '宜昌三峡综合',
    'Yichang Sanxia Travel & Life Channel': '宜昌三峡旅游生活',
    'RTHK TV 31': '港台电视31',
    'QTV-1': '青岛QTV-1', 'QTV-2': '青岛QTV-2', 'QTV-3': '青岛QTV-3',
    'QTV-4': '青岛QTV-4', 'QTV-5': '青岛QTV-5', 'QTV-6': '青岛QTV-6',
    'CGTNSpanish': 'CGTN西班牙语',
    'CGTN Documentary': 'CGTN纪录',
    'CGTN': 'CGTN英语',
    'TV BRICS Chinese': 'TV BRICS',
}

# 同一台在不同源里的别名，先并名再归一
ALIAS = {
    '上海欢笑剧场': '欢笑剧场', '上海都市剧场': '都市剧场',
    'CGTN西语': 'CGTN西班牙语', 'CGTN记录': 'CGTN纪录',
}

CITY = {
    '七台河': '黑龙江', '哈尔滨': '黑龙江', '甘南': '黑龙江', '牡丹江': '黑龙江',
    '万州': '重庆', '江津': '重庆', '荣昌': '重庆', '永川': '重庆', '涪陵': '重庆',
    '万荣': '山西', '万载': '江西', '三明': '福建', '上虞': '浙江', '上街': '河南',
    '临夏': '甘肃', '乐至': '四川', '九台': '吉林', '云和': '浙江', '云霄': '福建',
    '井研': '四川', '亳州': '安徽', '任丘': '河北', '余姚': '浙江', '余杭': '浙江',
    '六安': '安徽', '兰溪': '浙江', '兴隆': '河北', '前郭': '吉林', '剑阁': '四川',
    '南京': '江苏', '南宁': '广西', '古县': '山西', '句容': '江苏', '名山': '四川',
    '嘉兴': '浙江', '嘉峪关': '甘肃', '固镇': '安徽', '天祝': '甘肃', '太谷': '山西',
    '夹江': '四川', '定襄': '山西', '嵊州': '浙江', '嵊泗': '浙江', '常熟': '江苏',
    '平泉': '河北', '平湖': '浙江', '平遥': '山西', '广元': '四川', '广安': '四川',
    '广州': '广东', '广德': '安徽', '庆元': '浙江', '延津': '河南', '延边': '吉林',
    '开化': '浙江', '张掖': '甘肃', '徐州': '江苏', '敦化': '吉林', '文山': '云南',
    '文成': '浙江', '新昌': '浙江', '新沂': '江苏', '新野': '河南', '旺苍': '四川',
    '昌黎': '河北', '普陀': '浙江', '朝天': '四川', '松潘': '四川', '松阳': '浙江',
    '武义': '浙江', '武汉': '湖北', '武进': '江苏', '永嘉': '浙江', '永城': '河南',
    '永昌': '甘肃', '汪清': '吉林', '汶川': '四川', '汾西': '山西', '沐川': '四川',
    '泸县': '四川', '泸州': '四川', '洞头': '浙江', '海宁': '浙江', '清河': '河北',
    '湖州': '浙江', '滦平': '河北', '潜山': '安徽', '灌阳': '广西', '灵璧': '安徽',
    '烟台': '山东', '玛纳斯': '新疆', '珲春': '吉林', '白山': '吉林', '白银': '甘肃',
    '磐石': '吉林', '祁门': '安徽', '绍兴': '浙江', '缙云': '浙江', '舒兰': '吉林',
    '苍南': '浙江', '苏州': '江苏', '范县': '河南', '荆门': '湖北', '荥经': '四川',
    '荥阳': '河南', '营山': '四川', '萧山': '浙江', '衡水': '河北', '衢江': '浙江',
    '诸暨': '浙江', '象山': '浙江', '辉南': '吉林', '通化': '吉林', '遂昌': '浙江',
    '邢台': '河北', '邯郸': '河北', '金川': '四川', '铜陵': '安徽', '镇江': '江苏',
    '长子': '山西', '长影': '吉林', '长春': '吉林', '长沙': '湖南', '长白山': '吉林',
    '长白': '吉林', '雅安': '四川', '青川': '四川', '青田': '浙江', '靖江': '江苏',
    '龙泉': '浙江', '龙游': '浙江', '东丰': '吉林', '东辽': '吉林', '农安': '吉林',
    '德惠': '吉林', '双阳': '吉林', '四平': '吉林', '松原': '吉林', '柳河': '吉林',
    '桦甸': '吉林', '永吉': '吉林', '江源': '吉林', '白城': '吉林', '辽源': '吉林',
    '集安': '吉林', '靖宇': '吉林', '龙井': '吉林', '东阳': '浙江', '金华': '浙江',
    '平顶山': '河南', '梨园': '河南', '武术世界': '河南', '潮州': '广东', '赤峰': '内蒙古',
    '楚雄': '云南', '东莞': '广东', '兰州': '甘肃', '宜昌': '湖北', '青岛': '山东',
    '吉林市': '吉林', '双辽': '吉林', '湖南': '湖南', '广西': '广西', '福建': '福建',
}

PROVINCE = ['北京', '天津', '上海', '重庆', '河北', '山西', '辽宁', '吉林', '黑龙江', '江苏', '浙江',
            '安徽', '福建', '江西', '山东', '河南', '湖北', '湖南', '广东', '广西', '海南', '四川',
            '贵州', '云南', '西藏', '陕西', '甘肃', '青海', '宁夏', '新疆', '内蒙古']


def clean_name(meta, key=''):
    if key.startswith('ws:'):
        return key[3:]
    best, best_score = meta['name'], -99
    for n in meta.get('names', [meta['name']]):
        s = 0.0
        if CN_RE.search(n):
            s += 10
        if NOISE_RE.search(n):
            s -= 6
        s += min(len(n), 14) * 0.2
        if s > best_score:
            best, best_score = n, s
    n = re.sub(r'\s*[\(\[]?(1080p|720p|4K|8K|HD|SD|50 ?FPS|HEVC|Geo-?blocked)[\)\]]?\s*$', '',
               best, flags=re.I)
    return n.strip() or best


def canon_name(name):
    """去「央视 / CCTV / 中央」前缀后再归一，避免「女性时尚」与「央视女性时尚」散成两台。"""
    m = re.match(r'^(央视|CCTV|中央)[-_ ]?(.{2,})$', name)
    if m and not re.match(r'^[一二三四五六七八九十0-9]+', m.group(2)):
        return m.group(2)
    return name


def group_of(key, name, raw):
    if key.startswith('cctv') or name.startswith('央视') or name.startswith('CCTV'):
        return '央视'
    if key.startswith('ws:'):
        w = key[3:]
        if any(k in w for k in ('凤凰', '香港', '澳门', '莲花', '星空', '珠江')):
            return '港澳'
        return '卫视'
    if '卫视' in name:
        if name in ('凤凰卫视中文台', '凤凰卫视资讯台', '凤凰中文', '凤凰资讯'):
            return '港澳'
        if name in ('人间卫视', '华藏卫视'):
            return '台湾'
        return '卫视'
    if any(k in name for k in ('翡翠', '明珠', '香港', '澳门', '澳视', '凤凰', 'HOY', '港台')):
        return '港澳'
    if any(k in name for k in ('中天', '东森', '三立', '民视', '台视', '华视', 'TVBS', '亚洲')):
        return '台湾'
    if any(k in raw for k in ('日本', '韓國', '韩国')) or any(k in name for k in ('NHK', '韩国', '日本')):
        return '日韩'
    if any(k in name for k in ('CHC', '电影', '剧场', '影院', '大片', '影迷')):
        return '电影'
    if any(k in name for k in ('纪录', '纪实', '求索')):
        return '纪实'
    if any(k in name for k in ('卡通', '动画', '少儿', '动漫')):
        return '少儿'
    if any(k in name for k in ('体育', '足球', '钓鱼', '围棋')):
        return '体育'
    p = province_of(name, raw)
    if p:
        return f'地方·{p}'
    return '其他'


def province_of(name, raw=''):
    for p in PROVINCE:
        if name.startswith(p) or p in (raw or ''):
            return p
    for city, p in CITY.items():
        if name.startswith(city) or city in name[:4]:
            return p
    return ''


def tvg_of(key, name):
    if key.startswith('cctv'):
        if key == 'cctv5plus':
            return 'CCTV5+'
        return 'CCTV' + key[4:]
    if key.startswith('ws:'):
        return key[3:]
    return name


PRI = {'卫视': 1, '港澳': 2, '台湾': 3, '地方': 4, '电影': 5, '纪实': 6,
       '少儿': 7, '体育': 8, '日韩': 9, '其他': 10}

# 卫视的展示顺序按「大家平时遥控器的习惯」排，不再按台名 Unicode 排
# （按台名排会变成 东南/东方/云南…，跟电视台号完全不是一回事）。
# 顺序参考各地有线 / EPG 里常见的排列：一线卫视在前，然后按大区走一遍。
WS_ORDER = [
    '湖南卫视', '浙江卫视', '江苏卫视', '东方卫视', '北京卫视',
    '安徽卫视', '广东卫视', '深圳卫视', '江西卫视', '河南卫视',
    '湖北卫视', '东南卫视', '黑龙江卫视', '吉林卫视', '辽宁卫视',
    '河北卫视', '山西卫视', '陕西卫视', '甘肃卫视', '宁夏卫视',
    '青海卫视', '新疆卫视', '西藏卫视', '内蒙古卫视', '广西卫视',
    '云南卫视', '贵州卫视', '重庆卫视', '厦门卫视', '海峡卫视',
    '大湾区卫视', '延边卫视', '康巴卫视', '安多卫视',
]


def priority(key, group, name):
    if group == '央视':
        if key.startswith('cctv') and key[4:].isdigit():
            return (0, int(key[4:]))
        if key == 'cctv5plus':
            return (0, 5.5)
        return (0, 90)
    if group == '卫视':
        ws = key[3:] if key.startswith('ws:') else name
        try:
            return (1, WS_ORDER.index(ws))
        except ValueError:
            return (1, 200)
    base = group.split('·')[0]
    sub = PROVINCE.index(group.split('·')[1]) if base == '地方' and group.split('·')[1] in PROVINCE else 0
    return (PRI.get(base, 10), sub)


def quality(u):
    r = resolution.get(u)
    if r and r['h']:
        return (r['h'], r['kbps'])
    p = probe_by_url.get(u) or {}
    if p.get('h'):
        return (p['h'], p.get('bw') or 0)
    if '101.35.240.114' in u:
        return (720, 500)
    return (0, 0)


def ua_of(u):
    for h, hu in UA_HOST.items():
        if h in u:
            return hu
    return None


def accept_pass(u):
    """3 分钟/1 分钟连播验收：没测过的保留，测过的必须真的跑满、且没有明显停顿。"""
    a = accept.get(u)
    if not a:
        return None
    if not a.get('ok'):
        return False
    dur = a.get('played') or 0
    speed = dur / max(0.1, (a.get('wall') or 1) - (a.get('startup') or 0))
    # 低并发复测（8 路/40s）要求更严；高并发那一轮（14~16 路）网速被自己挤占，阈值放宽
    need = 0.92 if src_of.get(u) == 'low' else 0.80
    if speed < need:
        return False
    if (a.get('startup') or 99) > 5.0:
        return False
    return True


def accept_speed(u):
    a = accept.get(u) or {}
    if not a.get('wall'):
        return -1.0
    return (a.get('played') or 0) / max(0.1, a['wall'] - (a.get('startup') or 0))


def accept_rank(u):
    a = accept.get(u) or {}
    st = a.get('startup')
    if st is None:
        return 2
    return 0 if st <= 2.5 else (1 if st <= 4.0 else 2)


# 央视首条线路的 180 秒实测（data/cctv_steady.json）：
# lag = 跑的过程中单次最长「下载落后于播放」的秒数，played = 三分钟里真播了多少秒。
# 1080i50 比 1080p25 顺，但如果这条线自己都喂不满，画质优势没意义 → 排序时先看稳不稳。
STEADY = {}
_steady_path = os.path.join(HERE, 'data', 'cctv_steady.json')
if os.path.exists(_steady_path):
    STEADY = json.load(open(_steady_path))
STEADY_HOST_BAD = {re.match(r'https?://([^/]+)/', u).group(1) for u, s in STEADY.items()
                   if (s.get('lag') or 0) > 12 or (s.get('played') or 0) < 165}
# 只有「这台机器上测过的每一条都卡」才连坐整台；测一条坏一条就否定整台会误伤
# （113.90.154.189 的 CCTV14 卡、CCTV17 稳，其它编号不该跟着陪葬）
_ok_hosts = {re.match(r'https?://([^/]+)/', u).group(1) for u, s in STEADY.items()
             if (s.get('lag') or 0) <= 12 and (s.get('played') or 0) >= 165}
STEADY_HOST_BAD -= _ok_hosts


def steady_rank(u):
    """0=实测跑得很稳，1=没测过，2=实测卡过（lag>12s 或没播满 165s）。

    另外按主机算一次连坐：同一个省份面板只要有一条线实测卡死（比如
    `112.27.5.218` 的 CCTV1 三分钟只播了 133 秒、单次落后 95 秒），
    这台机器上其它编号也不该再当首选——它们的毛病是同一个限速。
    """
    s = STEADY.get(u)
    if s:
        return 2 if ((s.get('lag') or 0) > 12 or (s.get('played') or 0) < 165) else 0
    host = re.match(r'https?://([^/]+)/', u)
    host = host.group(1) if host else u
    if host in STEADY_HOST_BAD:
        return 2
    return 0 if u in accept else 1


MIGU = '101.35.240.114'
# 有的站只认特定 UA：不带这个 UA 就完全不响应（表现为超时），不是源坏了
UA_HOST = {'112.27.5.218': 'AptvPlayer-UA'}
# LUMA_STRICT=0 → 连播没通过的线路也放进来（台数会多、体验会差），默认严格
STRICT = os.environ.get('LUMA_STRICT', '1') != '0'


def wrong_channel(canon, u):
    """面板站里有几条「名字像但内容不是」的线路，实测抓帧确认过：
    cctv5p = CCTV5+（不是 CCTV5）；cctv4k = CCTV4K、cctv8k = CCTV8K（都不是数字频道本体）。
    cctv4 还要挡掉欧洲版中继：那两个地址播的是 CCTV4 欧洲/美洲版，不是国内亚洲版。"""
    l = u.lower()
    if canon != 'cctv5plus' and 'cctv5p' in l:
        return True
    if canon == 'cctv4' and ('cctv4k' in l or 'cdn-redge' in l or 'cdnbarinas' in l):
        return True
    if canon == 'cctv8' and 'cctv8k' in l:
        return True
    return False


def collect(orig_keys, strict=True, canon=''):
    items = []
    for key in orig_keys:
        for r in probe.get(key, []):
            if not r['ok']:
                continue
            if is_vod(r['url']):
                continue
            if is_audio(r['url']):
                continue
            if is_bad_host(r['url']):
                continue
            if canon and wrong_channel(canon, r['url']):
                continue
            if strict and STRICT and accept_pass(r['url']) is False:
                continue
            v = ocr.get(r['url'])
            if v and v['verdict'] in ('dead', 'alien'):
                continue
            items.append(r)
    best = {}
    for r in items:
        u = r['url']
        p = urllib.parse.urlparse(u)
        k = p.netloc + p.path
        if k not in best or quality(u) > quality(best[k]['url']):
            best[k] = r
    return list(best.values())


if __name__ == '__main__':
    pool = json.load(open(os.path.join(BASE, 'pool.json')))
    probe = json.load(open(os.path.join(BASE, 'probe2.json')))
    ocr = json.load(open(os.path.join(BASE, 'ocr4.json')))
    sel = os.path.join(BASE, 'ocr_sel.json')
    if os.path.exists(sel):
        ocr.update(json.load(open(sel)))
    resolution = {x['url']: x for x in json.load(open(os.path.join(BASE, 'res2.json')))}
    # 本轮补的央视 1080 线路（实测分辨率 + 核台结论都记在 data/cctv_hd.json）
    EXTRA = {}
    extra_path = os.path.join(HERE, 'data', 'cctv_hd.json')
    if os.path.exists(extra_path):
        for k, rows in json.load(open(extra_path)).items():
            EXTRA[k] = rows
            for e in rows:
                resolution.setdefault(e['url'], {'url': e['url'], 'w': e.get('w', 1920),
                                                 'h': e.get('h', 1080), 'kbps': e.get('kbps', 0)})
                if e.get('verdict') in ('alien', 'dead'):
                    # 之前核台记的是 match、现在实测变成广告/死链的，必须以最新一次为准
                    ocr[e['url']] = {'key': k, 'verdict': e['verdict'], 'text': '', 'frames': 0}
                elif e.get('verdict'):
                    ocr.setdefault(e['url'], {'key': k, 'verdict': e['verdict'], 'text': '', 'frames': 0})
    EXTRA_UA = {e['url']: e['ua'] for rows in EXTRA.values() for e in rows if e.get('ua')}
    # data/cctv_hd.json 里判成 alien/dead 的地址在这张表里也拉黑一次：
    # 这些线是从候选池（pool）进来的，只在 EXTRA 里标 verdict 拦不住它们。
    # 2026-12-12：zbdq5 / dsdqpub 这批野源镜像会把正片切成卖药广告（CCTV4/5/5+/13/16）。
    BAD_URLS = {e['url'] for rows in EXTRA.values() for e in rows
                if e.get('verdict') in ('alien', 'dead')}
    # 央视线路的有效画面比例（cropdetect 实测，裁掉黑边后的 宽/高）。
    # 1080 的帧里塞 4:3 画面（左右大黑边）也算不达标，这类线不进央视。
    aspect_path = os.path.join(HERE, 'data', 'cctv_aspect.json')
    ASPECT = json.load(open(aspect_path)) if os.path.exists(aspect_path) else {}
    # 逐条实测的扫描方式：1080i50（50 场/秒）运动比 1080p25 顺一倍，
    # 央视 1~17 官方就是 50i，能拿到 50i 的线路排在同分辨率的 25p 前面。
    INTERLACED = {}
    for rows in EXTRA.values():
        for e in rows:
            if e.get('ar'):
                ASPECT.setdefault(e['url'], e['ar'])
            if e.get('scan'):
                INTERLACED[e['url']] = e['scan'] == 'i'
    # 回看能力表以仓库里的 data/ 为准（work/ 只是上一次的中间产物：
    # 曾经改 data/catchup_ok.json 却发现不生效，就是因为这里读的是 work/）。
    catchup_ok = {}
    for _p in (os.path.join(HERE, 'data', 'catchup_ok.json'),
               os.path.join(BASE, 'catchup_ok.json')):
        if os.path.exists(_p):
            catchup_ok = json.load(open(_p))
            break
    accept = json.load(open(os.path.join(BASE, 'accept2.json')))
    src_of = {u: 'wide' for u in accept}
    a3p = os.path.join(BASE, 'accept3.json')
    if os.path.exists(a3p):
        a3 = json.load(open(a3p))
        # 低并发复测的结果覆盖上一轮（上一轮 14 路并发，有假阴性）
        accept.update(a3)
        src_of.update({u: 'low' for u in a3})
    probe_by_url = {r['url']: r for v in probe.values() for r in v}

    # 先把中英文同台的名字统一，再按归一化台名并成一台
    merged = OrderedDict()
    for key, meta in pool.items():
        name = clean_name(meta, key)
        raw = meta.get('group') or ''
        if not CN_RE.search(name):
            base = re.sub(r'\s*[\(\[].*$', '', name).strip()
            cn = EN_CN.get(base)
            if not cn:
                continue
            name = cn
        name = ALIAS.get(name, name)
        if name in DROP_NAMES or '春晚' in name:
            continue
        if any(g in raw for g in DROP_GROUP):
            continue
        canon = key_of(canon_name(name), '')
        slot = merged.setdefault(canon, {'name': name, 'keys': [], 'logo': '', 'raw': raw})
        slot['keys'].append(key)
        if not slot['logo'] and meta.get('logo'):
            slot['logo'] = meta['logo']
        if len(name) > len(slot['name']):
            slot['name'] = name

    rows = []
    for canon, slot in merged.items():
        name = slot['name']
        group = group_of(canon, name, slot['raw'])
        rows.append((priority(canon, group, name), canon, slot, name, group))
    rows.sort(key=lambda r: (r[0], r[3]))

    lines, report, kept = [], [], 0
    for pri, canon, slot, name, group in rows:
        if kept >= TARGET:
            break
        cands = collect(slot['keys'], canon=canon)
        if BAD_URLS:
            cands = [r for r in cands if r['url'] not in BAD_URLS]
        if not cands:
            continue
        # 先按「起播快」分层，再按画质/码率排：同一档里高清仍然在前
        ranked = sorted(cands, key=lambda r: (-quality(r['url'])[0], accept_rank(r['url']),
                                             -quality(r['url'])[1]))
        # 有两条以上测出画质的，就不再拿未测出画质的线路凑数（避免「未知」排到高清前面）
        known = [r for r in ranked if quality(r['url'])[0] > 0]
        if len(known) >= 2:
            ranked = known
        hd = [r for r in ranked if quality(r['url'])[0] >= 720]
        sd = [r for r in ranked if 0 < quality(r['url'])[0] < 720]
        unk = [r for r in ranked if quality(r['url'])[0] == 0]
        picked = hd[:3] + sd[:3]
        if len(picked) < 2:
            picked = picked + unk[:2]
        # 本轮补测出来的 1080 线路（data/cctv_hd.json），只在央视台上用
        for e in EXTRA.get(canon, []):
            u = e['url']
            if u in [x['url'] for x in picked]:
                continue
            if ocr.get(u, {}).get('verdict') in ('dead', 'alien') or u in BAD_URLS:
                continue
            # data/cctv_hd.json 里 verified=1 的线路，连播验收在补线脚本里单独跑过
            if STRICT and not e.get('verified') and accept_pass(u) is False:
                continue
            picked.append({'url': u, 'ok': True, 'src': 'cctv_hd'})
        # 央视最后只留 3 条，这里就不能先截断：截断会把 cctv_hd.json 里排在后面、
        # 但实测更好（比如 1080i50）的线直接扔了。等排序 + 16:9 过滤完再收口。
        if group != '央视':
            picked = picked[:MAX_LINES]
        # 咪咕面板这条线在个别播放器上会被拦（UA/重定向），所以它永远排在最后；
        # 如果一台只剩咪咕一条线，就放宽验收补两条能播的备用线，免得整台打不开。
        migu = [r for r in picked if MIGU in r['url']]
        others = [r for r in picked if MIGU not in r['url']]
        if migu and not others:
            relaxed = [r for r in collect(slot['keys'], strict=False, canon=canon)
                       if MIGU not in r['url'] and r['url'] not in [x['url'] for x in migu]
                       and r['url'] not in BAD_URLS]
            # 这些线都没通过连播验收，按「实测流畅度优先、再按画质」挑，至少别选最差的那条
            relaxed = sorted(relaxed, key=lambda r: (-accept_speed(r['url']), -quality(r['url'])[0]))[:2]
            others = relaxed
        picked = others + migu
        # 央视/卫视/港澳台：至少要能「在电视上选」，不够 2 条就放宽验收补一条备用
        if group in ('央视', '卫视', '港澳', '台湾') and len(picked) < 2:
            have = {r['url'] for r in picked}
            extra = [r for r in collect(slot['keys'], strict=False, canon=canon)
                     if r['url'] not in have and MIGU not in r['url'] and r['url'] not in BAD_URLS]
            extra.sort(key=lambda r: (-accept_speed(r['url']), -quality(r['url'])[0]))
            picked = picked + extra[:2 - len(picked)]
        ci = catchup_ok.get(canon)
        if ci and ci['url'] not in [r['url'] for r in picked]:
            picked = picked[:MAX_LINES - 1] + [probe_by_url.get(ci['url'], {'url': ci['url'], 'src': 'migu'})]
        # 排在最前面的必须是真实分辨率最高的：央视 17 个台要求 1080 全在最前，
        # 同为 1080 时把咪咕那条排后面（个别播放器会因 UA 被拦）
        picked.sort(key=lambda r: (-quality(r['url'])[0],
                                   steady_rank(r['url']),
                                   0 if INTERLACED.get(r['url']) else 1,
                                   1 if MIGU in r['url'] else 0,
                                   accept_rank(r['url']), -quality(r['url'])[1]))
        if group == '央视':
            # 硬要求：1080P + 16:9，17 个台每台 3 条。
            # 720p/576p 的（112.27 那批 4:3 信箱）和实测 cropdetect < 1.6 的一律不要——
            # 电视上有 4:3 的垫底线，用户会以为「高清台其实没高清」，还不如只留真 1080。
            wide = [r for r in picked if ASPECT.get(r['url'], 1.78) >= 1.6]
            top = [r for r in wide if quality(r['url'])[0] >= 1080]
            # 1080 不够 3 条时用 720p 的 16:9 兜底（仍然不碰 4:3）
            rest = [r for r in wide if r not in top]
            picked = top[:3] + rest[:3 - min(3, len(top))]
        else:
            picked = picked[:MAX_LINES]

        def cand_of(u):
            for key in slot['keys']:
                c = next((c for c in pool[key]['cands'] if c[0] == u), None)
                if c:
                    return c
            return None

        tvg = tvg_of(canon, name)
        head = f'#EXTINF:-1 tvg-id="{tvg}" tvg-name="{name}"'
        if slot['logo']:
            head += f' tvg-logo="{logo_url(slot["logo"])}"'
        head += f' group-title="{group}"'
        for idx, r in enumerate(picked):
            u = r['url']
            cand = cand_of(u)
            ua = (cand[2] if cand else None) or EXTRA_UA.get(u) or ua_of(u)
            ref = cand[3] if cand else None
            extra = ''
            if '101.35.240.114' in u:
                extra = f' http-user-agent="{(ci or {}).get("ua") or ua or "AptvPlayer-UA"}"'
            elif ua:
                extra += f' http-user-agent="{ua}"'
            if ref:
                extra += f' http-referrer="{ref}"'
            # 回看模板与直播线路解耦：咪咕回看是绝对地址（另一台服务器），写在这台第一条线路
            # 的属性上就能用，不需要咪咕那条直播线路本身被选中。
            # 旧写法只在「咪咕线路恰好被选中」时才写模板，央视 17 个台因此一条回看都拿不到。
            if ci and idx == 0:
                extra += ' ' + catchup_attr(ci)
            lines.append(head + extra + ',' + name)
            lines.append(u)
        report.append(dict(key=canon, name=name, group=group, lines=len(picked),
                           q=[list(quality(r['url'])) for r in picked], catchup=bool(ci),
                           urls=[r['url'] for r in picked], src_keys=slot['keys']))
        kept += 1

    d = json.load(open(ASSET))
    item = dict(d['items'][0])
    item['name'] = '优选 · 全国频道（2026-12-12 重建）'
    item['urlString'] = 'inline://luma-tv-hd-2026-12-12'
    # 112114 / 51zmt 本机与实验室盒子都连不通（前者域名解析到停放地址，后者 302 到
    # s.102031.xyz 后超时）。
    # epg.aptv.app/xml 已失效（403 + HTML 落地页），liliu.serv00.net 也已移除
    # （2026-12-13：间歇 403 + 335KB 要拉 40 秒级，内容本就是 epg.pw 的数据），
    # 只留两份实测稳的，免得每端每次刷新都白拉一次并报一条 403。
    item['epgURLString'] = ('https://cdn.jsdelivr.net/gh/fanmingming/live@main/e.xml,'
                            'https://epg.pw/xmltv/epg_CN.xml')
    item['inlinePlaylist'] = '\n'.join(lines) + '\n'
    d['items'] = [item]
    json.dump(d, open(ASSET, 'w'), ensure_ascii=False, indent=1)
    json.dump(report, open(os.path.join(BASE, 'select_report.json'), 'w'), ensure_ascii=False)

    print('台', len(report), '线路', len(lines) // 2)
    print('线路数分布', dict(sorted(Counter(r['lines'] for r in report).items())))
    print('分组', dict(Counter(r['group'] for r in report).most_common(16)))
    print('带回看', sum(1 for r in report if r['catchup']))
    print('首条>=720p', sum(1 for r in report if r['q'] and r['q'][0][0] >= 720), '/', len(report))
    print('合并来源台名', sum(1 for r in report if len(r['src_keys']) > 1))
    if not STRICT:
        print('（LUMA_STRICT=0：含未通过连播验收的线路）')