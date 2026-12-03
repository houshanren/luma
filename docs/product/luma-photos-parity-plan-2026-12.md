# 与系统「照片」的功能 / 展示差距与实施计划（2026-12）

> 口径：官方能力来自 [photos-app 反编译记录](../reference/photos-app/README.md)（类名与方法名级证据）；Luma 现状来自源码检索与文件行号。标「疑似」的是我没在源码里确认到底的项。
>
> 本文只谈功能与展示，性能另见 [10-borrow-list](../reference/photos-app/10-borrow-list.md)。

## 0. 先摆正位置

Luma 在**内容广度**上已经超过「照片」：网盘 / 网络存储 / 自带资源站 / 影院 / IPTV / 多端 / AI 助手 / 星图，这些官方都没有。所以这份文档不做"全面对标"，只挑**官方做得好、且用户会明显感知到缺失**的部分。

先列出我们**不缺**的（避免重复造）：

| 能力 | Luma 现状 |
|---|---|
| 年 / 月 / 日总览 | `YearOverviewView`、`MonthOverviewView`（拼贴 + 日权重布局） |
| 四种网格 / 缩放 / 堆叠 | `SquarePhotoGrid` / `JustifiedPhotoGrid` / `MasonryPhotoGrid` / 列表 |
| 查看器 / 胶片条 / 信息面板 | `PhotoViewer`、`FilmstripView`、`InfoPanelView`（文件/时间/相机/位置/标签/关键词/相簿） |
| 编辑（曲线 / HSL / 蒙版 / 修复 / 镜头 / LUT / 海报） | `PhotoEditorModels` 的 13 组调整项，比官方桌面端的二级面板更集中 |
| 相簿 / 智能相簿 / 文件夹 / 关键词 / 评分旗标色标 | `Collections`、`Organize`、`SmartAlbumEditor` |
| 重复项 / 相似 / 图库体检 | `DuplicatesView`、`similarDuplicates`、`LibraryHealthView` |
| 导入 / 导出 / 打印（逐张） | `ImportView`、`ExportOptionsView`、`PrintSupport` |
| 地图 / 地点 / 足迹回放 | `PhotoMapView`、`PlaceDetailView`、`FootprintPlaybackView` |
| 人物重命名 / 人物详情 | `PeopleLocalView`（重命名 + 聚类重建） |
| 回忆卡片 + 影片（Ken Burns / 3 套风格 / 导出） | `Memories.build`、`CollectionsView` 的回忆卡片与回望、`MemoryMovieView` |
| 幻灯片（Ken Burns） | `SlideshowView` |

## 1. 真正缺的 18 项

### A. 浏览与展示（用户每天都会碰到）

