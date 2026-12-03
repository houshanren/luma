# 系统「照片」架构参考（反编译记录）

对 macOS 26 自带「照片」(`/System/Applications/Photos.app`) 的整包结构做静态还原，供 Luma 后续借鉴。**这是元数据级反编译**：类名、父类、协议、方法签名、依赖关系与资源结构；不含方法体指令，也没有常量（阈值、尺寸、并发数）。

- 抓取日期：2026-12-01
- 系统：macOS 26（`LSMinimumSystemVersion 27.2`）
- 应用：`com.apple.Photos` 12.0（`CFBundleVersion 916.58.114`）
- 二进制：universal `arm64e` + `arm64e.x1`，20.5 MB
- 覆盖：照片栈 46 个框架、10937 个类、109079 条实例方法名；App 本体出现 3303 个 `IPX*` 类名 + 31 个 Swift 类

## 一句话结论

它不是"一个 SwiftUI 应用"，而是**四层混合**：

```
AppKit 外壳 + IPX* 遗留 UI（3303 个类）
        ↓ 承载
PhotosUICore 组件层（数据源 / 侧边栏 / 策展 / Story / 详情）
        ↓ 组装
GridZero 网格编排层（分段布局、缩放档位、一步缩放交互）
        ↓ 渲染
Tungsten = PXG 引擎（精灵 + 纹理图集 + Metal + 显示链路）
        ↓ 取数
PhotoLibraryServices（CoreData + 派生资源 + PSI 搜索索引 + CPL 云同步）
```

外加：PhotoImaging / NeutrinoCore 渲染图、PhotoAnalysis / PhotosGraph / PhotosIntelligence 人物与图谱、PhotosPlayer 实况与视频、CMPhoto / MediaConversionService 编解码。

## 文档索引

| 文档 | 内容 |
|---|---|
| [01-app-shell.md](01-app-shell.md) | 包结构、插件与 XPC、URL scheme、IPX 类族、混合 UI 形态 |
| [02-library-data.md](02-library-data.md) | 图库数据层：CoreData 模型、资源与派生、缩略图、搜索索引、assetsd |
| [03-grid-engine.md](03-grid-engine.md) | 照片墙：GridZero 编排 + Tungsten(PXG) 渲染 + 取图调度 |
| [04-navigation-collections.md](04-navigation-collections.md) | 侧边栏、策展库（年/月/日）、Memories/Story、导航 |
| [05-oneup-and-edit.md](05-oneup-and-edit.md) | 单图查看、编辑会话、调整模型 |
| [06-imaging-pipeline.md](06-imaging-pipeline.md) | 渲染图、像素管线、缓存节点、编解码 |
| [07-people-and-intelligence.md](07-people-and-intelligence.md) | 人脸/人物聚类、时刻图谱、生成式能力 |
| [08-cloud-and-playback.md](08-cloud-and-playback.md) | 云同步引擎、库迁移修复、实况照片播放 |
| [09-import-and-export.md](09-import-and-export.md) | 导入会话、去重、导出、元数据 |
| [10-borrow-list.md](10-borrow-list.md) | 对 Luma 的借鉴清单（按收益排序，含落点） |
| [11-performance-reference.md](11-performance-reference.md) | **性能极致优化参考实现**（布局 / 渲染 / 调度 / 交互四层 + 切片计划与指标） |

配套的产品侧文档：[功能与展示差距 + 实施计划](../../product/luma-photos-parity-plan-2026-12.md)（哪些功能缺、按什么顺序做）。

原始产物：

```
dump/
  inventory/             每个框架一行一个类（类名 : 父类 inst=方法数），46 个文件
  methods/               关键框架的全量实例方法名，16 个文件
  photosuicore-pxg-classes.txt     早期按关键词导出的 PXG 类详情（含协议/类方法）
  photosuiprivate-grid-classes.txt 同上，PXPhotosGrid / PXZoomablePhotos
  inventory.swift        单框架导出器
  pxdump.swift           关键词过滤 + 全量方法导出器
  redump.sh              一键重抓（逐个框架调用，崩溃不影响其它框架）
```

## 抓取方法

1. 依赖清单：`otool -arch arm64e -L Photos`，取 46 个照片相关框架。
2. 类结构：dlopen 共享缓存里的框架，用 ObjC 运行时枚举 `class_copyMethodList` / `class_getSuperclass`。
3. 符号：`dyld_info -exports` 读 Swift 导出（PhotosSwiftUICore 8166 条）。
4. App 本体：`strings` + `__objc_classname` 统计类族；`otool -oV` 看 Mach-O ObjC 元数据布局。

### 三个坑（已写进工具注释）

- `objc_getClassList` 返回进程内全部类（约 7 万），必须用 `class_getImageName` 过滤到目标框架，否则会碰到 WebKit 的 `JSExport` 代理，取元类时直接 NSForwarding abort。
- 遍历元类取 `+` 方法同样会踩到上述代理，所以清单只含实例方法。
- `class_copyProtocolList` 的返回指针释放方式在不同 SDK 下不一致，会堆破坏（`retain` 已释放对象），已从清单里移除协议统计。

## 版本与局限

- 私有框架随时会变；方法名可用于理解设计意图，不要按 API 照抄。
- 没有常量与实现细节，凡涉及"多少张 / 多远 / 多大"的地方本套文档都只写机制，不写数字。
- App 本体的方法级清单未导出（可执行文件无法 dlopen），只做了类族统计；`IPX*` 的方法名可从 `__objc_methname` 段按需再取。