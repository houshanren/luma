import SwiftUI
import WidgetKit
import LumaDomain

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - 品牌与配色

enum WidgetBrand {
    static let amber = Color(red: 0.96, green: 0.63, blue: 0.25)
    static let coral = Color(red: 0.95, green: 0.40, blue: 0.33)
    static let violet = Color(red: 0.56, green: 0.45, blue: 0.95)
    static let teal = Color(red: 0.22, green: 0.72, blue: 0.68)
    static let inkTop = Color(red: 0.11, green: 0.12, blue: 0.16)
    static let inkBottom = Color(red: 0.05, green: 0.06, blue: 0.08)
}

/// 深色胶片底：四类小组件共用同一套质感，靠右上角的品牌色区分模块。
struct WidgetBackdrop: View {
    var tint: Color

    var body: some View {
        ZStack {
            LinearGradient(colors: [WidgetBrand.inkTop, WidgetBrand.inkBottom],
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)
            RadialGradient(colors: [tint.opacity(0.42), tint.opacity(0.10), .clear],
                           center: .topTrailing,
                           startRadius: 0,
                           endRadius: 210)
            RadialGradient(colors: [Color.black.opacity(0.0), Color.black.opacity(0.35)],
                           center: .center,
                           startRadius: 30,
                           endRadius: 260)
        }
    }
}

extension View {
    func lumaWidgetBackground(_ tint: Color) -> some View {
        containerBackground(for: .widget) {
            WidgetBackdrop(tint: tint)
        }
    }
}

// MARK: - 时间线

struct LumaWidgetEntry: TimelineEntry {
    let date: Date
    let feed: WidgetFeed
}

struct LumaFeedProvider: TimelineProvider {
    /// 每个小组件可以有自己的兜底刷新节奏：电视节目单变化最快，图库最慢。
    var refreshMinutes: Int = 60

    func placeholder(in context: Context) -> LumaWidgetEntry {
        LumaWidgetEntry(date: Date(), feed: .widgetPreview)
    }

    func getSnapshot(in context: Context, completion: @escaping (LumaWidgetEntry) -> Void) {
        completion(LumaWidgetEntry(date: Date(),
                                   feed: WidgetFeedStore.load() ?? .widgetPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LumaWidgetEntry>) -> Void) {
        let feed = WidgetFeedStore.load() ?? WidgetFeed()
        let next = Calendar.current.date(byAdding: .minute, value: refreshMinutes, to: Date())
            ?? Date().addingTimeInterval(TimeInterval(refreshMinutes * 60))
        completion(Timeline(entries: [LumaWidgetEntry(date: Date(), feed: feed)],
                            policy: .after(next)))
    }
}

extension WidgetFeed {
    /// 组件库里的占位内容：没有真实快照时也能看见完整排版。
    static var widgetPreview: WidgetFeed {
        let cinema = [
            CinemaCard(id: "p1", title: "沙丘 2", subtitle: "2024 · 科幻", badge: "8.6",
                       progress: 0.42, sourceName: "拾光影院"),
            CinemaCard(id: "p2", title: "繁花", subtitle: "剧集 · 更新至 30 集", badge: "8.7",
                       sourceName: "拾光影院"),
            CinemaCard(id: "p3", title: "奥本海默", subtitle: "2023 · 传记", badge: "8.9",
                       sourceName: "拾光影院"),
            CinemaCard(id: "p4", title: "三体", subtitle: "剧集 · 全 30 集", badge: "8.7",
                       sourceName: "拾光影院"),
            CinemaCard(id: "p5", title: "长安的荔枝", subtitle: "2025 · 古装", badge: "8.1",
                       sourceName: "拾光影院"),
            CinemaCard(id: "p6", title: "漫长的季节", subtitle: "剧集 · 全 12 集", badge: "9.4",
                       sourceName: "拾光影院")
        ]
        let tv = [
            TVRow(id: "c1", channel: "CCTV-1", program: "新闻联播", timeRange: "19:00-19:30",
                  progress: 0.35, nextProgram: "焦点访谈"),
            TVRow(id: "c2", channel: "CCTV-6", program: "电影：星际穿越", timeRange: "20:15-23:00",
                  progress: 0.18, nextProgram: "今日影评"),
            TVRow(id: "c3", channel: "湖南卫视", program: "综艺现场", timeRange: "20:00-22:00",
                  progress: 0.52, nextProgram: "晚间新闻"),
            TVRow(id: "c4", channel: "凤凰卫视中文台", program: "时事直通车", timeRange: "19:30-20:00",
                  progress: 0.64, nextProgram: "凤凰早班车"),
            TVRow(id: "c5", channel: "CCTV-2 财经", program: "正点财经", timeRange: "15:00-15:30",
                  progress: 0.50, nextProgram: "回家吃饭"),
            TVRow(id: "c6", channel: "都市剧场", program: "繁花 第 18 集", timeRange: "20:30-21:20",
                  progress: 0.26, nextProgram: "深夜剧场")
        ]
        let resources = [
            ResourceRow(id: "r1", title: "十二月图集精选", subtitle: "更新至 24 张",
                        sourceName: "拾光图集", isNew: true),
            ResourceRow(id: "r2", title: "城市夜景合集", subtitle: "更新至 18 张",
                        sourceName: "星河图集", isNew: true),
            ResourceRow(id: "r3", title: "海岸线写真", subtitle: "更新至 12 张",
                        sourceName: "微风图集", isNew: false),
            ResourceRow(id: "r4", title: "冬日人像特辑", subtitle: "更新至 9 张",
                        sourceName: "远山图集", isNew: true),
            ResourceRow(id: "r5", title: "胶片质感街拍", subtitle: "更新至 16 张",
                        sourceName: "拾光图集", isNew: false),
            ResourceRow(id: "r6", title: "山野露营记录", subtitle: "更新至 7 张",
                        sourceName: "星河图集", isNew: true)
        ]
        let sites = [
            SiteActivity(id: "s1", name: "拾光图集", newCount: 12),
            SiteActivity(id: "s2", name: "星河图集", newCount: 7),
            SiteActivity(id: "s3", name: "微风图集", newCount: 3),
            SiteActivity(id: "s4", name: "远山图集", newCount: 1)
        ]
        return WidgetFeed(generatedAt: Date(),
                          totalCount: 1286,
                          memories: [Memory(id: "m1", title: "12 月的回忆", subtitle: "28 张照片",
                                            imagePaths: [])],
                          daily: [],
                          cinema: cinema,
                          tv: tv,
                          resources: resources,
                          sites: sites,
                          cinemaUpdatedAt: Date(),
                          tvUpdatedAt: Date(),
                          resourcesUpdatedAt: Date())
    }
}

// MARK: - 图片

#if canImport(UIKit)
typealias LumaWidgetPlatformImage = UIImage
#else
typealias LumaWidgetPlatformImage = NSImage
#endif

extension Image {
    init(lumaWidgetImage image: LumaWidgetPlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: image)
        #else
        self.init(nsImage: image)
        #endif
    }
}

