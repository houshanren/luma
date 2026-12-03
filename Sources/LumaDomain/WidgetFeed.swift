import Foundation

/// 桌面 / 主屏幕小组件的数据快照。
///
/// 小组件跑在独立进程里，拿不到 App 的图库、影院、电视与资源状态，也不适合直连数据库：
/// App 侧把要展示的内容算好、连同缩略图写成一个 JSON，小组件只读这份快照即可，
/// 进程隔离与并发问题都留在 App 内解决。
package struct WidgetFeed: Codable, Hashable, Sendable {
    /// 图库每日精选里的一张照片。
    package struct Card: Codable, Hashable, Sendable, Identifiable {
        package var id: UUID
        package var title: String
        package var subtitle: String
        package var imagePath: String?

        package init(id: UUID, title: String, subtitle: String, imagePath: String?) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.imagePath = imagePath
        }
    }

    /// 一条回忆：标题 + 副标题 + 若干缩略图。
    package struct Memory: Codable, Hashable, Sendable, Identifiable {
        package var id: String
        package var title: String
        package var subtitle: String
        package var imagePaths: [String]

        package init(id: String, title: String, subtitle: String, imagePaths: [String]) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.imagePaths = imagePaths
        }
    }

    /// 影院卡片：热播、最近更新或继续观看。
    package struct CinemaCard: Codable, Hashable, Sendable, Identifiable {
        package var id: String
        package var title: String
        package var subtitle: String
        package var badge: String?
        package var imagePath: String?
        /// 续看进度 0…1；热播条目为 nil。
        package var progress: Double?
        package var sourceName: String?

        package init(id: String,
                     title: String,
                     subtitle: String,
                     badge: String? = nil,
                     imagePath: String? = nil,
                     progress: Double? = nil,
                     sourceName: String? = nil) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.badge = badge
            self.imagePath = imagePath
            self.progress = progress
            self.sourceName = sourceName
        }
    }

    /// 电视一行：频道 + 当前节目 + 时间范围。
    package struct TVRow: Codable, Hashable, Sendable, Identifiable {
        package var id: String
        package var channel: String
        package var program: String
        package var timeRange: String
        package var logoPath: String?
        /// 从直播流抓的一帧画面：小组件里拿它当频道卡的主视觉。
        package var framePath: String?
        /// 当前节目进度 0…1；没有节目单时为 nil。
        package var progress: Double?
        package var nextProgram: String?

        package init(id: String,
                     channel: String,
                     program: String,
                     timeRange: String,
                     logoPath: String? = nil,
                     framePath: String? = nil,
                     progress: Double? = nil,
                     nextProgram: String? = nil) {
            self.id = id
            self.channel = channel
            self.program = program
            self.timeRange = timeRange
            self.logoPath = logoPath
            self.framePath = framePath
            self.progress = progress
            self.nextProgram = nextProgram
        }
    }

    /// 资源更新流的一行。
    package struct ResourceRow: Codable, Hashable, Sendable, Identifiable {
        package var id: String
        package var title: String
        package var subtitle: String
        package var imagePath: String?
        package var sourceName: String
        package var isNew: Bool

        package init(id: String,
                     title: String,
                     subtitle: String,
                     imagePath: String? = nil,
                     sourceName: String,
                     isNew: Bool = false) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.imagePath = imagePath
            self.sourceName = sourceName
            self.isNew = isNew
        }
    }

    /// 站点活跃度：近 7 天更新条数。
    package struct SiteActivity: Codable, Hashable, Sendable, Identifiable {
        package var id: String
        package var name: String
        package var newCount: Int

        package init(id: String, name: String, newCount: Int) {
            self.id = id
            self.name = name
            self.newCount = newCount
        }
    }

    /// 快照生成时间：小组件据此展示「更新于」并决定是否有内容。
    package var generatedAt: Date
    package var totalCount: Int
    package var memories: [Memory]
    package var daily: [Card]
    package var cinema: [CinemaCard]
    package var tv: [TVRow]
    package var resources: [ResourceRow]
    package var sites: [SiteActivity]
    package var cinemaUpdatedAt: Date?
    package var tvUpdatedAt: Date?
    package var resourcesUpdatedAt: Date?

    package init(generatedAt: Date = Date(),
                 totalCount: Int = 0,
                 memories: [Memory] = [],
                 daily: [Card] = [],
                 cinema: [CinemaCard] = [],
                 tv: [TVRow] = [],
                 resources: [ResourceRow] = [],
                 sites: [SiteActivity] = [],
                 cinemaUpdatedAt: Date? = nil,
                 tvUpdatedAt: Date? = nil,
                 resourcesUpdatedAt: Date? = nil) {
        self.generatedAt = generatedAt
        self.totalCount = totalCount
        self.memories = memories
        self.daily = daily
        self.cinema = cinema
        self.tv = tv
        self.resources = resources
        self.sites = sites
        self.cinemaUpdatedAt = cinemaUpdatedAt
        self.tvUpdatedAt = tvUpdatedAt
        self.resourcesUpdatedAt = resourcesUpdatedAt
    }

    /// 旧版本的快照没有影院 / 电视 / 资源字段：缺省即可，不能因为多了几个键就整份读不出来。
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount) ?? 0
        memories = try container.decodeIfPresent([Memory].self, forKey: .memories) ?? []
        daily = try container.decodeIfPresent([Card].self, forKey: .daily) ?? []
        cinema = try container.decodeIfPresent([CinemaCard].self, forKey: .cinema) ?? []
        tv = try container.decodeIfPresent([TVRow].self, forKey: .tv) ?? []
        resources = try container.decodeIfPresent([ResourceRow].self, forKey: .resources) ?? []
        sites = try container.decodeIfPresent([SiteActivity].self, forKey: .sites) ?? []
        cinemaUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .cinemaUpdatedAt)
        tvUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .tvUpdatedAt)
        resourcesUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .resourcesUpdatedAt)
    }

    package var isEmpty: Bool {
        memories.isEmpty && daily.isEmpty && cinema.isEmpty && tv.isEmpty && resources.isEmpty
    }

    package var hasGallery: Bool { !memories.isEmpty || !daily.isEmpty }
    package var hasCinema: Bool { !cinema.isEmpty }
    package var hasTV: Bool { !tv.isEmpty }
    package var hasResources: Bool { !resources.isEmpty || !sites.isEmpty }
}

