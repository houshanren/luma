/* 拾光 Luma · 原型共享数据（真实影视素材版）
   页面需先设置 window.ASSET_BASE（例如 '../assets/photos/'）
   影视素材位于 ../assets/cinema/<id>/ */

(function () {
  const A = window.ASSET_BASE || '../assets/photos/';
  const CIN = (window.CINEMA_BASE || A.replace(/photos\/$/, 'cinema/'));

  /* ---------------- 图库：40 张真实照片 ---------------- */
  const RAW = [
    ['01', ['云海', '雪山', '日出'], '梅里雪山 · 云海日出', '云南省 迪庆州', '2025-10-15 06:42'],
    ['02', ['森林', '晨光'], '林间光束', '浙江省 临安', '2025-10-15 07:18'],
    ['03', ['山谷', '云'], '山谷云层', '四川省 甘孜', '2025-10-14 16:05'],
    ['04', ['湖泊', '小船'], '碧湖泛舟', '新疆 喀纳斯', '2025-10-14 10:31'],
    ['05', ['海边', '日落'], '日落海岸', '福建省 平潭', '2025-10-13 18:12'],
    ['06', ['星空', '银河'], '银河与山脊', '青海省 茶卡', '2025-10-13 23:40'],
    ['07', ['晨雾', '山峦'], '晨雾山峦', '安徽省 黄山', '2025-10-12 05:55'],
    ['08', ['海浪', '海'], '海浪特写', '海南省 万宁', '2025-10-12 09:22'],
    ['09', ['城市', '街道'], '摩天楼群', '香港 中环', '2025-10-11 17:36'],
    ['10', ['城市', '夜景'], '天际线黄昏', '上海市 陆家嘴', '2025-10-11 18:47'],
    ['11', ['湖泊', '倒影'], '高山湖晨雾', '加拿大 班夫', '2025-10-10 06:20'],
    ['12', ['星空', '银河'], '深空银河', '新西兰 特卡波', '2025-10-10 01:12'],
    ['13', ['孤树', '田野'], '旷野孤树', '内蒙古 呼伦贝尔', '2025-10-09 15:40'],
    ['14', ['湖泊', '船'], '湖上木船', '瑞士 布里恩茨', '2025-10-09 11:05'],
    ['15', ['旅行', '海岛'], '爱琴海石阶', '希腊 圣托里尼', '2025-10-08 14:28'],
    ['16', ['人像', '室内'], '窗边人像', '上海市 静安', '2025-10-08 16:12'],
    ['17', ['人像', '微笑'], '红毛衣', '上海市 徐汇', '2025-10-07 15:33'],
    ['18', ['人像', '自然光'], '午后自拍', '杭州市 西湖区', '2025-10-07 14:02'],
    ['19', ['人像', '街拍'], '蓝墙前', '上海市 武康路', '2025-10-06 17:20'],
    ['20', ['人像', '夜景'], '蓝调人像', '上海市 外滩', '2025-10-06 20:15'],
    ['21', ['咖啡', '拉花'], '两杯拿铁', '杭州市 天目里', '2025-10-05 10:08'],
    ['22', ['美食', '餐桌'], '一桌小菜', '成都市 玉林', '2025-10-05 19:24'],
    ['23', ['美食', '披萨'], '刚出炉的披萨', '上海市 安福路', '2025-10-04 12:41'],
    ['24', ['餐厅', '室内'], '黄油色餐厅', '上海市 巨鹿路', '2025-10-04 13:05'],
    ['25', ['猫', '宠物'], '桌上的猫', '家里', '2025-10-03 09:31'],
    ['26', ['猫', '宠物'], '打盹的猫', '家里', '2025-10-03 09:33'],
    ['27', ['狗', '宠物'], '两只小狗', '杭州市 龙井村', '2025-10-02 16:48'],
    ['28', ['狗', '柯基'], '柯基兄弟', '杭州市 龙井村', '2025-10-02 16:51'],
    ['29', ['家', '室内'], '客厅一角', '家里', '2025-10-01 11:10'],
    ['30', ['家', '室内'], '明亮的客厅', '家里', '2025-10-01 11:14'],
    ['31', ['人像', '白T'], '棚拍人像', '工作室', '2025-09-30 14:26'],
    ['32', ['秋', '森林'], '秋日林道', '日本 京都', '2025-09-29 15:02'],
    ['33', ['公路', '雪山'], '通往雪山的路', '西藏 318 国道', '2025-09-28 10:35'],
    ['34', ['城市', '雨夜'], '雨夜街灯', '东京 新宿', '2025-09-27 22:14'],
    ['35', ['城市', '航拍'], '城市俯瞰', '纽约 曼哈顿', '2025-09-26 17:55'],
    ['36', ['相机', '静物'], '新相机', '家里', '2025-09-25 20:03'],
    ['37', ['瀑布', '森林'], '林间瀑布', '浙江省 安吉', '2025-09-24 10:47'],
    ['38', ['森林', '木桥'], '森林木桥', '浙江省 莫干山', '2025-09-23 09:18'],
    ['39', ['山丘', '日落'], '螺旋山丘', '云南省 元阳', '2025-09-22 18:02'],
    ['40', ['峡谷', '公路'], '峡谷公路', '美国 犹他州', '2025-09-21 16:30']
  ];

  const DAYS = ['今天', '昨天', '10月24日 周五', '10月11日 周六', '10月5日 周日', '9月30日 周二', '9月25日 周四'];

  const PHOTOS = RAW.map((r, i) => {
    const [no, tags, title, place, when] = r;
    const isVideo = [5, 15, 22, 34].includes(i);
    return {
      id: i, no,
      src: A + 'grid/' + no + '.jpg',
      full: A + 'grid/' + no + '.jpg',
      tags, title, place, when,
      day: DAYS[Math.floor(i / 6)],
      time: when.split(' ')[1],
      video: isVideo,
      duration: isVideo ? ['0:24', '1:08', '0:42', '3:16'][i % 4] : '',
      fav: [1, 4, 10, 16, 21, 25, 31, 37].includes(i),
      camera: i % 3 === 0 ? 'iPhone 15 Pro' : i % 3 === 1 ? 'Sony A7M4' : 'Fujifilm X100VI',
      lens: i % 3 === 0 ? '主摄 · 24 mm · f/1.78' : i % 3 === 1 ? 'FE 35mm · f/1.8' : '23mm · f/2.0',
      size: (2.4 + ((i * 7) % 40) / 10).toFixed(1) + ' MB',
      res: i % 3 === 0 ? '4032 × 3024' : '6000 × 4000'
    };
  });

  const ALBUMS = [
    { id: 'a1', name: '最近项目', count: 1247, cover: A + 'grid/01.jpg', sub: '自动整理' },
    { id: 'a2', name: '收藏', count: 89, cover: A + 'grid/10.jpg', sub: '手动收藏' },
    { id: 'a3', name: '旅行', count: 342, cover: A + 'grid/15.jpg', sub: '按地点聚合' },
    { id: 'a4', name: '人物', count: 2103, cover: A + 'grid/17.jpg', sub: '人脸识别' },
    { id: 'a5', name: '宠物', count: 268, cover: A + 'grid/26.jpg', sub: '场景识别' },
    { id: 'a6', name: '家庭影集', count: 412, cover: A + 'grid/29.jpg', sub: '共享 · 只读', lock: true }
  ];

  /* ---------------- 影院：12 部真实影视 ---------------- */
  const FILMS = [
    {
      id: 'dune2', src: 'local', title: '沙丘2', en: 'DUNE: PART TWO',
      sub: '电影 · 4K UHD 杜比视界', type: '电影', year: '2024', mins: 166, cert: 'PG-13',
      country: '美国', genres: ['科幻', '冒险', '剧情'], status: '已上映',
      tmdb: 8.2, douban: 8.3, match: 100, rating: 4.5,
      director: '丹尼斯·维伦纽瓦', writers: '乔·斯派茨 / 丹尼斯·维伦纽瓦',
      studio: 'Legendary Pictures', lang: '英语 / 普通话',
      progress: 0.62, dur: 9960, res: '4K',
      path: '/Volumes/Media/Movies/沙丘2 (2024)/Dune.Part.Two.2024.2160p.DV.mkv',
      tags: ['科幻', '冒险', '剧情'], size: '28.4 GB', collection: '沙丘合集',
      syn: '保罗·厄崔迪与契妮和弗雷曼人并肩作战，踏上复仇之路。面对摧毁家族的阴谋者，他必须阻止一场只有他能预见的可怕未来。',
      tech: { res: '3840 × 2160', hdr: 'Dolby Vision', codec: 'HEVC Main10', audio: 'Dolby Atmos 7.1', container: 'MKV', bitrate: '63.8 Mb/s', size: '28.4 GB', fps: '23.976', subs: '内嵌 · 简中 / 繁中 / 英' },
      cast: [
        { name: '提莫西·查拉梅', role: '保罗·厄崔迪', src: CIN + 'dune2/cast-1.jpg' },
        { name: '赞达亚', role: '契妮', src: CIN + 'dune2/cast-2.jpg' },
        { name: '丽贝卡·弗格森', role: '杰西卡夫人', src: CIN + 'dune2/cast-3.jpg' },
        { name: '哈维尔·巴登', role: '斯第尔格', src: CIN + 'dune2/cast-4.jpg' }
      ],
      versions: [
        { file: 'Dune.Part.Two.2024.2160p.DV.mkv', res: '4K DV', size: '28.4 GB', mins: 166, current: true, def: true },
        { file: 'Dune.Part.Two.2024.1080p.BluRay.mkv', res: '1080P', size: '12.1 GB', mins: 166 }
      ],
      similar: ['dune1', 'br2049', 'interstellar']
    },
    {
      id: 'oppenheimer', src: 'local', title: '奥本海默', en: 'OPPENHEIMER',
      sub: '电影 · 4K UHD', type: '电影', year: '2023', mins: 180, cert: 'R',
      country: '美国 / 英国', genres: ['传记', '剧情', '历史'], status: '已上映',
      tmdb: 8.1, douban: 8.8, match: 100, rating: 5,
      director: '克里斯托弗·诺兰', writers: '克里斯托弗·诺兰 / 凯·伯德 / 马丁·舍温',
      studio: 'Syncopy', lang: '英语',
      progress: 0, dur: 10800, res: '4K',
      path: '/Volumes/Media/Movies/奥本海默 (2023)/Oppenheimer.2023.2160p.mkv',
      tags: ['传记', '剧情', '历史'], size: '56.7 GB',
      syn: '一位理论物理学家被推到历史中心：他领导曼哈顿计划造出原子弹，又在余生里承受它带来的道德重量。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: 'DTS-HD MA 5.1', container: 'MKV', bitrate: '82.6 Mb/s', size: '56.7 GB', fps: '23.976', subs: '内嵌 · 简中 / 英' },
      cast: [
        { name: '基里安·墨菲', role: 'J. Robert Oppenheimer', src: CIN + 'oppenheimer/cast-1.jpg' },
        { name: '艾米莉·布朗特', role: 'Kitty Oppenheimer', src: CIN + 'oppenheimer/cast-2.jpg' },
        { name: '马特·达蒙', role: 'Leslie Groves', src: CIN + 'oppenheimer/cast-3.jpg' },
        { name: '小罗伯特·唐尼', role: 'Lewis Strauss', src: CIN + 'oppenheimer/cast-4.jpg' }
      ],
      versions: [
        { file: 'Oppenheimer.2023.2160p.HDR.mkv', res: '4K HDR', size: '56.7 GB', mins: 180, current: true, def: true },
        { file: 'Oppenheimer.2023.1080p.mkv', res: '1080P', size: '18.2 GB', mins: 180 }
      ],
      similar: ['interstellar', 'inception', 'dune2']
    },
    {
      id: 'interstellar', src: 'cloud', title: '星际穿越', en: 'INTERSTELLAR',
      sub: '电影 · 4K UHD', type: '电影', year: '2014', mins: 169, cert: 'PG-13',
      country: '美国 / 英国', genres: ['科幻', '冒险', '剧情'], status: '已上映',
      tmdb: 8.4, douban: 9.4, match: 100, rating: 5,
      director: '克里斯托弗·诺兰', writers: '乔纳森·诺兰 / 克里斯托弗·诺兰',
      studio: 'Syncopy / Lynda Obst Productions', lang: '英语',
      progress: 0.35, dur: 10140, res: '4K', provider: '阿里云盘',
      path: '/影视/Interstellar (2014)/Interstellar.2014.2160p.mkv',
      tags: ['科幻', '冒险', '剧情'], size: '41.3 GB',
      syn: '地球濒临枯竭，一位父亲穿过虫洞寻找新家园。他在星际时间里漂流，而女儿在地球上等了他一生。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: 'DTS-HD MA 5.1', container: 'MKV', bitrate: '48.2 Mb/s', size: '41.3 GB', fps: '23.976', subs: '内嵌 · 简中 / 繁中 / 英' },
      cast: [
        { name: '马修·麦康纳', role: 'Cooper', src: CIN + 'interstellar/cast-1.jpg' },
        { name: '安妮·海瑟薇', role: 'Brand', src: CIN + 'interstellar/cast-2.jpg' },
        { name: '迈克尔·凯恩', role: 'Professor Brand', src: CIN + 'interstellar/cast-3.jpg' },
        { name: '杰西卡·查斯坦', role: 'Murph', src: CIN + 'interstellar/cast-4.jpg' }
      ],
      similar: ['dune2', 'br2049', 'inception']
    },
    {
      id: 'inception', src: 'catalog', title: '盗梦空间', en: 'INCEPTION',
      sub: '电影 · 1080P', type: '电影', year: '2010', mins: 148, cert: 'PG-13',
      country: '美国 / 英国', genres: ['科幻', '悬疑', '动作'], status: '已上映',
      tmdb: 8.4, douban: 9.4, match: 99, rating: 4.5,
      director: '克里斯托弗·诺兰', writers: '克里斯托弗·诺兰',
      studio: 'Warner Bros. / Legendary', lang: '英语 / 日语',
      progress: 0, dur: 8880, res: '1080P', site: '影视资源站 A',
      path: '/resource/inception-2010',
      tags: ['科幻', '悬疑', '动作'], size: '12.8 GB',
      syn: '一群造梦者潜入他人的梦境窃取秘密，这一次他们要做的不是偷，而是在目标脑中种下一个念头。',
      tech: { res: '1920 × 1080', hdr: 'SDR', codec: 'H.264 High', audio: 'DTS-HD MA 5.1', container: 'MKV', bitrate: '24.6 Mb/s', size: '12.8 GB', fps: '23.976', subs: '内嵌 · 简中 / 英' },
      cast: [
        { name: '莱昂纳多·迪卡普里奥', role: 'Cobb', src: CIN + 'inception/cast-1.jpg' },
        { name: '约瑟夫·高登-莱维特', role: 'Arthur', src: CIN + 'inception/cast-2.jpg' },
        { name: '渡边谦', role: 'Saito', src: CIN + 'inception/cast-3.jpg' },
        { name: '汤姆·哈迪', role: 'Eames', src: CIN + 'inception/cast-4.jpg' }
      ],
      similar: ['interstellar', 'br2049', 'oppenheimer']
    },
    {
      id: 'br2049', src: 'catalog', title: '银翼杀手 2049', en: 'BLADE RUNNER 2049',
      sub: '电影 · 4K HDR', type: '电影', year: '2017', mins: 164, cert: 'R',
      country: '美国 / 英国 / 加拿大', genres: ['科幻', '悬疑', '剧情'], status: '已上映',
      tmdb: 7.6, douban: 8.3, match: 98, rating: 4,
      director: '丹尼斯·维伦纽瓦', writers: '汉普顿·范彻 / 迈克尔·格林',
      studio: 'Alcon Entertainment', lang: '英语',
      progress: 0.12, dur: 9840, res: '4K', site: '影视资源站 B',
      path: '/resource/blade-runner-2049',
      tags: ['科幻', '悬疑', '剧情'], size: '32.6 GB',
      syn: '新一代银翼杀手 K 在追查旧型号复制人时，发现了一个足以改变人类与复制人命运的秘密。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: 'Dolby Atmos 7.1', container: 'MKV', bitrate: '39.4 Mb/s', size: '32.6 GB', fps: '23.976', subs: '内嵌 · 简中 / 英' },
      cast: [
        { name: '瑞恩·高斯林', role: 'K', src: CIN + 'br2049/cast-1.jpg' },
        { name: '哈里森·福特', role: 'Rick Deckard', src: CIN + 'br2049/cast-2.jpg' },
        { name: '安娜·德·阿玛斯', role: 'Joi', src: CIN + 'br2049/cast-3.jpg' },
        { name: '戴夫·巴蒂斯塔', role: 'Sapper Morton', src: CIN + 'br2049/cast-4.jpg' }
      ],
      similar: ['dune2', 'dune1', 'interstellar']
    },
    {
      id: 'dune1', src: 'netcinema', title: '沙丘', en: 'DUNE',
      sub: '电影 · 4K HDR', type: '电影', year: '2021', mins: 155, cert: 'PG-13',
      country: '美国', genres: ['科幻', '冒险', '剧情'], status: '已上映',
      tmdb: 7.8, douban: 7.7, match: 100, rating: 4.5,
      director: '丹尼斯·维伦纽瓦', writers: '乔·斯派茨 / 丹尼斯·维伦纽瓦',
      studio: 'Legendary Pictures', lang: '英语 / 普通话',
      progress: 1, dur: 9300, res: '4K', server: '客厅 Emby · 4K',
      path: '/Movies/Dune (2021)/Dune.2021.2160p.mkv',
      tags: ['科幻', '冒险', '剧情'], size: '24.9 GB', collection: '沙丘合集',
      syn: '厄崔迪家族受命接管沙漠星球厄拉科斯，少年保罗在香料、政治与预言之间，第一次看见自己的命运。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: 'DTS-HD MA 5.1', container: 'MKV', bitrate: '31.2 Mb/s', size: '24.9 GB', fps: '23.976', subs: '内嵌 · 简中 / 英' },
      cast: [
        { name: '提莫西·查拉梅', role: '保罗·厄崔迪', src: CIN + 'dune1/cast-1.jpg' },
        { name: '丽贝卡·弗格森', role: '杰西卡夫人', src: CIN + 'dune1/cast-2.jpg' },
        { name: '奥斯卡·伊萨克', role: '雷托公爵', src: CIN + 'dune1/cast-3.jpg' },
        { name: '杰森·莫玛', role: '邓肯·艾达荷', src: CIN + 'dune1/cast-4.jpg' }
      ],
      similar: ['dune2', 'br2049', 'interstellar']
    },
    {
      id: 'blossoms', src: 'local', title: '繁花', en: 'BLOSSOMS SHANGHAI',
      sub: '第 12 集 · 霓虹', type: '剧集', year: '2023', eps: 30, mins: 45, cert: 'TV-14',
      country: '中国大陆', genres: ['剧情', '都市', '年代'], status: '已完结',
      tmdb: 8.0, douban: 8.7, match: 99, rating: 5,
      director: '王家卫', writers: '秦雯', studio: '腾讯视频 / 上影集团', lang: '普通话 / 沪语',
      progress: 0.62, dur: 2760, res: '4K',
      path: '/Volumes/Media/TV/繁花 (2023)/S01E12.mkv',
      tags: ['剧情', '都市', '年代'], size: '8.2 GB', seasonCount: 1,
      syn: '九十年代的上海，阿宝在黄河路的饭局与生意场之间起落。霓虹亮起时，每个人都以为自己看懂了这座城。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: '国语 5.1', container: 'MKV', bitrate: '18.6 Mb/s', size: '8.2 GB', fps: '25', subs: '内嵌 · 简中' },
      cast: [
        { name: '胡歌', role: '阿宝', src: CIN + 'blossoms/cast-1.jpg' },
        { name: '马伊琍', role: '玲子', src: CIN + 'blossoms/cast-2.jpg' },
        { name: '唐嫣', role: '汪小姐', src: CIN + 'blossoms/cast-3.jpg' },
        { name: '辛芷蕾', role: '李李', src: CIN + 'blossoms/cast-4.jpg' }
      ],
      seasons: [{
        n: 1, label: '第一季', eps: [
          { no: 1, title: '上海', still: 1, mins: 45, syn: '阿宝回到上海，黄河路的灯第一次为他亮起。', air: '2023-12-27' },
          { no: 2, title: '阿宝', still: 2, mins: 46, syn: '一笔生意让阿宝认识了玲子，也认识了这座城的规矩。', air: '2023-12-27' },
          { no: 3, title: '玲子', still: 3, mins: 45, syn: '夜东京开张，玲子把账本和心事一起收进抽屉。', air: '2023-12-28' },
          { no: 4, title: '汪小姐', still: 4, mins: 46, syn: '汪小姐在至真园第一次独自撑起一桌客人。', air: '2023-12-28' },
          { no: 5, title: '至真园', still: 1, mins: 45, syn: '李李出现，黄河路的平衡开始倾斜。', air: '2023-12-29' },
          { no: 6, title: '黄河路', still: 2, mins: 46, syn: '一桌饭局，半座上海的人情世故。', air: '2023-12-29' }
        ]
      }],
      similar: ['threebody', 'longseason', 'nirvana']
    },
    {
      id: 'threebody', src: 'cloud', title: '三体', en: 'THREE-BODY',
      sub: '第 8 集 · 宇宙闪烁', type: '剧集', year: '2023', eps: 30, mins: 45, cert: 'TV-14',
      country: '中国大陆', genres: ['科幻', '悬疑', '剧情'], status: '已完结',
      tmdb: 8.0, douban: 8.7, match: 100, rating: 5,
      director: '杨磊', writers: '田良良', studio: '腾讯视频 / 三体宇宙', lang: '普通话',
      progress: 0.46, dur: 2700, res: '4K', provider: '百度网盘',
      path: '/影视/三体 (2023)/S01E08.mkv',
      tags: ['科幻', '悬疑', '剧情'], size: '9.6 GB', seasonCount: 1,
      syn: '纳米科学家汪淼眼前出现倒计时，一款名为《三体》的游戏把他带向一个跨越四百年的问题：人类要不要回答？',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: '国语 5.1', container: 'MKV', bitrate: '21.4 Mb/s', size: '9.6 GB', fps: '25', subs: '内嵌 · 简中 / 英' },
      cast: [
        { name: '张鲁一', role: '汪淼', src: CIN + 'threebody/cast-1.jpg' },
        { name: '于和伟', role: '史强', src: CIN + 'threebody/cast-2.jpg' },
        { name: '陈瑾', role: '叶文洁', src: CIN + 'threebody/cast-3.jpg' },
        { name: '王子文', role: '青年叶文洁', src: CIN + 'threebody/cast-4.jpg' }
      ],
      seasons: [{
        n: 1, label: '第一季', eps: [
          { no: 1, title: '科学边界', still: 1, mins: 45, syn: '一场科学家聚会，把汪淼推向一个不愿被命名的组织。', air: '2023-01-15' },
          { no: 2, title: '射手与农场主', still: 2, mins: 45, syn: '两个假说，解释了物理学为什么突然失效。', air: '2023-01-15' },
          { no: 3, title: '三体游戏', still: 3, mins: 46, syn: '汪淼戴上 V 装具，第一次进入那个乱纪元的文明。', air: '2023-01-16' },
          { no: 4, title: '红岸基地', still: 4, mins: 45, syn: '雷达峰上，叶文洁按下了改变人类命运的那一次发射。', air: '2023-01-17' },
          { no: 5, title: '宇宙闪烁', still: 1, mins: 46, syn: '整个宇宙为汪淼闪烁，倒计时不再只属于他一个人。', air: '2023-01-18' },
          { no: 6, title: '三体世界', still: 2, mins: 45, syn: '三颗太阳的真相第一次被完整说出。', air: '2023-01-19' }
        ]
      }],
      similar: ['blossoms', 'dune2', 'longseason']
    },
    {
      id: 'longseason', src: 'cloud', title: '漫长的季节', en: 'THE LONG SEASON',
      sub: '第 10 集 · 向前看', type: '剧集', year: '2023', eps: 12, mins: 45, cert: 'TV-MA',
      country: '中国大陆', genres: ['悬疑', '剧情', '家庭'], status: '已完结',
      tmdb: 8.3, douban: 9.4, match: 100, rating: 5,
      director: '辛爽', writers: '于小千 / 潘依然 / 陈骥', studio: '腾讯视频 / 哪里哪里', lang: '普通话 / 东北话',
      progress: 0.8, dur: 2700, res: '4K', provider: 'WebDAV',
      path: '/WebDAV/TV/漫长的季节/S01E10.mkv',
      tags: ['悬疑', '剧情', '家庭'], size: '7.4 GB', seasonCount: 1,
      syn: '桦林的一桩旧案，把三个老人和一段漫长的秋天重新连在一起。火车往前开，人却总想回头看一眼。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: '国语 5.1', container: 'MKV', bitrate: '19.8 Mb/s', size: '7.4 GB', fps: '25', subs: '内嵌 · 简中' },
      cast: [
        { name: '范伟', role: '王响', src: CIN + 'longseason/cast-1.jpg' },
        { name: '秦昊', role: '龚彪', src: CIN + 'longseason/cast-2.jpg' },
        { name: '陈明昊', role: '马德胜', src: CIN + 'longseason/cast-3.jpg' },
        { name: '李庚希', role: '沈墨', src: CIN + 'longseason/cast-4.jpg' }
      ],
      seasons: [{
        n: 1, label: '第一季', eps: [
          { no: 1, title: '桦林', still: 1, mins: 45, syn: '1997 年的桦林，火车司机王响捡到一个孩子。', air: '2023-04-22' },
          { no: 2, title: '碎尸', still: 2, mins: 46, syn: '一袋碎尸出现在玉米地，秋天从此变得很长。', air: '2023-04-22' },
          { no: 3, title: '王响', still: 3, mins: 45, syn: '王响想立功，也想让儿子看得起自己。', air: '2023-04-23' },
          { no: 4, title: '龚彪', still: 4, mins: 45, syn: '龚彪开着出租车，把旧案和旧情一起拉回桦林。', air: '2023-04-24' },
          { no: 5, title: '马德胜', still: 1, mins: 46, syn: '老警察马德胜一直没有走出那个案子。', air: '2023-04-25' },
          { no: 6, title: '沈墨', still: 2, mins: 45, syn: '沈墨的名字第一次出现在案卷里。', air: '2023-04-26' }
        ]
      }],
      similar: ['badkids', 'blossoms', 'knockout']
    },
    {
      id: 'nirvana', src: 'catalog', title: '琅琊榜', en: 'NIRVANA IN FIRE',
      sub: '第 8 集 · 靖王', type: '剧集', year: '2015', eps: 54, mins: 45, cert: 'TV-14',
      country: '中国大陆', genres: ['古装', '权谋', '剧情'], status: '已完结',
      tmdb: 8.6, douban: 9.4, match: 99, rating: 5,
      director: '孔笙 / 李雪', writers: '海宴', studio: '山东影视 / 正午阳光', lang: '普通话',
      progress: 0.2, dur: 2700, res: '1080P', site: '影视资源站 A',
      path: '/resource/nirvana-in-fire',
      tags: ['古装', '权谋', '剧情'], size: '5.8 GB', seasonCount: 1,
      syn: '江左梅郎重回金陵，以病弱之身搅动朝局。他不要权，只要一个迟到了十二年的清白。',
      tech: { res: '1920 × 1080', hdr: 'SDR', codec: 'H.264 High', audio: '国语 5.1', container: 'MKV', bitrate: '12.4 Mb/s', size: '5.8 GB', fps: '25', subs: '内嵌 · 简中' },
      cast: [
        { name: '胡歌', role: '梅长苏', src: CIN + 'nirvana/cast-1.jpg' },
        { name: '刘涛', role: '霓凰郡主', src: CIN + 'nirvana/cast-2.jpg' },
        { name: '王凯', role: '靖王', src: CIN + 'nirvana/cast-3.jpg' },
        { name: '黄维德', role: '誉王', src: CIN + 'nirvana/cast-4.jpg' }
      ],
      seasons: [{
        n: 1, label: '第一季', eps: [
          { no: 1, title: '江左梅郎', still: 1, mins: 45, syn: '琅琊榜首，江左梅郎。他回来了。', air: '2015-09-19' },
          { no: 2, title: '琅琊榜首', still: 2, mins: 45, syn: '金陵城中，所有人都在猜他为何而来。', air: '2015-09-19' },
          { no: 3, title: '靖王', still: 3, mins: 46, syn: '靖王萧景琰第一次走进苏宅。', air: '2015-09-20' },
          { no: 4, title: '霓凰', still: 4, mins: 45, syn: '霓凰郡主认出了那双眼睛。', air: '2015-09-21' },
          { no: 5, title: '谢玉', still: 1, mins: 45, syn: '宁国侯府的门，第一次被推开。', air: '2015-09-22' },
          { no: 6, title: '苏宅', still: 2, mins: 46, syn: '一盘棋，从苏宅摆到东宫。', air: '2015-09-23' }
        ]
      }],
      similar: ['knockout', 'blossoms', 'threebody']
    },
    {
      id: 'badkids', src: 'netcinema', title: '隐秘的角落', en: 'THE BAD KIDS',
      sub: '第 6 集 · 普普', type: '剧集', year: '2020', eps: 12, mins: 45, cert: 'TV-MA',
      country: '中国大陆', genres: ['悬疑', '犯罪', '剧情'], status: '已完结',
      tmdb: 8.1, douban: 8.8, match: 99, rating: 4.5,
      director: '辛爽', writers: '乔·卡卡西 / 胡坤 / 潘依然', studio: '爱奇艺 / 万年影业', lang: '普通话',
      progress: 0.35, dur: 2700, res: '4K', server: '客厅 Emby · 4K',
      path: '/TV/The Bad Kids (2020)/S01E06.mkv',
      tags: ['悬疑', '犯罪', '剧情'], size: '6.8 GB', seasonCount: 1,
      syn: '三个孩子在景区无意中拍下一场谋杀。他们以为手里握着真相，其实握住的是一把刀。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: '国语 5.1', container: 'MKV', bitrate: '16.2 Mb/s', size: '6.8 GB', fps: '25', subs: '内嵌 · 简中' },
      cast: [
        { name: '荣梓杉', role: '朱朝阳', src: CIN + 'badkids/cast-1.jpg' },
        { name: '王景春', role: '陈冠声', src: CIN + 'badkids/cast-2.jpg' },
        { name: '史彭元', role: '严良', src: CIN + 'badkids/cast-3.jpg' },
        { name: '秦昊', role: '张东升', src: CIN + 'badkids/cast-4.jpg' }
      ],
      seasons: [{
        n: 1, label: '第一季', eps: [
          { no: 1, title: '暑假', still: 1, mins: 45, syn: '暑假开始，三个孩子决定去爬山。', air: '2020-06-16' },
          { no: 2, title: '张东升', still: 2, mins: 45, syn: '少年宫的老师，把岳父母推下了山。', air: '2020-06-16' },
          { no: 3, title: '三个孩子', still: 3, mins: 46, syn: '相机里的视频，成了他们共同的秘密。', air: '2020-06-17' },
          { no: 4, title: '少年宫', still: 4, mins: 45, syn: '朱朝阳在少年宫再次遇见张东升。', air: '2020-06-18' },
          { no: 5, title: '朱朝阳', still: 1, mins: 45, syn: '好孩子开始学会说谎。', air: '2020-06-19' },
          { no: 6, title: '普普', still: 2, mins: 46, syn: '普普想救弟弟，代价比想象中大。', air: '2020-06-20' }
        ]
      }],
      similar: ['longseason', 'knockout', 'blossoms']
    },
    {
      id: 'knockout', src: 'netcinema', title: '狂飙', en: 'THE KNOCKOUT',
      sub: '第 5 集 · 旧厂街', type: '剧集', year: '2023', eps: 39, mins: 45, cert: 'TV-14',
      country: '中国大陆', genres: ['犯罪', '剧情'], status: '已完结',
      tmdb: 8.0, douban: 8.5, match: 98, rating: 4.5,
      director: '徐纪周', writers: '朱俊懿 / 徐纪周', studio: '爱奇艺 / 留白影视', lang: '普通话',
      progress: 0.12, dur: 2700, res: '4K', server: '客厅 Emby · 4K',
      path: '/TV/The Knockout (2023)/S01E05.mkv',
      tags: ['犯罪', '剧情'], size: '8.8 GB', seasonCount: 1,
      syn: '京海二十年，一个刑警和一个鱼贩在旧厂街擦肩而过。后来他们都变了，只有那座城还记得最初的样子。',
      tech: { res: '3840 × 2160', hdr: 'HDR10', codec: 'HEVC Main10', audio: '国语 5.1', container: 'MKV', bitrate: '20.1 Mb/s', size: '8.8 GB', fps: '25', subs: '内嵌 · 简中' },
      cast: [
        { name: '张译', role: '安欣', src: CIN + 'knockout/cast-1.jpg' },
        { name: '张颂文', role: '高启强', src: CIN + 'knockout/cast-2.jpg' },
        { name: '李一桐', role: '孟钰', src: CIN + 'knockout/cast-3.jpg' },
        { name: '张志坚', role: '孟德海', src: CIN + 'knockout/cast-4.jpg' }
      ],
      seasons: [{
        n: 1, label: '第一季', eps: [
          { no: 1, title: '京海', still: 1, mins: 45, syn: '2000 年的京海，旧厂街还是原来的样子。', air: '2023-01-14' },
          { no: 2, title: '安欣', still: 2, mins: 45, syn: '年轻刑警安欣第一次见到高启强。', air: '2023-01-14' },
          { no: 3, title: '高启强', still: 3, mins: 46, syn: '鱼档老板想守住摊位，也想守住弟弟。', air: '2023-01-15' },
          { no: 4, title: '鱼档', still: 4, mins: 45, syn: '一杆秤、一把刀，旧厂街的秩序开始松动。', air: '2023-01-16' },
          { no: 5, title: '旧厂街', still: 1, mins: 45, syn: '安欣和高启强在同一个路口走向不同方向。', air: '2023-01-17' },
          { no: 6, title: '莽村', still: 2, mins: 46, syn: '莽村的项目，把所有人重新拉回牌桌。', air: '2023-01-18' }
        ]
      }],
      similar: ['badkids', 'longseason', 'nirvana']
    }
  ].map(f => {
    f.posterUrl = CIN + f.id + '/poster.jpg';
    f.stillUrl = CIN + f.id + '/backdrop.jpg';
    f.castNames = (f.cast || []).map(c => ({ name: c.name, role: c.role, src: c.src }));
    (f.seasons || []).forEach(s => {
      s.eps = s.eps.map(e => Object.assign({}, e, {
        thumb: CIN + f.id + '/stills/' + ((e.still - 1) % 4 + 1) + '.jpg'
      }));
    });
    return f;
  });

  const byId = id => FILMS.find(f => f.id === id);

  /* ---------------- 直播与节目单 ---------------- */
  const CHANNELS = [
    { num: 1, group: '央视频道', name: 'CCTV-1 综合', mono: 'CCTV 1', tint: '#b8382f', now: '新闻联播', next: '焦点访谈 19:38', prog: 0.42, dur: 1800, quality: '1080P', catchup: true, catchupDays: 7 },
    { num: 2, group: '央视频道', name: 'CCTV-2 财经', mono: 'CCTV 2', tint: '#2b6b9e', now: '经济半小时', next: '央视财经评论 20:30', prog: 0.18, dur: 2400, quality: '1080P', catchup: true, catchupDays: 3 },
    { num: 3, group: '央视频道', name: 'CCTV-5 体育', mono: 'CCTV 5', tint: '#1c7350', now: '英超联赛 · 第 14 轮', next: '体育世界 22:30', prog: 0.67, dur: 7200, quality: '4K', catchup: true, catchupDays: 7 },
    { num: 4, group: '央视频道', name: 'CCTV-6 电影', mono: 'CCTV 6', tint: '#8a5718', now: '佳片有约 · 沙丘', next: '电影快讯 21:40', prog: 0.55, dur: 5400, quality: '1080P', catchup: true, catchupDays: 3 },
    { num: 5, group: '卫视频道', name: '东方卫视', mono: '东方', tint: '#6f3a8c', now: '极限挑战', next: '东方新闻 21:30', prog: 0.72, dur: 3600, quality: '1080P', catchup: true, catchupDays: 3 },
    { num: 6, group: '卫视频道', name: '湖南卫视', mono: '湖南', tint: '#b03f36', now: '快乐大本营', next: '天天向上 21:20', prog: 0.33, dur: 4200, quality: '1080P', catchup: false, catchupDays: 0 },
    { num: 7, group: '卫视频道', name: '浙江卫视', mono: '浙江', tint: '#2c6b9e', now: '中国好声音', next: '奔跑吧 22:00', prog: 0.48, dur: 3900, quality: '1080P', catchup: true, catchupDays: 3 },
    { num: 8, group: '卫视频道', name: '江苏卫视', mono: '江苏', tint: '#2b7549', now: '非诚勿扰', next: '一站到底 21:10', prog: 0.61, dur: 3300, quality: '1080P', catchup: true, catchupDays: 3 },
    { num: 9, group: '地方频道', name: '上海新闻综合', mono: '上海', tint: '#3a5680', now: '新闻报道', next: '夜线约见 21:00', prog: 0.25, dur: 1800, quality: '1080P', catchup: true, catchupDays: 3 },
    { num: 10, group: '地方频道', name: '北京纪实', mono: '北京', tint: '#5f4478', now: '这里是北京', next: '纪实天下 21:30', prog: 0.4, dur: 2700, quality: '4K', catchup: false, catchupDays: 0 }
  ];

  const GUIDE = CHANNELS.map((c, i) => ({
    ch: c.name, num: c.num, tint: c.tint,
    programs: [
      { t: '18:00', title: '傍晚新闻', dur: 30, state: 'past', catchup: c.catchup },
      { t: '18:30', title: i % 2 ? '城市纪实' : '美食地图', dur: 30, state: 'past', catchup: c.catchup },
      { t: '19:00', title: c.now, dur: Math.round(c.dur / 60), state: 'live', catchup: c.catchup },
      { t: '20:00', title: c.next.replace(/ \d{2}:\d{2}$/, ''), dur: 45, state: 'future', catchup: c.catchup },
      { t: '21:00', title: i % 3 === 0 ? '今日关注' : '晚间剧场', dur: 45, state: 'future', catchup: c.catchup },
      { t: '22:00', title: '夜航精选', dur: 60, state: 'future', catchup: c.catchup }
    ]
  }));

  const TONIGHT = {
    date: '11 月 30 日 · 周日',
    picks: [
      { time: '19:35', channel: 'CCTV-5 体育', title: '英超联赛 · 第 14 轮', reason: '关注球队 · 4 台同播', type: '赛事', live: true },
      { time: '20:00', channel: 'CCTV-1 综合', title: '焦点访谈', reason: '黄金时段 · 全国联播', type: '新闻' },
      { time: '21:10', channel: '东方卫视', title: '极限挑战', reason: '首播 · 你追的综艺', type: '综艺' }
    ],
    sports: [
      { time: '19:35', title: '英超 · 第 14 轮', teams: '阿森纳 vs 曼联', channel: 'CCTV-5 体育', state: 'live', follow: true },
      { time: '21:00', title: 'CBA · 常规赛', teams: '上海 vs 广东', channel: 'CCTV-5 体育', state: 'next' },
      { time: '23:30', title: '西甲 · 第 15 轮', teams: '皇马 vs 塞维利亚', channel: 'CCTV-5 体育', state: 'future' }
    ],
    prime: [
      { time: '19:30', title: '新闻联播', channel: 'CCTV-1 综合', type: '新闻', reason: ['全国联播', '黄金时段'] },
      { time: '20:00', title: '焦点访谈', channel: 'CCTV-1 综合', type: '新闻', reason: ['全国联播', '20:00 档'] },
      { time: '20:30', title: '繁花 · 第 12 集', channel: '东方卫视', type: '剧集', reason: ['首播', '你追的剧'] },
      { time: '21:10', title: '极限挑战', channel: '东方卫视', type: '综艺', reason: ['首播', '4 台同播'] },
      { time: '21:30', title: '这里是北京', channel: '北京纪实', type: '纪实', reason: ['人物记录', '4K'] }
    ],
    variety: [
      { title: '快乐大本营', channel: '湖南卫视', time: '20:20' },
      { title: '中国好声音', channel: '浙江卫视', time: '21:00' },
      { title: '非诚勿扰', channel: '江苏卫视', time: '21:10' }
    ],
    docs: [
      { title: '这里是北京', channel: '北京纪实', time: '21:30' },
      { title: '纪实天下', channel: '北京纪实', time: '22:00' }
    ],
    recordings: [
      { title: '英超 · 第 14 轮', channel: 'CCTV-5 体育', state: '录制中', progress: 0.42 },
      { title: '繁花 · 第 12 集', channel: '东方卫视', state: '等待中', at: '20:30' }
    ]
  };

  const NIGHT = { enabled: false, start: '22:30', brightness: 0.34, warmth: 0.72, sleep: 60 };

  const SOURCES = [
    { id: 's1', name: '家庭 IPTV', type: 'M3U', url: 'http://192.168.1.8:5140/playlist.m3u', epg: 'http://epg.local/e.xml', ch: 42, status: 'ok' },
    { id: 's2', name: '备用直播源', type: 'M3U8', url: 'https://iptv.example.com/live.m3u8', epg: '—', ch: 36, status: 'warn' },
    { id: 's3', name: '运营商组播', type: 'UDPXY', url: 'http://192.168.1.1:4022/udp/239.1.1.1:8000', epg: '—', ch: 8, status: 'ok' }
  ];

  const CHIPS = ['云海', '城市夜景', '人像', '猫', '咖啡', '海边', '公路', '秋天'];

  window.LumaData = { ASSET: A, CINEMA: CIN, PHOTOS, ALBUMS, FILMS, CHANNELS, GUIDE, TONIGHT, NIGHT, SOURCES, CHIPS, DAYS, byId };
})();