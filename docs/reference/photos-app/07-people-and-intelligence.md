# 07 人物、图谱与智能

## 1. 三层拆分：检测 → 聚类 → 图谱

```
PhotoAnalysis (212)          ← 图像分析原语：人脸、人脸裁剪、特征
PhotosIntelligence (250)     ← 人物聚类、人物提升、时间线入口
PhotosGraph (1432)           ← 时刻/事件图谱：节点、边、特征、策展
PhotosKnowledgeGraph (1)     ← 新的知识图谱（Swift，尚未展开）
```

三者都在独立 daemon 里跑，主应用通过 `PLPhotoAnalysisServiceClient`（158）走 XPC：

```objc
- notifyLibraryAvailableAtURLForPhotoanalysisd:
- notifyWhenGraphReadyWithCoalescingIdentifier:reply:
- reclusterFacesWithOptions:error:
- rebuildPersonsWithOptions:error:
- personPromoterStatus / personPromoterDoneWithError:
- faceCandidatesForKeyFaceForPersonsWithLocalIdentifiers:error:
- photoanalysisdPid
```

注意 `CoalescingIdentifier`：同一批图库变更只触发一次图谱更新。

## 2. PhotoAnalysis：只做"原子"

`PVFace`（109）、`PVImage`（21）、`PVFaceCrop`（10）、`PVFaceprint`（9）、`PVFaceCropSourceDescriptor`（6）、`PVCanceler`（5）。

它是 Vision 之上的薄封装：**人脸 = 特征 + 裁剪 + 描述符**，取消用独立 `PVCanceler`。聚类不在这里做。

Luma 的 `BeautyAdvisor` / `PerceptualHash` / SigLIP 资产是同类"原子能力"，也保持了纯计算、不碰 UI，这点是对的。

## 3. PhotosIntelligence：聚类的判定条件写得很清楚

`PNPersonClusterManager`（67）的选择器几乎是一份"人物合并算法说明书"：

```objc
- distanceBetweenPerson:andPerson:useCommonMoments:minAgeType:updateBlock:error:
- distanceWithOverlapCheckBetweenPerson:andPerson:useCommonMoments:minAgeType:...
- assetsOverlapBetweenPerson:andPerson:
- mergeConfidenceBetweenPersonLocalIdentifier:andCandidateLocalIdentifiers:
- mergePersons:withPerson:
- _representativeFaceObservationForPerson:ageType:inAssetCollections:
- _adjustDistanceFactorForPerson:andPerson:forAgeType:andAgeType:
- minAgeTypeForFaceAgeType:andFaceAgeType:
- invalidateCachesForPerson:
```

要点：

1. 合并依据是**距离 + 共同时刻 + 资产重叠 + 年龄类型**，不是单纯的特征距离；
2. 年龄（`ageType`）会影响阈值（`_adjustDistanceFactor...forAgeType`）；
3. 代表脸按 `ageType` 与所在相册挑选（`_representativeFaceObservationForPerson:ageType:inAssetCollections:`）；
4. 缓存按人物失效（`invalidateCachesForPerson:`）。

配套：`PNPersonPromoter`（35，决定"哪些人值得出现在人物页"）、`PNPromoterPhotoLibrary`（40）、`PNPersonDeduperStep`（21）、`PNTimelineDataSource`（44）/`PNTimelineEntry`（33，时间线入口）。还有 `PNWallpaperAlbumSuggestionGenerator` / `PNWidgetAlbumSuggester` —— 同一套聚类结果复用到壁纸与小组件。

Luma 的 `LocalPerson` / `PersonInsight` 目前没有"合并置信度 / 年龄 / 共同出现"这类判定，人物页一旦要跨多年聚合就会误合并。

## 4. PhotosGraph：时刻图谱

`PGManager`（258）是门面，`PGGraph`（183，父类 `MAGraph`）是用图数据库式的内存图：

```
PGGraphBuilder (168)        ← 从图库构建节点/边
PGGraphUpdate (116)         ← 增量更新
PGGraphMomentNode (169)     ← 时刻节点（核心实体）
PGGraphHighlightNode (90)   ← 精选/回忆节点
PGGraphMomentNodeCollection (92)
```

`PGManager` 的方法名暴露了它负责什么：

```objc
- _checkConsistencyOfGraph:
- _curationDebugInformationForHighlight:options:
- _numberOfNightOutMomentsWithGraph: / _numberOfMomentsOverWeekendsWithGraph:
- _mobilityStatisticsWithGraph: / _moodStatisticsWithGraph:
- _highlightTitleStatisticsWithGraph:titleGenerationContext:
- _homeWorkNodesByPersonNodeForContactIdentifiers:inGraph:
```

即：**"回忆/精选"是图谱上的查询与打分**（夜生活、周末、出行、情绪、标题生成），不是单纯的时间分组。Luma 的 `TripSegmentation` / `RevisitInsight` / `PlaceInsight` 是这条线上的单点实现；若要出"回忆"，需要先有 moment 节点 + 特征，再做策展。

## 5. 生成式能力

- `PhotosGenerativeServices`（45）：生成式编辑/清理的服务层，与 `PhotosUIEdit` 的 `PECleanupMaskEditorManager` 对接。
- `PXGenerativeStorySettings`（149）：生成式回忆（GenStory）是一个独立大模块。
- `PhotosIntelligence` 里的 `WhimsicalPromptProvider`、`PNVisualOutliers`（审美异常检测）、`Tuning` 类：提示词与质量评估都在这一层。

## 6. 对 Luma 的落点

| 机制 | 现在 | 建议 |
|---|---|---|
| 分析走独立进程 | 主进程内跑 Vision/ML | 至少把批量扫描移出主进程，避免拖慢 UI |
| 合并依据多维 | 单一相似度阈值 | 引入共同时刻 + 资产重叠 + 年龄修正 |
| 代表脸按场景挑 | 取第一张 | 按质量 + 时间分布挑代表图 |
| 图谱上的策展 | 规则散落 | 若要"回忆"，先建 moment 节点与特征，再谈打分 |
| 增量更新 + 合并触发 | 全量重扫 | 用"库变更合并标识"触发增量 |