/// 快照文件的唯一位置：App 写、小组件读，两边共用这一份路径约定。
///
/// 小组件在沙盒里运行，读不到 App 的 Application Support；
/// 所以 App 会把同一份内容同时写到三个地方，小组件按顺序逐个尝试：
/// 1. App Group 容器（沙盒授权的共享目录）；
/// 2. 小组件自己的沙盒容器（macOS 桌面小组件，App 以当前用户身份直接写进去）；
/// 3. App 自己的 Application Support（非沙盒调试时的兜底）。
package enum WidgetFeedStore {
    /// macOS 桌面小组件沿用旧分组；iOS / iPadOS 使用与主 App 共享的新分组。
    package static var appGroupID: String {
        #if os(macOS)
        "group.com.baymax.luma"
        #else
        "group.ai.luma.shared"
        #endif
    }

    package static let widgetBundleID = "com.baymax.luma.widget"

    /// App 自己的 Application Support（非沙盒进程的路径）。
    package static var directoryURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luma", isDirectory: true)
    }

    package static var fileURL: URL {
        directoryURL.appendingPathComponent("WidgetFeed.json", isDirectory: false)
    }

    /// 小组件沙盒容器的同一路径（macOS App 侧直接按绝对路径写入）。
    /// iOS 上没有「当前用户主目录」，返回 nil。
    package static var widgetContainerFileURL: URL? {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers", isDirectory: true)
            .appendingPathComponent(widgetBundleID, isDirectory: true)
            .appendingPathComponent("Data/Library/Application Support/Luma", isDirectory: true)
            .appendingPathComponent("WidgetFeed.json", isDirectory: false)
        #else
        nil
        #endif
    }

    package static var groupContainerFileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("WidgetFeed.json", isDirectory: false)
    }

    /// 读取：多份副本里按文件时间取最新的一份。
    ///
    /// 快照可能同时存在于 App Group / 小组件沙盒容器 / App 自己的目录，
    /// 固定顺序取「第一个能解析的」会读到上一轮没被覆盖的旧副本
    /// （例如这次只写成功了小组件容器），于是小组件显示过期的回忆。
    package static func load() -> WidgetFeed? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var newest: (feed: WidgetFeed, modified: Date)?
        for candidate in allCandidates {
            guard let data = try? Data(contentsOf: candidate),
                  let feed = try? decoder.decode(WidgetFeed.self, from: data) else { continue }
            let modified = (try? candidate.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            // 文件时间早于快照生成时间：这一份是写入过程中的中间态，跳过。
            guard feed.generatedAt <= modified.addingTimeInterval(1) else { continue }
            if let newest, newest.modified >= modified { continue }
            newest = (feed, modified)
        }
        return newest?.feed
    }

    /// 小组件里取缩略图：传相对名时按「快照同目录 / WidgetImages」解析。
    /// 传绝对路径时原样返回（非沙盒进程调试时仍可直接读盘）。
    package static func imageURL(named name: String) -> URL? {
        if name.hasPrefix("/") { return URL(fileURLWithPath: name) }
        for base in allCandidates {
            let url = base.deletingLastPathComponent()
                .appendingPathComponent(imagesFolderName, isDirectory: true)
                .appendingPathComponent(name, isDirectory: false)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    package static let imagesFolderName = "WidgetImages"

    /// 读写共用同一张副本列表，顺序一致才谈得上「取最新」。
    private static var allCandidates: [URL] {
        var urls: [URL] = []
        if let group = groupContainerFileURL { urls.append(group) }
        if let widget = widgetContainerFileURL { urls.append(widget) }
        #if os(iOS) && targetEnvironment(simulator)
        // 模拟器上没有开发者团队，App Group entitlement 会被签名阶段丢掉；
        // 两个模拟器进程仍能读到同一个绝对路径，用 /tmp 兜底保证本地联调可用。
        urls.append(URL(fileURLWithPath: "/tmp/luma-widget/WidgetFeed.json"))
        #endif
        urls.append(fileURL)
        return urls
    }

    @discardableResult
    package static func save(_ feed: WidgetFeed, images: [String: Data] = [:]) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(feed) else { return false }
        var wrote = false
        for url in allCandidates {
            do {
                let directory = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory,
                                                        withIntermediateDirectories: true)
                let folder = directory.appendingPathComponent(imagesFolderName, isDirectory: true)
                // 先落图片、最后落 feed：任何时刻读到的 feed 都指向已经存在的图片，
                // 不会出现「有列表、图全是灰块」的中间态。
                if !images.isEmpty {
                    try FileManager.default.createDirectory(at: folder,
                                                            withIntermediateDirectories: true)
                    for (name, bytes) in images {
                        try bytes.write(to: folder.appendingPathComponent(name, isDirectory: false),
                                        options: .atomic)
                    }
                }
                try data.write(to: url, options: .atomic)
                removeStaleImages(in: folder, keeping: Set(images.keys))
                wrote = true
            } catch {
                continue
            }
        }
        return wrote
    }

    /// 清掉上一轮的缩略图：快照是整体替换的，旧图不会再被引用。
    private static func removeStaleImages(in folder: URL, keeping names: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where !names.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}