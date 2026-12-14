# TV 端骨架屏与「零位移」加载规范（2026-12 · 严格版）

> 唯一准则：**骨架即终态**。骨架和终态同尺寸、同位置、同行数，数据只在原地淡入，
> 不允许出现「骨架一套结构、内容另一套结构」。整页任何元素的位置都不因数据到达而变化。
> 适用范围：`Luma.Android/tv` 的影院首页、栏目页、电影/剧集详情页。

---

## 1. 一句话结构

```
光泽(shimmer 相位) → 占位块(HeroBar / SkeletonLine / CinemaSkeletonBlock) → 槽位(BlockSlot / skeletonGate)
```

- **光泽**：全局只跑一个无限动画，相位通过 `CompositionLocal`（详情页）或参数（首页）下发。
- **占位块**：只有形状，尺寸由调用方给死（宽/高/圆角），绝不 `wrapContent`。
- **槽位**：负责「什么时候画骨架 / 画内容 / 什么都不画」，是防跳版式的关键。

---

## 2. 三个参数的状态机（详情页）

`BlockSlot(height, ready, hasContent, settled, label, placeholder, content)`

| 参数 | 含义 | 典型判定 |
| --- | --- | --- |
| `ready` | 这一块**现在能不能判真假**（数据源已返回） | `metaLine1.isNotBlank() \|\| primaryScore != null \|\| settled` |
| `hasContent` | 这一块**真的有内容可画** | `metaLine1.isNotBlank() \|\| primaryScore != null` |
| `settled` | **全局终态**：详情 + 外部资料都不再等 | `!loading && tmdbChecked` |

```kotlin
when {
    settled && !hasContent -> Unit              // 空槽：留高度，不塌、不顶下面
    skeletonGate(ready, label) -> placeholder() // 占位 = 终态同构
    hasContent -> FadeUp(label) { content() }   // 180ms 淡入，不做位移
}
```

`skeletonGate(ready, resetKey)`：

1. 首帧 `ready=false` → 先等 150ms 什么都不画（缓存命中时不闪灰块）；
2. 150ms 后仍未 ready → 出骨架；
3. `ready=true` → 立刻收骨架、记 `hadContent=true`；
4. **出过内容就永不回骨架**（换源、重新匹配、刷新不再闪）。

---

## 3. 详情页：严格固定行数（电影 / 剧集共用）

hero 整体 `height(452.dp)`（固定，**不再用 `animateContentSize`**），左栏 600dp + `fillMaxHeight`，末尾 `weight(1f)` 吃掉余量。
下表每一行都是「骨架高度 == 终态高度」，没有例外：

| 区块 | 固定尺寸 | 骨架 = 终态 |
| --- | --- | --- |
| hero 外层 | 452dp（`clipToBounds`） | 不随简介长度变化；底图溢出会被裁掉，不会在下沿漏出一条色带 |
| 底图区域 | 从 x=620dp 起，Crop 铺满 | 左 620dp 深灰蓝渐变（#171A21 → #0A0B0E），图片绝不进入文字区 |
| 封面 | 112×152dp | 空着也是这个框（`surface2` 底 + 描边） |
| 标题槽 | 60dp，`AnimatedContent` | 文字 ↔ TMDB 标题字互切，高度不变 |
| 基础信息槽 | `BlockSlot(110dp)` | 评分牌 70×56 + 两行事实 + 补充行 + 胶囊 |
| ├ 事实条 | 两行 × 30dp（9sp 标题 + 12sp 值） | 每格 4 列，缺字段显示暗「—」，行高不变 |
| ├ 补充行 | 13dp | 资料源 / 榜单 / 标签，空着也占位 |
| ├ 胶囊行 | 高 19dp、最多 4 颗、`clipToBounds` | 多了裁掉，不换行、不撑高 |
| └ 简介 | 5 行 × 18sp = 90dp | 骨架 4 条整行 + 1 条短行带呼吸点；文字 `maxLines=5` |
| 评论 | 34dp（两行 11sp） | 无短评时一行「暂无短评」，高度不变 |
| 剧照墙 | 3 格 × 104×58dp，右下 26/34 | 不够 3 张留空槽（0.06 白 + 0.10 描边），不整块消失 |
| 轮播点 | 与 `wallShots.size` 一对一 | 3 张就 3 点 |
| 竖版海报浮层 | 232×348dp，常驻 | 图没到先在框里跑骨架 |
| 底部按钮行 | 32dp | 卡片自带动作，首帧可点 |
| 底部来源行 | 32dp（top 10） | 不因来源数量增减 |
| 演职员头像 | 56dp / 行高 92dp | `CastSkeleton` ×5，行高相同 |
| 追剧刻度 | 14dp，**常驻** | 无集数时画空齿孔，不塌 |
| 本集卡（右列） | 88dp，5 行：16+21+33+18 | waiting 与终态同一套行，只有占位换文字 |
| 本集卡底部提示 | 16dp | 骨架条与文字同高 |
| 选集面板头 | 单行 | 提示并进标题行（「正在解析集数 · 预估 N 集」） |
| 选集墙 | `weight(1f)` 区域，16:9 格子 | `EpisodeSkeleton` 与 `EpisodeTile` 同形状同圆角 |
| 电影推荐条 | 150×172dp 卡 + 两行字 | `WorkSkeleton` 与 `WorkTile` 同高 |

