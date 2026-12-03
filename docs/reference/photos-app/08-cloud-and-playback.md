# 08 云同步、库修复、实况播放

## 1. CPL：按"组件"组装的同步引擎

`CloudPhotoLibrary`（317 类）不是一个大 manager，而是一条组件流水线：

```
CPLEngineLibrary (154)         ← 组件容器与生命周期
 ├─ _openNextComponent:completionHandler: / _closeNextComponent:deactivate:...
 ├─ CPLEngineStore (167)       ← 变更存储与状态
 ├─ CPLEngineScopeStorage (204)← 作用域（个人库/共享库/共享相册）
 ├─ CPLEngineTransport (115)   ← 网络
 ├─ CPLSyncSession (95)        ← 一次同步会话
 └─ CPLRecordChange (159) → CPLAssetChange (142)   ← 变更记录
CPLStatus (101) / CPLLibraryManager (195)          ← 状态与门面
```

关键选择器：

```objc
- forceInitialDownloadWithActivity:scopeIdentifiers:completionHandler:
- forceBackupWithActivity:forceClientPush:completionHandler:
- getStatusForComponents:timeout:completionHandler:
- notifyAttachedObjectsResourceDidDownloadInBackground:
- initialSyncDate / lastSuccessfulSyncDate
```

`CPLSyncSession` 体现了"同步是可被系统调度打断的"：

```objc
- createBackgroundSchedulerIfNecessary / backgroundScheduler
- addDeferHandler: / deferWithBlock:
- allowsLocalConflictResolution / allowsLocalConflictResolutionWhenOverQuota
- _updatePrediction: / currentSessionInformation
```

即：会话可以被推迟（defer），冲突解决策略与配额策略是会话级开关，后台调度器由系统控制。Luma 的网盘同步目前是"任务 + 取消"，没有"推迟/预测/配额"这些维度；弱网或大库时会出现"同步一直重试"的问题。

## 2. 库迁移与修复是独立能力

- `PLModelMigrator`（411，PhotoLibraryServices）：CoreData 模型迁移，是整个库最大的"一次性操作"。
- `LibraryRepair`（2 类）：独立的修复入口，主应用只在必要时唤起。
- `PLThumbnailMigratorWorkItem`（11）：缩略图档位迁移可续跑。

对 Luma 的意义：**"数据迁移"要被设计成可中断、可续跑的工作项**，而不是在启动路径里同步跑完。Luma 现在的 SQLite schema 变更多半是启动时 `ALTER TABLE`，图库变大后会变成启动卡顿源。

## 3. 实况照片：播放器是状态机 + 行为组合

`PhotosPlayer`（53 类）：

```
ISBasePlayer (94)          ← AVPlayer 包装 + 输出配置 + 错误恢复
 ├─ ISLivePhotoPlayer (83) ← 实况照片：静帧 + 视频 + 生命力（vitality）
ISPlayerItem (75)          ← 内容准备：加载视频、混合帧、校验版本
ISWrappedAVPlayer (70)     ← AVPlayer 轻包装（可观察）
ISVitalityFilter (35)      ← 输入（滚动/触摸/可见性）→ 播放意图
ISLivePhotoVitalityBehavior (31) / ISLivePhotoPlaybackBehavior (30)
ISScrollViewVitalityController (28)
```

`ISPlayerItem` 里能看出内容准备的复杂度：

```objc
- _handleVideoPlayerItemLoadResultWithSuccess:playerItem:videoDuration:error:
- _blendsVideoFramesForVideoPlayerItem:
- _invalidateContentSupportsVitality / _invalidateMinimumClientVersion
- _cancelLoading
```

`ISLivePhotoPlayer` 的关键是"**先准备、再按意图播放**"：

```objc
- _prepareForVitalityIfNeeded / _setShouldPrepareForHintWhenReady:
- _playIfNeeded / _setShouldPlayVitalityWhenReady:
- _configurePlaybackFilter: / _handlePlaybackFilterDidChange:
```

`ISScrollViewVitalityController` 说明：**在网格里滚动/悬停会驱动实况播放**，而不是点开才播。对应上一章网格的 `PXGridInlinePlaybackController`。

`ISBasePlayer` 还有一套 AV 资源重置逻辑（`_mainQueue_handleMediaServicesReset`、`_resetAVObjectsWithResetCount:`）—— 媒体服务崩溃后能自愈，这是长期运行的应用必须有的。

## 4. 空间媒体与生成式

- `PhotosSpatialMedia*`（5 + 21 + 15）：空间照片/视频的读取与编辑。
- `PhotosGenerativeServices`（45）：生成式编辑服务封装。
- `PhotosUIEdit.PEEditAIStatusViewManager`：把"模型下载/推理中/失败"做成统一状态展示。

## 5. 对 Luma 的落地建议

1. 网盘同步引入"会话"概念：可推迟、可预测、配额与冲突策略作为会话参数，避免一直重试。
2. 数据迁移改成可续跑的工作项（记录进度与版本），不要在启动路径同步执行。
3. 若做实况照片/视频预览：先"准备"再"按意图播放"，并处理 AV 服务重置。
4. 网格里的视频/实况播放统一由一个控制器限流（数量 + 更新频率 + 可见性 + 低电量），别让每个格子自己起播放器。