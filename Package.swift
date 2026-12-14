// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Luma",
    // 主机跑 macOS，客户端跑 iOS / iPad。iOS 端不复用 LumaPersistence 与 AppKit 视图，
    // 只依赖 LumaCore / LumaContentCore / LumaDomain / LumaAI 四个纯逻辑 target。
    // 最低版本随当前 Xcode 抬高，不再维护旧的兼容分支。
    platforms: [.macOS(.v14), .iOS("18.0")],
    products: [
        .executable(name: "Luma", targets: ["Luma"]),
        // 客户端（iOS / iPad）以库的形式链接共享层；主机 App 仍只依赖可执行产物。
        .library(name: "LumaCore", targets: ["LumaCore"]),
        .library(name: "PlaybackCore", targets: ["PlaybackCore"]),
        .library(name: "LumaContentCore", targets: ["LumaContentCore"]),
        .library(name: "LumaDomain", targets: ["LumaDomain"]),
        // 源解析层：网络资源站 / 网络影院 / 网盘的抓取与解析。macOS 与 iOS 共用。
        .library(name: "LumaSourceKit", targets: ["LumaSourceKit"]),
        .library(name: "LumaAI", targets: ["LumaAI"]),
        // 主机 /v1 服务：HTTP 基座与技能码路由，供 App 与检查用例共用。
        .library(name: "LumaHostCore", targets: ["LumaHostCore"]),
        // 客户端网络层：/v1 调用、配对、Keychain 令牌。iOS / iPad / Mac 共用。
        .library(name: "LumaRemoteClient", targets: ["LumaRemoteClient"]),
        // 手机 / 平板共用的 SwiftUI 界面层；两个 App target 只是各自的外壳。
        .library(name: "LumaMobileUI", targets: ["LumaMobileUI"]),
        // 手机 / 平板共用的逻辑层：两个 App 外壳直接用它构造 `MobileHostModel`。
        .library(name: "LumaMobileKit", targets: ["LumaMobileKit"]),
        // 视图层拆成三块：设计基底 / 照片网格（都可被 iOS 链接）+ 桌面专属胶水。
        .library(name: "LumaDesign", targets: ["LumaDesign"]),
        .library(name: "LumaGrid", targets: ["LumaGrid"]),
        .library(name: "LumaDesktopUI", targets: ["LumaDesktopUI"]),
        // 四类小组件（图库 / 影院 / 电视 / 资源）的跨平台界面。
        // macOS 的 LumaWidget 与 iOS 的 Widget 扩展共用这一份，平台差异用条件编译收在这里。
        .library(name: "LumaWidgetUI", targets: ["LumaWidgetUI"])
    ],
    targets: [
        // ONNX Runtime 的运行时装载层：只编译一份 C 薄壳，dylib 运行时 dlopen。
        // 用 binaryTarget 会把 34MB 二进制钉进仓库（清单解析时路径必须存在，连 iOS 构建都会挂），
        // 这里换成普通 C target——编译期只要头文件，dylib 由 build.sh 按需下载。
        .target(
            name: "COnnxRuntime",
            path: "Sources/COnnxRuntime",
            // 官方头文件放在 internal/，只给 C 源用，不进 Swift 的伞形模块。
            cSettings: [.headerSearchPath("internal")]
        ),
        // 直播字幕的翻译侧：OPUS-MT（ONNX）+ Unigram 分词，只依赖 Foundation。
        // 与 UI 无关，可由 Tests/LiveSubtitleChecks 直接跑。
        // whisper.cpp 的运行时装载层：同样只编译 C 薄壳，框架运行时 dlopen。
        .target(
            name: "CWhisper",
            path: "Sources/CWhisper",
            cSettings: [.headerSearchPath("internal")]
        ),
        .target(
            name: "LumaLiveSubtitle",
            dependencies: ["COnnxRuntime", "CWhisper"],
            path: "Sources/LumaLiveSubtitle"
        ),
        // 纯算法与尺寸策略：不依赖 UI，便于单测。
        .target(
            name: "LumaCore",
            path: "Sources/LumaCore"
        ),
        // 播放内核：时间轴 / 片源计划 / AVPlayer 引擎 / ffmpeg 管道 / 字幕解析。
        // 只依赖 Foundation + AVFoundation + AVKit，不引入 SwiftUI / AppKit，
        // 缓存目录、二进制路径、日志、进度落盘全部由 App 注入。
        .target(
            name: "PlaybackCore",
            path: "Sources/PlaybackCore"
        ),
        // 内容契约层：源、内容、播放目标、搜索、任务、错误与进度接口。
        // 纯 Foundation，不依赖 SwiftUI / AppKit；具体源实现留在 App 或 SourceKit。
        .target(
            name: "LumaContentCore",
            dependencies: ["LumaCore", "PlaybackCore"],
            path: "Sources/LumaContentCore"
        ),
        // 领域模型层：纯 Foundation 模型、查询描述、派生 DTO 与格式判定。
        // 不依赖 App / Store / Services，供 Persistence 与 App 共用。
        .target(
            name: "LumaDomain",
            dependencies: ["LumaCore", "PlaybackCore", "LumaContentCore"],
            path: "Sources/LumaDomain"
        ),
        // 持久化层：SQLite 封装、图库元数据、系统图库索引与各领域库表。
        // 只依赖 LumaDomain / LumaCore / LumaContentCore 与文件路径，不依赖 Store 或视图。
        .target(
            name: "LumaPersistence",
            dependencies: ["LumaDomain", "LumaCore", "LumaContentCore"],
            path: "Sources/LumaPersistence"
        ),
        // AI 能力层：模型后端契约、OpenAI 兼容实现、提示词上下文与工具定义。
        // 只依赖 LumaDomain；执行侧（需要 LibraryStore）仍留在 App。
        .target(
            name: "LumaAI",
            dependencies: ["LumaDomain"],
            path: "Sources/LumaAI"
        ),
        // 主机 /v1 服务层：BSD socket HTTP 基座与技能码路由。
        // 只依赖 LumaDomain，不碰 AppKit 与 UI 模型，方便检查用例直接起服务。
        .target(
            name: "LumaHostCore",
            dependencies: ["LumaDomain"],
            path: "Sources/LumaHostCore"
        ),
        // 多端联调主机：只跑 `/v1` 与技能码签发，供 iOS / Android / Windows 客户端跑通兑换。
        // 不属于产品产物，只在开发机上 `swift run LumaHostDev` 使用。
        .executableTarget(
            name: "LumaHostDev",
            dependencies: ["LumaDomain", "LumaHostCore"],
            path: "Sources/LumaHostDev"
        ),
        // 客户端网络层：只依赖契约，不碰 UI。令牌走 Keychain（Security）。
        .target(
            name: "LumaRemoteClient",
            dependencies: ["LumaDomain"],
            path: "Sources/LumaRemoteClient"
        ),
        // 源解析层：站点抓取 / 页面解析 / 网盘客户端。只依赖 LumaCore / LumaContentCore / LumaDomain，
        // 不引入第三方库；AppKit / NetFS 等平台能力按平台条件编译，iOS 侧给出同签名降级实现。
        .target(
            name: "LumaSourceKit",
            dependencies: ["LumaCore", "LumaContentCore", "LumaDomain"],
            path: "Sources/LumaSourceKit"
        ),
        // 手机 / 平板共用逻辑：连接、源、回传、缓存、足迹、提醒。
        // 不含 SwiftUI；iPhone 与 iPad 两个 App 都链接它。
        .target(
            name: "LumaMobileKit",
            dependencies: ["LumaCore", "LumaContentCore", "LumaDomain", "LumaRemoteClient", "LumaSourceKit", "PlaybackCore"],
            path: "Sources/LumaMobileKit"
        ),
        // iPhone / iPad 共用界面：SwiftUI + LumaRemoteClient，不含平台专属代码。
        // 另外链接 `LumaDesign` / `LumaGrid`：这两块是跨平台的，iPad 图库页在 W4 直接复用。
        .target(
            name: "LumaMobileUI",
            dependencies: ["LumaMobileKit", "LumaDomain", "LumaRemoteClient", "LumaContentCore", "LumaSourceKit", "PlaybackCore", "LumaDesign", "LumaGrid"],
            path: "Sources/LumaMobileUI"
        ),
        // UI 基础层：设计 token、磨砂 / 环境光等通用视图修饰器。
        // 跨平台（不含 AppKit），iPhone / iPad 可以直接链接。
        .target(
            name: "LumaDesign",
            dependencies: ["LumaDomain", "LumaCore"],
            path: "Sources/LumaDesign"
        ),
        // 照片网格组件（单元格 / 网格 / 框选 / 缩略图管线）；网格与宿主的交互只经 `PhotoGridHost`。
        // 跨平台：位图走 `LumaImage` 别名，桌面专有的输入信息收在 `LumaPlatform`。
        .target(
            name: "LumaGrid",
            dependencies: ["LumaDesign", "LumaDomain", "LumaCore"],
            path: "Sources/LumaGrid"
        ),
        // 桌面专属胶水：AppKit 画布（`PhotoWallView`）、窗口与键盘事件挂载。仅 macOS。
        .target(
            name: "LumaDesktopUI",
            dependencies: ["LumaGrid", "LumaDesign", "LumaDomain", "LumaCore"],
            path: "Sources/LumaDesktopUI"
        ),
        // 兼容入口：只做 `@_exported`，Mac App 侧继续 `import LumaUI`。
        .target(
            name: "LumaUI",
            dependencies: ["LumaDesign", "LumaGrid", "LumaDesktopUI"],
            path: "Sources/LumaUI"
        ),
        // 小组件界面：只依赖 LumaDomain，macOS / iOS 共用。
        .target(
            name: "LumaWidgetUI",
            dependencies: ["LumaDomain"],
            path: "Sources/LumaWidgetUI",
            linkerSettings: [
                .linkedFramework("WidgetKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        // 回忆影片功能：照片回忆 / 旅行故事的生成与导出，以及全窗口播放界面。
        // 只依赖 LumaDomain / LumaContentCore；取图与任务中心由 MemoryFrameLoader / MemoryHost 注入。
        .target(
            name: "LumaMemories",
            dependencies: ["LumaDomain", "LumaContentCore"],
            path: "Sources/LumaMemories"
        ),
        .executableTarget(
            name: "Luma",
            dependencies: ["LumaCore", "PlaybackCore", "LumaContentCore", "LumaDomain", "LumaPersistence", "LumaAI", "LumaUI", "LumaMemories", "LumaHostCore", "LumaSourceKit", "LumaLiveSubtitle"],
            path: "Sources/Luma",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("NetFS"),
                .linkedFramework("Photos"),
                .linkedFramework("Speech")
            ]
        ),
        // 桌面小组件：图库 / 影院 / 电视 / 资源四类。由 build.sh 打包进
        // Luma.app/Contents/PlugIns/LumaWidget.appex，数据只读 App 写好的快照。
        .executableTarget(
            name: "LumaWidget",
            dependencies: ["LumaWidgetUI"],
            path: "Sources/LumaWidget",
            linkerSettings: [
                .linkedFramework("WidgetKit"),
                .linkedFramework("SwiftUI"),
                // Xcode 的 app extension 用 Foundation 的 `_NSExtensionMain` 作为入口：
                // 它先记下 ExtensionKit 传进来的启动参数，再调用 `WidgetBundle.main()`。
                // 直接用 `@main` 生成的 main 会让 `_EXRunningExtension` 在 macOS 上拿不到
                // 宿主上下文，进程 SIGTRAP，小组件永远不会出现在组件库里。
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
            ]
        ),
        // 命令行工具链（无 Xcode）不提供 XCTest，这里用可执行 target 做断言检查。
        .target(
            name: "TestSupport",
            path: "Tests/TestSupport"
        ),
        .executableTarget(
            name: "LumaCoreChecks",
            dependencies: ["TestSupport", "LumaCore", "PlaybackCore", "LumaHostCore"],
            path: "Tests/LumaCoreChecks"
        ),
        // 内容契约层检查：源激活策略、能力位、内容引用、播放目标与任务中心；
        // 另含源接入路由（`CatalogProviders.kind(matching:)`），不依赖网络。
        .executableTarget(
            name: "LumaContentChecks",
            dependencies: ["TestSupport", "LumaContentCore", "LumaDomain", "PlaybackCore", "LumaSourceKit"],
            path: "Tests/LumaContentChecks"
        ),
        // 数据层检查：领域模型与 SQLite 持久化；验证 LumaDomain / LumaPersistence 的公开边界。
        .executableTarget(
            name: "LumaDataChecks",
            dependencies: ["TestSupport", "LumaDomain", "LumaPersistence", "LumaHostCore"],
            path: "Tests/LumaDataChecks",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        // AI 验收台：能力契约断言、L1 任务卡校验、L2 金牌轨迹回放、L3 模型在环；
        // 默认套件与 L1 / L2 不依赖模型与 API Key。cards/ 是任务卡数据，不参与编译。
        .executableTarget(
            name: "LumaAIChecks",
            dependencies: ["TestSupport", "LumaAI", "LumaDomain"],
            path: "Tests/LumaAIChecks",
            exclude: ["cards"]
        ),
        // 直播字幕内核检查：分词与译文对拍。模型按需下载、不入库，没下载时整组跳过。
        .executableTarget(
            name: "LiveSubtitleChecks",
            dependencies: ["TestSupport", "LumaLiveSubtitle", "PlaybackCore"],
            path: "Tests/LiveSubtitleChecks"
        )
    ]
)
