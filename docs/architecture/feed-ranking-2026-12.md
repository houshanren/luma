# 首页信息流推荐口径（2026-12）

| 项 | 内容 |
| --- | --- |
| 版本 | v1.1 |
| 日期 | 2026-12-04 |
| 状态 | 已落地（iPhone / iPad），Mac 复用同一套数据层 |
| 关联文档 | [统一影院设计报告](../design/unified-cinema-design-2026-11.md)、[多模式内容框架](multi-mode-architecture-2026-11.md) |
| 核心结论 | 不靠云端画像，靠「小池试水 + 本机表现」排序：先让每条内容都露一次面，再用完播率、平均观看比例、3 秒内划走把能留住人的顶上去；没露过面的内容固定留探索位，避免强者恒强 |

---

## 1. 目标

首页竖滑流的唯一目标：**在最短时间内找到最吸睛、最愿意看完的那几条**。

对应的三条硬约束：

1. **每次打开不完全一样**——避免每次都是同一批，池子小的源也要换脸；
2. **首屏不能等**——封面/标题先出，正片后台解析，新批次算完再整批替换；
3. **排序要能被真实行为推动**——播完的往上、划走的往下，而不是一次性算死的静态分。

## 2. 三层结构

| 层 | 做什么 | 代码 |
| --- | --- | --- |
| 召回 | 从各源抽候选：每源随机 2 个短剧分类 × 随机页 | `MobileFeedStore.collectCandidates` |
| 排序 | 归一、打分、去重、分段 | `CatalogFeedEngine.rank` |
| 分页 | 一页 12 张，同一部剧一页最多 2 张 | `CatalogFeedEngine.page` |

iPhone / iPad 共用 `LumaMobileKit` 与 `LumaMobileUI`；Mac 已链接 `LumaSourceKit`，接信息流时直接用同一份排序与表现表，不重写规则。

## 3. 召回（B + C + D）

| 手段 | 做法 | 目的 |
| --- | --- | --- |
| B 扩候选池 | 每源随机挑 2 个短剧分类，页码随机 `1...4` | 一次打开能撞见的片子多几倍 |
| C 分层抽样 | 按「源 × 分类 × 新鲜度桶」分桶，每桶随机抽 4 条再交给排序 | 不让某个源或某个分类吃掉全部名额 |
| D 曝光去重 | 曝光表（最多 200 条）命中的条目降权到 **35%** | 刚看过的不再霸屏 |
| 换批 | 上一批前 12 张整组挪到队尾 | 池子小的时候也能保证第一张换人 |

**暖启动**：冷启动先读上一批快照的第一张顶住首屏，正片照常后台解析；新一批算完 `generation += 1`，界面判断当前卡是否还在新批里，不在就落到新的第一张。

**豆瓣预告不挡首屏**：以前 `await` 串行取预告，一次超时 12 秒，整批发布被拖到 30 秒以上；现在先发布这批，预告回来再往已发出的页里补（每 4 张后插 1 条，最多 4 条），中途换批则丢弃旧预告。

## 4. 打分（`CatalogFeedEngine.score`）

基础分 30，0–100 封顶：

| 项 | 分值 |
| --- | --- |
| 多站覆盖 | `(coverage - 1) × 12`，最多 +24 |
| 新鲜度 | 3 天内 +16 / 7 天内 +10 / 30 天内 +5，无日期 0 |
| 续看 | 有下一集 +26 |
| 收藏 | +22（强信号） |
| 点赞 | 每次 +12，单页合计最多 +24 |
| 播完 | 完播率 ≥80% +10，否则 +6 |
| 点开详情 | +8 |
| 曝光 | −4 |
| 划过 | **3 秒内划走或完播率 <10%：−22**；看了一半才走：−8 |
| 竖屏短剧 | +10 |

负反馈优先：同一部剧命中过「不感兴趣」直接丢弃，任何加分都救不回来。

## 5. 本机表现表与流量池系数

对应抖音的「分级流量池」：新内容先进小池，跑赢才放量。

**字段**（`CatalogFeedEngine.Performance`，按剧聚合，键是 `titleKey`）：

| 字段 | 含义 |
| --- | --- |
| `impressions` | 进入过片单的次数 |
| `starts` | 真正开播的次数 |
| `finishes` | 播到这一段结尾的次数 |
| `watchRatioSum` | 每次滑走时记录的观看比例之和 |
| `skips` | 3 秒内划走（不到一成）的次数 |

**系数**：

```
平均观看比例 = watchRatioSum / max(1, starts)
完播率       = finishes / max(1, starts)
系数         = 0.6 + 0.5 × 平均观看比例 + 0.3 × min(1, 完播率)
             = clamp(0.55 ... 1.4)
```

- 样本门槛：`impressions ≥ 5` 且 `starts ≥ 2` 才启用，否则恒为 **1.0**——新内容不会一上来就被判死；
- 系数在最后一步乘在整条分数上，再夹到 0–100；
- 落盘 `luma.feed.performance.v1`，最多保留曝光最多的 400 部。

**共享实现**：`Sources/LumaSourceKit/Catalog/FeedPerformanceStore.swift`。它只管累计与读写，不含平台代码；iPhone / iPad 通过 `MobileFeedStore` 使用，Mac 接信息流时 `FeedPerformanceStore.shared` 直接可用。