**不改形态的边界**：右下角「竖版海报 ↔ 3 格剧照墙」是同一块装饰区的素材替换（都由
`heroShots.isEmpty()` 决定），两者都不推动任何文字与按钮；这是唯一允许的「原地换素材」。

---

## 4. 首页 / 栏目页

- **光泽**：`cinemaShimmer()` 在骨架顶层创建 `sweep`，作为参数传给 `CinemaSkeletonBlock` / `SkeletonBox` / `SkeletonRail` / `SkeletonGrid`。
- **首屏**：`loading && home == null && cards.isEmpty()` → 整页 `CinemaMagazineSkeleton(channel)`。
- **结构对齐**：骨架与真实版式同构——
  - 主推按栏目取版式：`Billboard 340 / Marquee 360（主图 330 + 两翼 150×286）/ Picks 300（右栏 296 三条）/ Duo 315（右栏 308 三条）`；
  - 栏目行按频道：剧集七列周历、资讯/体育 76dp 条、短剧 9:16、少儿 4×2。
- **后台补源**：首屏已有内容时不再整页骨架，只在列表尾部挂 `CinemaTrailingSkeleton`。

---

## 5. 写死的尺寸（改版式时同步改这里）

| 尺寸 | 位置 |
| --- | --- |
| hero 452dp（固定 + `clipToBounds`） | `TvCinemaDetail.kt` hero 外层 Box |
| 底图右区起点 620dp / 左侧渐变 #171A21→#0A0B0E | `TvCinemaDetail.kt` hero 背景层 |
| 基础信息槽 110dp / 事实行 30dp / 胶囊行 19dp | `TvCinemaDetail.kt` `BlockSlot` / `HeroFact` |
| 封面 112×152dp / 标题槽 60dp | `TvCinemaDetail.kt` 左栏 |
| 简介 5 行 90dp / 评论 34dp | `TvCinemaDetail.kt` 左栏 |
| 剧照墙 104×58dp ×3（缩略图 156×88） | `TvCinemaDetail.kt` 右下 |
| 竖版浮层 232×348dp | `TvCinemaDetail.kt` hero |
| 左栏面板 600dp / 底部操作区 600dp | `TvCinemaDetail.kt` |
| 左轨 330dp（演职员 5×64）/ 右栏 `weight(1f)` | `TvCinemaDetail.kt` 下方 Row |
| 本集卡 88dp / 追剧刻度 14dp | `TvCinemaDetail.kt` `DetailLeftRail` |
| 演职员头像 56dp / 推荐卡 150×172dp | `TvCinemaDetail.kt` |
| 主推 340 / 360 / 300+296 / 315+308 | `TvCinemaHome.kt` |
| 骨架条 118dp(2:3) / 300dp(16:9) / 76dp / 112dp(9:16) | `TvCinemaShelf.kt` |

**约定**：任何「先骨架后真图」的块，尺寸只能由版式决定，**不能由数据决定**
（封面有没有、标题几行、评分有没有、简介多长）。

---

## 6. 明确的取舍（不是 bug）

1. **简介只给 5 行**：超长一律省略，不做展开、不占遥控器焦点。信息完整度让给「不跳版式」。
2. **基础信息固定 4 列 × 2 行**：缺的字段显示暗「—」，不塌陷、不重排；超过 4 列的内容（第 3 位主演、更多标签）交给「演职员」块。
3. **胶囊最多 4 颗**：集数/连载/更新频率优先，类型补位；溢出裁切。
4. **选集墙骨架只铺 2 行**：区域本身是 `weight(1f)` + 可滚，多出的行在滚动里出现，不属于版式跳变。
5. **推荐条骨架 5 张 vs 真实 N 张**：横向列表，纵向高度由卡片固定，不产生位移。
6. **左轨「同类接档」整块按数据出现**：位于滚动区最底部，出现时上面的内容不动；
   焦点进入才展开海报排（交互态，不是加载态）。
7. **栏目骨架 vs 真实条数**：`lockedBlocks` 首次锁结构；锁定前整页仍可能变一次，属首屏刷新。

---

## 7. 新增一块内容的 checklist

1. 先问：这块**没有数据时要不要占位**？
   - 要 → `BlockSlot(height = 实测高度)`；
   - 不要 → 条件渲染，但必须保证**它上面所有块高度固定**。
2. `ready` 写「数据源是否已返回」，不是「有没有值」。
3. `hasContent` 写「真的能画出东西」。
4. `settled` 用页面统一的那一个，不要自己造。
5. 占位与真实内容**同宽同高同圆角同行数**；文本必须给 `maxLines` + 固定外层高度。
6. 任何「有几条就画几条」的地方，先换成「固定槽位数 + 空槽补位」。