/// 快照里的图片统一按相对文件名落盘，由 `WidgetFeedStore` 负责在多个候选目录里找。
struct WidgetImage: View {
    var file: String?
    var cornerRadius: CGFloat = 0
    /// 没有图片时用它生成一块稳定的渐变底：同一条内容每次刷新颜色一致，不会闪烁。
    var seed: String = ""

    var body: some View {
        GeometryReader { proxy in
            if let image = Self.load(file) {
                Image(lumaWidgetImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            } else {
                placeholder
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        let colors = Self.placeholderColors(seed)
        return ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if let first = seed.first, !first.isWhitespace {
                Text(String(first))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.38))
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(.white.opacity(0.28))
            }
        }
    }

    private static func placeholderColors(_ seed: String) -> [Color] {
        guard !seed.isEmpty else {
            return [Color.white.opacity(0.06), Color.white.opacity(0.03)]
        }
        let palettes: [[Color]] = [
            [WidgetBrand.amber, WidgetBrand.coral],
            [WidgetBrand.violet, WidgetBrand.coral],
            [WidgetBrand.teal, WidgetBrand.amber],
            [WidgetBrand.coral, WidgetBrand.violet]
        ]
        let hash = seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let picked = palettes[hash % palettes.count]
        return [picked[0].opacity(0.28), picked[1].opacity(0.10), Color.black.opacity(0.42)]
    }

    static func load(_ name: String?) -> LumaWidgetPlatformImage? {
        guard let name, !name.isEmpty else { return nil }
        let path: String
        if name.hasPrefix("/") {
            path = name
        } else {
            guard let url = WidgetFeedStore.imageURL(named: name) else { return nil }
            path = url.path
        }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        #if canImport(UIKit)
        return UIImage(contentsOfFile: path)
        #else
        return NSImage(contentsOfFile: path)
        #endif
    }
}

// MARK: - 小部件

struct WidgetHeader: View {
    var icon: String
    var title: String
    var tint: Color
    var trailing: String?

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
                .shadow(color: tint.opacity(0.8), radius: 4)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
    }
}

struct WidgetEmptyState: View {
    var icon: String
    var text: String

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(.white.opacity(0.35))
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WidgetProgressBar: View {
    var value: Double
    var tint: Color
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.65)],
                                         startPoint: .leading,
                                         endPoint: .trailing))
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
            }
        }
        .frame(height: height)
    }
}

struct WidgetBadge: View {
    var text: String
    var tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.92)))
    }
}

struct WidgetLiveDot: View {
    var tint: Color
    var body: some View {
        Circle()
            .fill(tint)
            .frame(width: 5, height: 5)
            .shadow(color: tint, radius: 3)
    }
}

extension Array {
    subscript(widgetIndex index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}