| ID | 官方有什么（证据） | Luma 现状 | 类型 | 感知 |
|---|---|---|---|---|
| A1 | 缩略图 → 查看器的 **match-move 转场**：`PXPhotosLayoutAnimationHelperMatchMove`、`PXGViewControllerTransition`、`matchMoveAnimationDuration` | 查看器只有 `scaleEffect(0.985)` + 淡入（[PhotoViewer.swift#L139-L140](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Viewer/PhotoViewer.swift#L139-L140)） | 形态差距 | 极强 |
| A2 | 网格内**内联播放**：`PXGridInlinePlaybackController`（数量 / 更新频率 / 可见性 / 低电量全限流）+ `ISScrollViewVitalityController`（滚动驱动实况） | 只有播放器页的"自动播放"开关；网格内不播视频/实况 | 功能缺失 | 强 |
| A3 | **连续缩放**策展库：`PXZoomablePhotosLayout` 在同一滚动里 年→月→日→全部 换档，mini 档单独精灵 | 年/月是独立页面跳转（`TimelineOverviewView`），捏合只改格子大小 | 形态差距 | 强 |
| A4 | 网格**装饰 + 悬停快捷操作**：`PXPhotosGridAssetDecorationSource` 统一算角标，悬停出操作 | 角标有；悬停只有高光，无播放/收藏/信息等快捷操作 | 弱 | 中 |
| A5 | **精选 / For You 流**：`PXFeed*`、`PXMemories*`、`PXWidget*` | 有「值得重看」与收藏摘要，也有回忆卡片，但没有"每天一屏"的精选流 | 形态差距 | 中 |

### B. 组织与可信度

| ID | 官方有什么（证据） | Luma 现状 | 类型 | 感知 |
|---|---|---|---|---|
| B1 | 人物**合并 / 收藏 / 共同出现**：`PXPeople*`（64 类）、`PNPersonClusterManager`（合并置信度 = 距离 + 共同时刻 + 资产重叠 + 年龄修正） | 只能重命名（[PeopleLocalView.swift#L76-L81](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/People/PeopleLocalView.swift#L76-L81)），无合并、无"一起出现" | 功能缺失 | 强（错聚类无法修） |
| B2 | **共享相簿 / 共享图库**：`PXSharedAlbum*`（22）、`PXSharedLibrary*`（68）、活动流 | 只读系统共享相簿（[PhotoKitBridge.swift#L676](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Services/Media/PhotoKitBridge.swift#L676)），不能建、不能评论点赞 | 功能缺失 | 中 |
| B3 | **条件化搜索**：token 化（人物 / 地点 / 场景 / 时间）+ 建议 + 视觉查找 | `SearchPanel` 有来源切换与命中卡片，缺可组合条件芯片 | 弱 | 中 |
| B4 | **地点编辑**：无 GPS 照片可手动指定位置（`PXPlaces*`） | 系统工具里可填写经纬度并写回「照片」（[SystemToolsSheet.swift#L140](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Sidebar/SystemToolsSheet.swift#L140)），但本地库缺少同等入口 | 弱（本地库） | 中 |

### C. 创作与分享

| ID | 官方有什么（证据） | Luma 现状 | 类型 | 感知 |
|---|---|---|---|---|
| C1 | **回忆影片**：`PXStory*`（350 类）——自动推荐、转场、配乐、标题、可编辑 | 已有生成与卡片（`Memories.build`）+ 3 套 Ken Burns + 导出，但缺配乐、转场、片段/时长可编辑 | 弱 | 强（传播） |
| C2 | **视频编辑**：裁剪 / 静音 / 封面 / 稳定（`PAImaging` + `PICompositionController`） | 只有播放（`VideoPlayerStage`），无编辑 | 功能缺失 | 中高 |
| C3 | **实况照片编辑**：关键帧 / 静音 / 裁剪 | 有实况播放（`PhotoViewer+LiveBurst`），无编辑 | 功能缺失 | 中 |
| C4 | **幻灯片主题 + 配乐**：`IPXSlideshow*`（137 类）、`Slideshows`（548 类） | 只有 Ken Burns 与切换间隔 | 弱 | 中 |
| C5 | **AI 生成式编辑**：清理 / 扩展（`PhotosGenerativeServices`、`PECleanupMaskEditorManager`） | 有 AI 助手与美化，无生成式修补 | 功能缺失 | 中 |
| C6 | **打印产品**：书 / 卡片 / 日历（`PhotoPrintProduct` 587 类） | 逐张打印（`PrintSupport`） | 形态差距 | 低（商业价值另算） |

### D. 系统整合

| ID | 官方有什么（证据） | Luma 现状 | 类型 | 感知 |
|---|---|---|---|---|
| D1 | **小组件 / 壁纸建议**：`PhotosReliveWidget.appex`、`PNWallpaperAlbumSuggestionGenerator` | 无（"小组件"仅 1 处命中） | 功能缺失 | 中（曝光） |
| D2 | **敏感内容拦截**：`SensitiveContentAnalysis.intervention.host` 权限 + `PXContentPrivacy` | Resources 里有 `NSFW.mlmodel`，但源码无任何引用（未接线） | 缺失 | 中（合规） |
| D3 | **库诊断 / 修复**：`PLModelMigrator`（411）、`LibraryRepair` | `LibraryHealthView` 是内容健康，不含库结构校验 | 功能缺失 | 低（出问题才强） |
| D4 | 文件提供器 / 存储占用扩展 | 无 | 功能缺失 | 低 |

## 2. 优先级判断

打分维度：用户感知（每天是否碰到）× 与现有架构的复用度 × 实现风险。

| 优先级 | 项 | 理由 |
|---|---|---|
| **P-1（最高）** | **性能极致优化 S1→S4**（布局 / 渲染 / 调度 / 交互四层重构） | 性能是所有体验项的地基：转场、连续缩放、悬停操作、内联播放都要挂在新的布局与渲染上；先做体验项等于在旧结构上做两遍。参考实现见 [11-performance-reference.md](../reference/photos-app/11-performance-reference.md) |
| **P0** | A1 转场、A3 连续缩放、A4 悬停操作 | 都在网格/查看器主路径，依赖 P-1 提供的 item frame 与 snapshot；P-1 完成后接 |
| **P1** | B1 人物合并、A2 内联播放、B3 搜索条件、C1 回忆升级 | 直接影响"信任"和"分享"，且数据层已有基础（人物聚类、视频解码、搜索索引、回忆模板） |
| **P2** | C2 视频编辑、C3 实况编辑、C4 幻灯片、D1 小组件、D2 敏感内容 | 单点功能，收益明确但要各自开一条线 |
| **P3** | B2 共享相簿、B4 地点编辑、C5 生成式、C6 打印产品、D3 库修复、D4 文件提供器 | 依赖外部条件（服务端 / 供应链 / 合规）或收益偏低 |

## 3. 分阶段计划

### 阶段 0：性能极致优化（最高优先级，先于一切）

目标：把照片墙从"每格一个 SwiftUI 视图"换成官方那套 **布局 / 渲染 / 调度 / 交互** 四层结构。

完整设计、类型签名、算法与验收见 **[11-performance-reference.md](../reference/photos-app/11-performance-reference.md)**。这里只列切片与顺序：

| 切片 | 内容 | 风险 | 上线方式 |
|---|---|---|---|
| **S1 调度** | `ThumbnailRequestQueue` 取代现有排队逻辑：视口目标矩形 + 三档优先级 + 每帧预算 + 同图同档位单飞 + 带外取消 | 低 | 不动渲染，直接替换 |
| **S2 布局** | `PhotoWallLayout` 纯计算：section 故障注入 + 实测高度回填 + 行式布局 + 锚点还原 | 中 | 先替换分页占位与 section 高度 |
| **S3a 渲染** | `WallNSView` + 固定大小 CALayer 池，只跑可见 + 预取带；装饰合并成一层 | 高 | `wallRenderer=v2` 开关，可回退 |
| **S3b Metal** | 纹理图集（仅在 S3a 未达标、且合成是瓶颈时启动） | 高 | 独立开关 |
| **S4 交互/动画** | 容器级 hover/拖放/框选 + 捏合换档 + match-move 转场 | 中 | 与 S3 同批 |

验收指标（1920×1200、约 1000 可见格）：滚动 60fps 稳定、甩动 3 秒长帧 0、首屏铺满 <800ms、命中出图 <16ms、捏合松手 1 帧落位、缩略图内存 ≤384MB。

**为什么放在最前**：A1 转场与 A3 连续缩放都需要稳定的 item frame 与 snapshot；A2 内联播放需要渲染层能承载视频层；先做体验项会在旧结构上返工。

#### 阶段 0 进度（2026-12-01）

| 切片 | 状态 | 说明 |
|---|---|---|
| S1 调度 | ✅ | 视口三档优先级 + 解码闸门按「优先级 / 距离 / 入队」排队 |
| S2 布局 / S2.1 段头 | ✅ | `PhotoWallLayout` 纯计算；窗口高度与排名按段换算 |
| S3a 渲染 | ✅ | 自绘墙 `PhotoWallView`（NSScrollView + 固定槽位 CALayer 池 + 两段式贴图 + 关隐式动画） |
| S3a.1 全范围接入 | ✅ | 相簿 / 收藏 / 本地存储 / 网络存储 / 媒体类型 / 聚合视角全部走自绘墙，SwiftUI 网格退出图库主路径 |
| S3a.2 空闲预热 | ✅ | 停手 0.25s 后按滚动方向预取视野外约 2 屏小图（官方 `preheatThumbnailsWhenIdle`） |
| S3a.3 滚动跟随 | ✅ | `scrollTargetID` 接进自绘墙：方向键移动选择、关闭查看器回到原处、月总览定位都会真正滚过去（此前这组回调只挂在已废弃的 SwiftUI 网格上，是静默失效的） |
| S3a.4 装饰与交互 | ✅ 主干 | 悬停高光（共享图层）、底部角标（收藏 / 视频时长 / 堆叠张数）、右键菜单（AppKit 版）、拖出与放置（相簿内排序仍可用）、框选 |
| S3a.5 大列表懒加载 | ✅ | `MasonryPhotoGrid` 从「多列嵌套 LazyVStack」改成「按行 justified + 单层 LazyVStack」：人物详情 / 地点详情 / 值得重看 / 网盘人物页不再一次性实例化整页格子 |
| S3a.6 视频页默认「全部」 | ✅ | 默认视角从「精选」（按年份分组，每组先铺 120 张卡片）改成「全部」：只有一层 LazyVGrid，首屏只建可见行；精选 / 年份 / 地点 / 人物仍可在视角栏切 |
| S3a.7 人物详情不再扫主线程 | ✅ | 人物照片的过滤 + 排序从主线程挪到后台并按「人物 + 内容版本」缓存一档；年度分段在 `.task` 里算一次，滚动时（`collapseProgress` 持续变化）不再重复扫库与分组 |
| S3a.8 切页不再白屏 | ✅ | 两处根因：①文档视图宽度晚一拍到位（日志 `refresh skip w=1.0`），只剩滚动条不画格子 → `autoresizingMask = [.width]` + 宽度跟随可视区 + bounds 变化时对齐；②切范围 / 切筛选 / 收藏汇总下钻沿用上一页滚动偏移 → 内容身份变化时检查落位，收藏页的「浏览方式 + 下钻分类」计入页面身份 |
| A1 match-move | ✅ 双向 | 打开：格子窗口矩形 → 查看器画面（整窗用容器 aspect-fit，窗口内用网格区 aspect-fit）；关闭：查看器持续上报画面窗口矩形（`ViewerStageRegistry`），关掉时由墙给出格子矩形（不在视野先滚过去）反向补间，缺任一侧退化为淡出。双击、键盘回车、右键打开共用同一入口 |
| 键盘回车打开 | ✅ | `openViewer` 打开前让墙把这一格的窗口矩形交给 `WallMatchMove`，与双击完全一致 |
| 菜单统一 | ✅ | 一份 `PhotoMenu.items`（`PhotoMenuModel.swift`）+ 两个渲染器：`PhotoContextMenu`（SwiftUI）与 `PhotoWallMenu`（NSMenu）各约 70 行 |
| S3b Metal | 未启动 | 仅当合成成为瓶颈时再做 |
| S4 交互/动画 | 部分 | 剩余：捏合换档（阶段 1 的 P0-1） |
| R5 遗留清理 | ✅ | 删除停用的 `WallImageLayers.swift`（图层池方案）与 `showsImage` / `usesWallImageLayers` 死分支；`WallDiagnostics` 改为 `LUMA_WALL_DIAG=1` 才写日志 |

自绘墙的装饰与交互已补回主干（见上表 S3a.4），剩下的零散项在这个清单里。

#### S4 清单（自绘墙要补回的展示与交互）

| 项 | 现状 | 说明 |
|---|---|---|
| 视频时长 / 收藏 / 堆叠角标 | ✅ | 三档随格子缩放：<44pt 不画；44…71pt 只画视频时长；≥72pt 才显示评分 / 旗标 / 收藏 / 堆叠。字号 7.5…11pt、胶囊内边距与圆角同比例 |
| 评分 / 旗标 / 色标 | ✅ | 评分与旗标进角标文字；色标是左侧竖条，宽度 1.5…4pt 随格子缩放，<32pt 不画 |
| 悬停高光 | ✅ | 与 SwiftUI 格子同一套观感：放大 3% 浮起 + 投影、斜向柔光提亮、跟着指针的径向高光、强调色描边；全部复用一套共享图层，滚动时隐藏、停手恢复 |
| 悬停快捷操作 | 已移除 | 悬停按钮观感差，只保留悬停高光（提亮 / 跟指针光斑 / 描边） |
| 右键菜单 | ✅ 主干 | `NSMenu` 版（打开 / 收藏 / 隐藏 / 相簿 / 评分 / 旗标 / 色标 / 导出 / 访达 / 删除…）；影院刮削、压缩、编辑点等低频项仍在 SwiftUI 菜单里 |
| 拖出 / 拖入 | ✅ | 站内 ID 文本拖拽；相簿内排序仍走 `handleCellDrop` |
| 框选 | ✅ | 从空白处或按住 ⌘/⇧ 拖动框选，实时回写选区 |
| 捏合换档 | 部分 | 工具栏 / ⌘± 可用；捏合仍由外层 SwiftUI 手势处理 |
| 完整宽高比 / 瀑布流 / 列表 | 保留 SwiftUI | 自绘墙只实现等宽正方形（官方形态）；这三种是变高度 / 文字行形态，继续用原网格，`allPhotosGrid` 按 `thumbnailAspect` 分流 |

### 阶段 1：主路径体验（P0）

目标：从"能用"到"顺滑且像系统图库"。

1. **A1 打开/关闭转场**：网格格子与查看器首图做 match-move（位置 + 尺寸 + 圆角 + 内容），关闭时反向；键盘切换不做动画。
   - 落点：`PhotoCell` 记录 frame（`photoFrames` 已有）、`PhotoViewer` 入口加命名空间。
   - 验收：200 张以上的相册里连续打开/关闭 20 次，无闪白、无跳位。
2. **A3 连续缩放**：把 `thumbSize` 的每帧提交改成"捏合预览 + 结束换档"；年/月/日作为同一滚动里的档位，而不是跳页。
   - 依赖：阶段 0 的 S4（捏合换档）+ S2/S3 的 item frame。
   - 验收：捏合过程帧率不低于 50fps，松手后 1 帧内落位。
3. **A4 悬停快捷操作**：~~悬停出「播放 / 收藏 / 信息 / 更多」~~ **已否决**——悬停按钮观感太差，只保留悬停高光（提亮 / 跟指针光斑 / 描边），快捷操作统一走右键菜单。

### 阶段 2：组织可信度（P1）

1. **B1 人物合并**：人物页支持多选合并、设为收藏、查看"一起出现"；合并要有撤销。
   - 数据：`LocalPerson` 增加 `favorite`、`mergedInto`；相似度沿用现有特征，先不做年龄修正。
   - 验收：误合并可一键撤销；合并后照片数即时更新。
2. **A2 网格内联播放**：仅对"可见 + 悬停 + 视频/实况"生效，同时最多 1~2 个，低电量与滚动中不播。
   - 验收：滚动时不掉帧，离开视口 0.2s 内停止。
3. **B3 搜索条件芯片**：人物 / 地点 / 场景 / 年份 可作为可删除芯片叠加，与文本、AI 检索共存。
   - 验收：三类条件组合结果正确，清空后回到原状态。
4. **C1 回忆升级**：生成已有（`Memories.build` / 行程回忆），缺的是"播放品质"与"可编辑"——补本地配乐、2~3 种转场、片段增删与时长，加"已看过 / 不再显示"避免重复推荐；导出沿用 `MemoryExporter`。
   - 验收：同一条回忆不会连续两天出现；导出 30s 视频无音画不同步。

### 阶段 3：创作与系统（P2）

1. **C2 视频编辑（最小集）**：裁剪头尾、静音、选封面、导出副本。
2. **C3 实况照片编辑**：关键帧、静音、裁剪前 3 秒。
3. **C4 幻灯片主题**：3 个主题（经典 / 电影 / 清新，复用 `MemoryStyle`）+ 本地音乐文件。
4. **D1 小组件**：先做 macOS 桌面小组件（最近回忆 / 每日精选），复用 `ReliveWidget` 的思路。
5. **D2 敏感内容**：把已有的 `NSFW.mlmodel` 接到"默认模糊 + 手动查看"，作为本地开关。

### 阶段 4：按外部条件再定

- B2 共享相簿（需要账号与服务端）、C5 生成式（需要模型）、C6 打印产品（供应链）、D3 库修复、D4 文件提供器。

## 4. 明确不做

| 不做 | 原因 |
|---|---|
| 打印产品（书 / 卡 / 日历） | 供应链与设计成本远高于收益 |
| 空间照片 / Vision Pro 播放 | 依赖生态，用户基数小 |
| 生成式回忆 GenStory | `PXStory*` 350 类的体量，现阶段接不住 |
| Automator / AppleScript 套件 | 与 Luma 的 AI 助手定位重叠 |
| 完整 Slideshow 主题引擎 | 只做 3 个主题，不做 137 个 |

## 5. 风险与验证

1. **性能改造是唯一的高风险项**：渲染层一旦替换，选择、拖放、右键、无障碍都要跟着迁。必须用 `wallRenderer=v2` 开关做双轨，且每一步都用 `ui_perf.py` 的新增场景（甩动 / 捏合 / 开合 / 十万张）做回归。
2. **转场与连续缩放会同时改网格与查看器**：必须等 S2/S3 的 item frame 与 snapshot 稳定后再做，否则同一段代码要写两遍。
3. **人物合并是破坏性操作**：必须有撤销与"合并历史"，否则一次误操作会让用户不信任整个分类。
4. **内联播放会引入新的耗电/发热**：限流参数（同时数量、离开视口停止、低电量禁用）必须在第一版就有。
5. **回忆自动推荐容易"推重复"**：要有"已看过 / 不再显示"记录，否则每天同一条。
6. 验收统一用 `Tools/dev/ui_perf.py` + 人工走查清单（打开/关闭、捏合、悬停、播放、合并、导出）。

## 6. 建议的第一个迭代

**先做 S1（调度）+ S2 的布局骨架**：两者都不动渲染，可在一周内出可对比的数据，也把后面 S3/S4 需要的 `PhotoWallLayout` 接口定下来。

- 并行可做：B1 人物合并的**数据模型**（只改结构、不加 UI），不占网格改造的注意力。
- A1 转场、A4 悬停操作等 S2/S3 的 item frame 接口稳定后再接，避免返工。
- A3 连续缩放与 S4 的捏合换档同批做。

## 7. 详细执行计划（阶段 0 收尾 → 阶段 1）

> 统计口径：阶段 0 主干（S1 / S2 / S3a / S3a.1–.8）已完成，剩下的是"手感与一致性"的收尾。
> 下面每一项都写成「现状 → 要改什么 → 落点 → 验收」，按顺序做，前一项的产出是后一项的输入。

### R1 A1 转场：关闭方向

- **现状**：打开方向已通——双击记 `WallMatchMove.Pending`（格子窗口矩形 + 缩略图 + 宽高比），查看器出现时 `MatchMoveOverlay` 从格子补间到 aspect-fit 画面。
- **要改**：
  1. `MatchMoveRequest` 增加方向（`open` / `close`）与「目标矩形」两种坐标（格子在窗口内、查看器画面在屏幕内）。
  2. 关闭时取查看器**当前画面矩形**（用户可能缩放过，不能用打开时的矩形），连同当前显示的图片一起交给 overlay。
  3. 查看器消失后：若目标照片仍在网格里且该格可见，补间回格子；不可见则先 `reveal(photoID)` 再补间；极端情况（换范围后再关）退化成 0.18s 淡出。
  4. 键盘切换照片（←/→）不触发转场，只有"进入 / 退出"才补间。
- **落点**：`Sources/Luma/UI/Components/MatchMoveOverlay.swift`、`Sources/Luma/App/RootView.swift`（`handleViewerIDChange`）、`Sources/LumaUI/PhotoWallView.swift`（新增 `frame(for: photoID)` 供 overlay 取目标矩形）。
- **验收**：200 张以上相册里连续开合 20 次无闪白 / 无跳位；在 1 万张的图库里滚动一段距离后打开再关闭，回到同一格同一位置；Esc、点背景、点返回按钮三条退出路径一致。

### R2 A1 转场：窗口内并排查看器

- **现状**：`viewerLayout == .window` 时查看器不是整窗，`MatchMoveOverlay` 目前的容器假设是主窗口。
- **要改**：把「查看器画面矩形」和「网格格子矩形」统一换算到 **屏幕坐标** 再补间；窗口内查看器的层级要在网格之上、其它浮层之下。
- **落点**：`MatchMoveOverlay` 增加容器参数（主窗口 / 查看器窗口）；`RootView` 按 `viewerLayout` 选容器。
- **验收**：窗口模式开合各 10 次，缩略图不出现"两份"；拖动查看器窗口后关闭，仍回到正确格子。

### R3 键盘打开也走转场

- **现状**：回车打开走的是独立路径，没有 `WallMatchMove.pending`。
- **要改**：键盘选中格 → 与双击共用同一个 `open(photoID)` 入口（先 `publishMatchMove(from:)` 再开查看器）。
- **验收**：方向键选中后回车，动画与双击完全一致。

### R4 菜单统一（一份描述 + 两个渲染器）

- **现状**：`PhotoContextMenu`（SwiftUI，约 400 行）与 `PhotoWallMenu`（NSMenu，约 290 行）各自维护一套菜单项，已经出现差异（影院刮削 / 压缩 / 编辑点只在一个里）。
- **要改**：
  1. 抽 `PhotoMenuModel`：`items: [PhotoMenuItem]`，`PhotoMenuItem` 含标题 / 图标 / 快捷键 / 可用性 / 勾选态 / 子菜单 / 动作枚举；数据只依赖 `LibraryStore` + 选中集 + 当前范围。
  2. `PhotoWallMenu.make` 改成「模型 → NSMenu」的渲染器。
  3. `PhotoContextMenu` 改成「模型 → SwiftUI Menu」的渲染器，逐段替换、替换一段删一段。
  4. 覆盖四类范围：本地、系统图库、网盘、已删除（只读项差异走"可用性"而不是分支）。
- **落点**：新增 `Sources/Luma/UI/Components/PhotoMenuModel.swift`；改造 `Sources/Luma/UI/Components/PhotoWallMenu.swift`、`Sources/Luma/Features/Gallery/PhotoContextMenu.swift`。
- **验收**：四类范围各右键一遍，项数 / 顺序 / 快捷键一致；评分、旗标、色标、加入相簿、导出、在访达中显示、删除全部可用；`git diff` 后两个渲染器各自不超过 120 行。

### R5 遗留清理

- 删除 `Sources/LumaUI/WallImageLayers.swift`（混合方案已停用，先确认无引用）。
- `Sources/LumaUI/PhotoCell.swift` / `PhotoGrids.swift`：删掉自绘墙接管后已不可达的旧分支；保留 SwiftUI 网格给「完整宽高比 / 瀑布流 / 列表」。
- `WallDiagnostics`：默认关闭，用 `LUMA_WALL_DIAG=1` 打开；稳定后彻底移除 `/tmp/luma-wall.log` 写入。

### P0-1 捏合换档（A3 的前置）

- **现状**：捏合仍由外层 SwiftUI `MagnifyGesture` 处理，每帧改 `store.thumbSize` → 视图身份 / 布局跟着变，等于每帧重排整墙。
- **进度（已完成）**：`PhotoWallDocumentView.magnify(with:)` 接管捏合；按住期间只做一次以指针为不动点的 `CATransform3D` 缩放（不重排、不重新解码、不取页），松手才把吸附后的格子边长回调给 `wallGrid` 写一次 `thumbSize`；`apply()` 把格子尺寸变化纳入锚点恢复，所以换档后指针下的照片不跑；捏合期间隐藏悬停、暂停预热、屏蔽框选。
- **要改**：
  1. 手势移入 `PhotoWallDocumentView`（`magnify(with:)`），捏合期间只改**预览尺寸**（cellSide 的临时值），不写 `thumbSize`、不触发取页。
  2. 预览用最近邻重排（只改可见格子的 frame），不做图片重解码；已解码的图直接缩放显示。
  3. 松手时把预览尺寸吸附到最近的档位，**一帧内**提交给 `store.thumbSize`，并按「指针下的那张照片」重算滚动偏移，避免跳位。
  4. 捏合期间暂停悬停高光、预热与命中框选。
- **落点**：`Sources/LumaUI/PhotoWallView.swift`、`GalleryView+Content.swift`（`wallGrid` 传档位与回调）。
- **验收**：捏合过程 ≥50fps；松手后 1 帧落位且指针下的照片不跑；捏合过程中不出现加载提示、不重取页。

### P0-2 A3 连续缩放

- **现状**：缩放是"换档 → 整墙重排"；年 / 月 / 日总览是**跳页**，不是同一滚动里的档位。
- **进度（第一版已完成）**：网格捏合缩到最小继续缩 → 切月总览并定位到指针照片所在的月（`openMonths(anchoredAt:)`）；月视图日卡捏合缩小 → 回年视图并定位到那一天所在的年（`openYears(anchoredAt:)`）；年卡 / 日卡捏合放大 → 下钻到对应层级。年 / 月两级按「Photos 原生」重做：年卡左侧大年份 + 右侧 2×2 拼图，月视图统一行高、日期胶囊，去掉黑色渐变遮罩与悬停箭头。
- **仍未做**：年 / 月 / 日真正"同一滚动的档位"（`ZoomStep` + 单一 `PhotoWallLayout`），当前跨档仍是换视图，不是连续形变。
- **要改**：
  1. 档位定义收敛成一组（`ZoomStep`：年 / 月 / 日 / 网格），`thumbSize` 只是网格档的尺寸。
  2. 缩放跨档时保留锚点照片与屏幕位置（复用 S2 的 `rank(atCenter:)`）。
  3. 年 / 月 / 日视图改为同一 `PhotoWallLayout` 的另一种"格子高度"，滚动连续，不重建视图。
- **依赖**：P0-1 完成；S2 的 `PhotoWallLayout` 与 `WallViewport` 接口稳定。
- **验收**：捏合从日 → 月 → 年，全程 ≥50fps；跨档后滚动位置不跳；点年卡下钻与捏合缩放结果一致。

### 之后（P1 / P2，按原优先级）

| 项 | 第一版范围 | 状态（2026-12-01） |
|---|---|---|
| B1 人物合并 | 多选合并、设为收藏、撤销 | **已完成第一版**：人物卡右键「合并到…」、并集照片 / 脸数累加、`recordPeopleUndo` 可撤销。设为收藏与「一起出现」未做 |
| A2 内联播放 | 仅可见 + 悬停 + 视频/实况，同时 1–2 个 | 未做 |
| B3 搜索条件芯片 | 人物 / 地点 / 场景 / 年份可叠加 | **已完成第一版**：图库结果顶部「条件」条，四个维度可叠加、单条可删、可一键清空；选中条件时改用结果行（宿主照片墙不参与过滤） |
| C1 回忆升级 | 本地配乐 + 2–3 种转场 + 片段增删 | **已完成第一版**：本地音乐（`MemoryAudioPlayer`）、3 种转场、片段删减与每段时长（2–8s，预览与导出一致）、「已看过 / 不再显示」（两天冷却 + 永久隐藏，按图库隔离）。导出仍为无声 mp4 |
| C2 视频编辑 | 裁剪头尾 / 静音 / 选封面 / 导出副本 | **已完成第一版**：`VideoEditSheet`，右键「视频编辑…」，导出剪辑副本与封面 |
| C3 实况编辑 | 关键帧 / 静音 / 裁剪前 3 秒 | **已完成第一版**：`LiveEditSheet`，右键「实况编辑…」，导出关键帧 PNG 与实况副本 MOV |
| C4 幻灯片主题 | 经典 / 电影 / 清新 + 本地音乐 | **已完成第一版**：`SlideshowView` 主题菜单 + 电影黑边 / 暗角 + 本地配乐 |
| D1 桌面小组件 | 最近回忆 / 每日精选 | **已完成第一版**：`LumaWidget` appex（最近回忆 / 每日精选，小 / 中 / 大尺寸），App 侧快照 + 沙盒共享路径，`build.sh` 负责打包与带 entitlements 签名 |
| D2 敏感内容模糊 | NSFW 模型接线 | 未做 |

### 顺序理由

1. R1–R3 是同一个能力（转场）的三个缺口，一起做完才算"开合对称"，也避免 overlay 改三遍。
2. R4 菜单统一放在转场之后：它要在自绘墙与 SwiftUI 网格两条路径上都成立，先让转场稳定，菜单改造不会和动画调试互相干扰。
3. P0-1 捏合换档单独做一版：它只改手势与档位提交，不动布局算法，属于低风险高收益。
4. P0-2 连续缩放要动"年 / 月 / 日 = 档位"，必须等 P0-1 与 S2 接口都稳。
5. R5 清理放在阶段 1 开始前做一次，避免旧文件继续被误读。