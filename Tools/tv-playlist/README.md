# 电视直播优选包 · 构建与验收管线

产出两样东西：

- `Luma.Android/tv/src/main/assets/luma_tv.json` —— TV 端唯一的内嵌源（单源，`isPreferred=true`）
- `docs/product/tv-live-package-report-2026-12-12.md` —— 验收报告（数字由 `final_doc.py` 回填）
- `docs/product/频道线路矩阵-2026-12-12.md` / `.csv` —— 总表：台号 / 台名 / 分组 / 源数 / 线路数 / 每条分辨率码率帧率 / 排序 / 节目单 / 回看（`python3 matrix.py` 生成）

2026-12-12 那一轮的结果：**330 台 / 489 条线路 / 22 台带显式回看模板**；
清单内 452 条有 3 分钟（或 1 分钟）连播验收记录且全部跑满，另外 37 条是央视 1080 面板线按 45 秒复测。

## 目录

```
tools/tv-playlist/
├── bin/                 两个 Swift 小工具（源码，不提交编译产物）
│   ├── ocr_one.swift     抓到的 .ts → Vision 中文 OCR 文本
│   └── video_size.swift  .ts → 真实分辨率 / 码率
├── data/                2026-12-12 那轮的实测基线（重跑很贵，留着省时间）
│   ├── catchup_ok.json   22 台实测可回看结论（要重扫约 10 分钟）
│   ├── res2.json         814 条线路的真实分辨率（约 15 分钟）
│   ├── accept2.json      主力台 180s / 其余 60s 连播验收（约 50 分钟）
│   ├── accept3.json      失败项低并发复测（约 45 分钟）
│   ├── ocr4.json         845 条线路的 3 帧核台结论
│   ├── ocr_sel.json      入选线路补核（364 条）
│   └── cctv_hd.json      央视 1080 补线（第二轮，含 UA / 实测分辨率 / 核台结论）
├── work/                中间产物目录（默认，已在 .gitignore）
└── *.py                 管线脚本
```

路径规则：`BASE` 默认是本目录下的 `work/`，可用 `LUMA_TV_WORK=/some/dir` 覆盖；仓库根由脚本位置推导，换机器不用改代码。

## 依赖

- `python3`（只用标准库）、`curl`
- `swiftc`：编译两个小工具（macOS 自带）
- `Vendor/ffmpeg/ffmpeg`：连播验收用（仓库里已有）
- **跑验收必须带 `SSL_CERT_FILE`**，见下面「踩过的坑」

```bash
cd tools/tv-playlist
swiftc -O bin/ocr_one.swift   -o bin/ocr_one
swiftc -O bin/video_size.swift -o bin/video_size
```

## 管线

按顺序跑，每步产物都落在 `work/`：

| 步骤 | 命令 | 产物 | 大概耗时 |
|---|---|---|---|
| 1. 拉源 + 归一 | `python3 build_pool.py` | `pool.json`（台名归一后的候选池） | 秒级 |
| 2. 探活 | `python3 probe.py` | `probe.json` | 约 20 分钟 |
| 3. 死站重试 | `python3 retry.py` | `probe.json` 增量 | 约 3 分钟 |
| 4. 核台 | `python3 ocr.py` → `python3 judge.py` | `ocr.json` → `ocr4.json` | 约 20 分钟 |
| 5. 量画质 | `python3 res.py` | `res2.json` | 约 15 分钟 |
| 6. 试回看 | `python3 build_catchup.py` | `catchup_ok.json` | 约 10 分钟 |
| 7. 央视 1080 补线 | `python3 cctv_hd.py` | `data/cctv_hd.json` | 约 20 分钟 |
| 8. 选线 + 写资产 | `python3 pick.py` | `select_report.json` + **覆盖 luma_tv.json** | 秒级 |
| 9. 连播验收 | `SSL_CERT_FILE=/etc/ssl/cert.pem python3 accept2.py main`<br>`SSL_CERT_FILE=/etc/ssl/cert.pem python3 accept2.py rest` | `accept2.json` | 共约 50 分钟 |
| 10. 失败项复测 | `SSL_CERT_FILE=/etc/ssl/cert.pem python3 accept3.py` | `accept3.json` | 约 45 分钟 |
| 11. 补核入选线路 | `python3 ocr_sel.py` | `ocr_sel.json` | 约 10 分钟 |
| 12. 回填报告 | `python3 final_doc.py` | 改 `docs/product/…-report-2026-12-12.md` | 秒级 |

**只想改选线规则**：把 `data/*.json` 和上一次的 `pool.json`、`probe.json` 放进 `work/`，直接跳到第 8 步。

**看节目单覆盖**：`python3 epg_cov2.py <epg1.xml> <epg2.xml>`（要和 App 里那几份 EPG 一样才准）。