### 5.1 探索配额与分桶实验

只有「强者恒强」会把新内容饿死，所以每批固定留探索位，并用分桶验证它有没有用。

**探索位**（`MobileFeedStore.injectExploration`）：

- 前 12 张里固定留 **3 个位置：第 4 / 8 / 11 位**，第一张永远给排序第一名；
- 候选：从前 12 名之外按曝光次数从少到多取（从未露过面的最优先），同曝光再看分数；池子被探完后自然退化成「轮流试水」；
- 抽中的条目从原位置移出后插进探索位，其余顺序不动；
- 一页装不下（候选不足 12 条）时不探索，避免拿半页内容凑数。

**分桶实验**（`FeedExperimentStore`）：

| 桶 | 策略 |
| --- | --- |
| `control` | 只有表现系数，不插探索位 |
| `explore` | 表现系数 + 3 个探索位 |

- 按批次号奇偶轮流上场（`generation % 2`），同一台设备自然会跑出两组样本；
- 两桶各自累计曝光 / 开播 / 完播 / 观看比例，落盘 `luma.feed.experiment.v1`；
- 开播满 **30 次**才算「样本足够」，之前只看不判；
- 不自动切换策略：赢了由人看日志决定，避免小样本把线上排序带偏；
- 调试构建每次换批会打印整表完播率、平均观看比例，以及两桶对比（`MobileFeedStore.logMetrics`）。

## 6. 信号口径

`FeedSignal`（`Sources/LumaDomain/RemoteContract/FeedContract.swift`）：

| 字段 | 说明 |
| --- | --- |
| `kind` | impression / start / finish / like / favorite / skip / notInterested / openDetail |
| `watchedSeconds` | 这一段实际看了多少秒（由播放器 `progress × span` 得出） |
| `clipDuration` | 这一段本身多长；短剧整集、直播拿不到段长时为空，改按「看了几秒」判断 |

- 播放器把段长暴露为 `FeedPlayerPool.span`，界面切换卡片时先记 `recordViewing(观看比例)`，再按需记 `.skip`；
- 播到段尾记 `.finish`，同时携带 `span`；
- 信号表最多留 400 条，表现表单独按剧聚合。

## 7. 分段口径

| 类型 | 从哪开始 | 播多久 |
| --- | --- | --- |
| 竖屏短剧 | 片头后 10 秒 | 整集 |
| 长剧 | 片头后 75 秒 | 60 秒 |
| 预告 / 花絮 | 0 | 60 秒 |

## 8. 多端复用

| 端 | 现状 |
| --- | --- |
| iPhone / iPad | 同一份 `MobileFeedStore` + `CatalogFeedEngine`，系数已生效 |
| Mac | 已链接 `LumaSourceKit`；`CatalogFeedEngine` 与 `FeedPerformanceStore` 直接可用。Mac 目前没有竖滑流界面，接入时只需调用 `FeedPerformanceStore.shared.all` 填进 `CatalogFeedEngine.Context.performance` |
| Android / Windows | 不重写规则，走主机 `/v1/feed` 拿同一口径结果（`FeedRequest` / `FeedPage` 契约） |

## 9. 迭代路线

**已做（v1.1）**
- 真实观看时长与完播率入库；
- 强信号（收藏）权重高于弱信号（点赞）；
- 3 秒内划走重罚；
- 本机表现表 + 流量池系数；
- 暖启动与豆瓣预告解耦；
- 探索配额（前 12 张留 3 个探索位）与 20% 量级的曝光阶梯；
- `control` / `explore` 分桶账本与调试指标看板。

**下一步**
- 两桶样本够了之后定冠军，把胜出的那一套固化为默认；
- 探索比例做自适应：新内容多时提高，池子被探完时回落；
- 首张停留时长单独记一个信号，用于判断「封面 + 标题」本身的吸引力；
- 指标接入主机：把两桶完播率随 `/v1/feed` 回报，跨设备汇总。

## 10. 调参入口

| 想改什么 | 位置 |
| --- | --- |
| 各信号权重、流量池公式 | `CatalogFeedEngine.score` / `Performance.coefficient` |
| 候选数量、分层抽样桶大小 | `MobileFeedStore.collectCandidates` / `stratify(perBucket:)` |
| 曝光降权比例 | `applyExposurePenalty`（当前 0.35） |
| 换批挪走的张数 | `saveLastTop`（当前前 12 张） |
| 探索位数量与位置 | `MobileFeedStore.explorationSlots`（3 / 7 / 10，即第 4 / 8 / 11 位） |
| 探索候选口径 | `injectExploration`（前 12 名之外、按曝光次数从少到多） |
| 实验分桶与落盘 | `controlArm` / `exploreArm`、`FeedExperimentStore`（`luma.feed.experiment.v1`） |
| 一页多少张、同剧几张 | `pageSize`（12）/ `page(perDrama:)`（2） |
| 片头跳过秒数 | `introSkipSeconds`（75）/ `shortIntroSeconds`（10） |
| 表现表上限与落盘键 | `FeedPerformanceStore.limit` / `key` |