## 选线规则（`pick.py`）

1. 归一化台名 → 一台一台清点（央视按台号、卫视按 57 项卫视名表、中英同台映射见 `EN_CN`）
2. 剔除影视点播 / 春晚录像 / 名称信息不足的台（`DROP_NAMES`）
3. 线路过滤：探活通过 + OCR 不是 `dead/alien` + 连播验收通过
   - 低并发复测（`accept3`）要求 `played/(wall-startup) ≥ 0.92`；高并发那轮放宽到 `0.80`（并发会挤占自己的带宽，造成假阴性）
4. 排序：画质优先（≥720p 在前）→ 同画质里起播快的在前 → 码率
5. 每台 `hd[:3] + sd[:3]`；央视/卫视/港澳台不足 2 条时放宽验收补一条备用
6. 咪咕面板那条线**永远排最后**（个别播放器会因 UA 被拦）；回看模板不挂在它身上，而是写成绝对地址挂在**每台第一条线路**的 `#EXTINF` 上（咪咕线画质最低，常被 `top[:3]` 切掉）
7. `LUMA_STRICT=0 python3 pick.py` → 连播没通过的线路也放进来（台数更多、体验更差）

## 踩过的坑

- **`SSL_CERT_FILE`**：这台机器上 `Vendor/ffmpeg/ffmpeg` 的 CA 包是空的，https 线路一律报 `certificate verify failed`，但 `curl`/`openssl` 校验是 `0 (ok)`。不加环境变量会把正常线路误判成死链。`-tls_verify 0` 对 `https://` 的 HLS **不生效**。
- **并发别超过 8**：14 路一起跑时，单条线路会被自己的带宽挤成「60 秒只播 40 秒」。失败项一定要低并发（8 路 / 40 秒）复测再删。
- **咪咕面板**（`101.35.240.114:88/live.php?id=X`）必须带 `User-Agent: AptvPlayer-UA`，不带一律 404 HTML；湖南卫视要 `iPhone`。
- **`38.75.136.137:98`** 能给一大批卫视 1080p，但个别线路会中途卡（有一条 180 秒跑了 220 秒），按验收结果逐条决定，不要整站拉黑也不要整站信任。
- **`cctvplus`、`107.150.60.122`、`74.91.26.218`** 这批是「不看 id 的分发器」：野源 / 购物 / 假 CCTV / 待机画面，`build_pool.py` 里整站拉黑。
- **URL 不通先怀疑 UA**：`112.27.5.218:9901` 只认 `AptvPlayer-UA`，换 `Mozilla/5.0` / `okhttp` / `VLC` 一律不回包（curl 就是 `code=000` 超时），很容易当成死源删掉。`pick.py` 的 `UA_HOST` 会把这些线路的 `http-user-agent` 写进 m3u。
- **面板 id 和台名不是一回事**：`cctv5p` = CCTV5+（不是 CCTV5）、`cctv4k` = CCTV4K、`cctv8k` = CCTV8K。`pick.py` 的 `wrong_channel()` 会把这几条挡在数字频道之外，`cctv5p` 只留给 CCTV5+。
- **名字带 hd 不代表 1080**：`cctv6hd` / `cctv7hd` 在部分面板上实测就是 720；一律以下载分片后的 `naturalSize` 为准。
- **1080 也不代表 16:9**：`112.27.5.218` 那批 576p 和不少省级面板是「1080 帧里装 4:3 画面（左右黑边）」。
  `data/cctv_aspect.json` 记的是每条的 `cropdetect=24:16:0` 实测有效比例，`pick.py` 里央视只放 ≥1.6 的（央视硬规则 1080 + 16:9 + 每台 3 条）。
- **「hls/{台号}/index.m3u8」这类省级中国IPTV 面板最好用**：`122.136.195.178:8085` 编号＝台号（1..17 全 1080、~1Mbps、起播 1.1~1.3s）；
  `112.123.243.37:50085`、`58.54.146.106:85` 走 `tsfile/live/00NN_1.m3u8?key=txiptv`，**编号每家不一样**（0007 可能是电影也可能是国防军事），必须抓帧 OCR 核台后再入库。
- **分发器不要整站拉黑**：`63.141.230.178:82/gslb/zbdq5`、`74.91.26.218`、`107.150.60.122` 这些站有野源路径，但按 id 分发时就是正片；
  App 侧 `TvSourceBlocklist` 已删掉整站规则，构建期也按「逐条核台 + 逐条验收」决定去留。
- **但「核过一次是正片」不等于一直正片**：`zbdq5` / `dsdqpub` 这批分发器会在同一地址上随机切成电视购物
  （2026-12-12 实测：`dsdqpub/cctv13hd` 14:44 还是 CCTV13 新闻，15:20 变成「铁古丹 400-186-9106」）。
  央视里这类地址已整体标 `verdict=alien`（`data/cctv_hd.json` + `dead_sources.py`），
  `pick.py` 用 `BAD_URLS` 在候选池阶段就过滤——只在补线表里标 verdict 是拦不住从 pool 进来的同一条线的。
  另外 `ocr.setdefault()` 会让新结论写不进去（老记录是 match 时），标 alien 必须直接覆盖。
- **1080i50 比 1080p25 顺，但不能拿「卡」换**：判隔行用 `ffprobe` 的 `field_order`（`tt/bb`=隔行，`progressive`=25p），
  不要用 `r_frame_rate`（MBAFF 会写成 `25/1 + tt`）。排首位前先跑 180 秒看 `lag`
  （`data/cctv_steady.json`）：`112.27.5.218` 的 CCTV1 三分钟只播了 133 秒、单次落后 95 秒，这类线不能当首选。- **txiptv 面板不认 playseek**：`58.54.146.106:85` / `112.123.243.37:50085` / `113.90.154.189:9901`
  加上 `&playseek=起-止` 返回的还是同一条直播滑窗清单（`#EXT-X-MEDIA-SEQUENCE` 一直涨、没有 `#EXT-X-ENDLIST`）。
  判「能不能回看」只认两条：**有 `#EXT-X-ENDLIST`** 且总时长≈3600s；只看「有 duration」会把普通点播视频当回看。
- **回看模板要和直播线路解耦**：咪咕回看是绝对地址（另一台服务器），写在第一条线路的 `#EXTINF` 上就能用。
  旧写法只在「咪咕直播线恰好被选中」时才写模板，央视 17 个台因此一条回看都拿不到（咪咕线画质最低，被 `top[:3]` 切掉）。
- **`catchup-user-agent` 单独写**：回看请求的 UA 和直播线路常常不一样（咪咕不带 `AptvPlayer-UA` 直接 HTML 404）。
  写在 `catchup-user-agent` 里只影响回看；写成 `http-user-agent` 会连直播请求一起改掉。
- **`pick.py` 的 `catchup_ok.json` 以 `data/` 为准**：以前读的是 `work/catchup_ok.json`，
  改 `data/` 里的那份不生效（踩过一次）。现在 data 优先、work 兜底。
- **卫视顺序按遥控器习惯排**：`pick.py` 的 `WS_ORDER`（湖南/浙江/江苏/东方/北京…），不要按台名 Unicode 排。
- **静态 m3u8 加 `playseek` 会变成「能回看」的假象**：`txmov2.a.kwimgs.com/.../xxx.m3u8?playseek=…`
  返回 2096 段 / 174 分钟的 ENDLIST 清单（那是个点播视频）。所以 `defaultCatchUpTemplate()` 只对**带 query 的面板地址**
  兜底；探测也只认「回看响应自身是 VOD 形态」，不拿「直播首行 ≠ 回看首行」猜（滑窗片序号每 5 秒就变）。
- **`epg.aptv.app/xml` 已失效**：2026-12-12 实测 403 + HTML 落地页（不是 XML），带浏览器 UA 也一样；
  `cdn.jsdelivr.net` 本机直连被 reset，换 `fastly.jsdelivr.net` 可下；`liliu.serv00.net/epg/cn.xml.gz` 的内容其实是 epg.pw 的数据。
- **线路/台数口径**：当前 `luma_tv.json` 是 **330 台 / 489 条线路**（1 条 202 台、2 条 99 台、3 条 27 台、4 条 2 台）。
  写文档前先 `python3` 数一遍，不要沿用旧快照（历史上出现过 349 / 467 这类过期数字）。
- **蜻蜓FM 不是电视台**：`ls.qingting.fm` 的 HLS 大多只有 aac 音轨（个别带电台直播间画面），
  挂在电视台名下就是黑屏放声音。`pick.py` 的 `AUDIO_HOSTS` 会拦掉。
- **`112.123.243.37` 的编号是错位的**：CCTV10 给的是 `0011`（CCTV11），实测 60 秒只播 20 秒；
  已在 `pick.py` 的 `BAD_HOSTS` 里整台拉黑。
- **点播录像会冒充直播**：湖南卫视曾把 `txmov2.a.kwimgs.com` 的 175 分钟点播片排在 `#1`。
  `pick.py` 现在读 `data/stream_kind.json`，`kind == "vod"` 的候选直接跳过。
- **不是所有 CDN 都吃同一套 UA**：mgtv 的湖南卫视线 `AptvPlayer-UA` / `okhttp` / ffmpeg 默认 UA 全 403，
  只认浏览器 UA；`#EXTINF` 上写 `http-user-agent="Mozilla/5.0"` + `http-referrer` 才通。
