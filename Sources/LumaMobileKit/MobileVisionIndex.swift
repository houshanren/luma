#if os(iOS)
import CoreLocation
import Foundation
import LumaDomain
import Photos
import UIKit
import Vision

// MARK: - 四类聚合

/// 本机识别的四类聚合：人物 / 场景 / 地点 / 关键词。
/// 全部在手机上算，不上传原图，也不依赖主机在线。
package enum MobileVisionKind: String, CaseIterable, Identifiable {
    case people
    case scene
    case place
    case keyword

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .people: return "人物"
        case .scene: return "场景"
        case .place: return "地点"
        case .keyword: return "关键词"
        }
    }

    package var symbol: String {
        switch self {
        case .people: return "person.2"
        case .scene: return "leaf"
        case .place: return "mappin.and.ellipse"
        case .keyword: return "number"
        }
    }

    package var hint: String {
        switch self {
        case .people: return "只看画面里有没有人，不认身份；按人数分成单人像与合影。"
        case .scene: return "本机分类模型给每张照片打的场景标签，不上传原图。"
        case .place: return "按拍摄坐标分堆，地名由系统反查；没定位的照片不进来。"
        case .keyword: return "出现两次以上的画面元素，按数量排序。"
        }
    }

    package var emptyTitle: String {
        switch self {
        case .people: return "还没认出人像"
        case .scene: return "还没认出场景"
        case .place: return "还没有带定位的照片"
        case .keyword: return "还没有足够的关键词"
        }
    }

    package var emptyMessage: String {
        switch self {
        case .people: return "本机识别会在有照片后自动跑一遍，人脸只留数量，不留特征。"
        case .scene: return "照片够多、识别跑完后，这里会按海滩、森林、夜景这类标签分组。"
        case .place: return "系统相册里带 GPS 的照片会按拍摄地堆在一起。"
        case .keyword: return "同一个画面元素在两张以上照片里出现，才会收进关键词。"
        }
    }
}

/// 一个聚合分组：同一类标签下的照片，按新到旧排。
package struct MobileVisionGroup: Identifiable, Hashable {
    package let id: String
    package let title: String
    package let assetIDs: [String]

    package var count: Int { assetIDs.count }
}

/// 导轨与聚合页共用的一份结果：分组、总张数、封面。
package struct MobileVisionSummary {
    package let groups: [MobileVisionGroup]
    package let count: Int
    package let cover: MobileLocalAsset?
}

// MARK: - 本机索引

/// 本机视觉索引：缩略图 → Vision 分类 + 人脸检测，结果落盘，下次不再重算。
///
/// 只读相册、只在本机跑；分析在后台队列，不占主线程。
@MainActor
@Observable
package final class MobileVisionIndex {
    package static let shared = MobileVisionIndex()

    package private(set) var isIndexing = false
    package private(set) var analyzedCount = 0
    package private(set) var totalCount = 0
    /// 本机分类模型没跑起来（模拟器上常见）：结果会退化成同一组标签，这时不展示假分组。
    package private(set) var classificationDegraded = false

    private var faceCounts: [String: Int] = [:]
    private var labels: [String: [String]] = [:]
    /// 地点分堆 key → 城市名（系统反查后缓存，避免每次离线都查）。
    private var placeNames: [String: String] = [:]

    private var loaded = false
    private var saveTick = 0
    private var signatureSamples: [String] = []
    /// 一次最多分析这么多张：老库不烤手机，剩下的下次再跑。
    private let analyzeLimit = 800
    private var memo: [MobileVisionKind: (stamp: Int, summary: MobileVisionSummary)] = [:]

    private init() {}

    package var progressText: String? {
        guard isIndexing else { return nil }
        return "本机识别 \(analyzedCount)/\(totalCount)"
    }

    // MARK: 索引

    /// 进图库后调用：没分析过的照片排队跑一遍，已经有的直接复用落盘结果。
    package func indexIfNeeded(library: MobileLocalLibrary) async {
        load()
        guard library.access.canRead, !isIndexing else { return }
        let images = library.archiveSnapshots().filter { !$0.isVideo }
        totalCount = images.count
        let pending = images.prefix(analyzeLimit).filter { labels[$0.id] == nil }
        guard !pending.isEmpty else { return }
        isIndexing = true
        analyzedCount = images.count - pending.count
        for asset in pending {
            if let image = await library.thumbnail(for: asset, pixel: 320) {
                let result = await Self.analyze(image)
                faceCounts[asset.id] = result.faces
                labels[asset.id] = result.labels
                trackSignature(result.labels)
            } else {
                faceCounts[asset.id] = 0
                labels[asset.id] = []
            }
            analyzedCount += 1
            saveTick += 1
            if saveTick % 40 == 0 { save() }
            if analyzedCount % 6 == 0 { await Task.yield() }
        }
        save()
        await resolvePlaces(library: library)
        isIndexing = false
    }

    /// 分类与人脸检测都在后台队列：320px 缩略图足够，一张几十毫秒。
    /// 新版 Swift 接口优先；跑不起来时退回老接口，两边都拿不到标签就标记为降级，不展示假分组。
    nonisolated private static func analyze(_ image: UIImage) async -> (faces: Int, labels: [String]) {
        guard let cgImage = image.cgImage else { return (0, []) }
        return await Task.detached(priority: .utility) {
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            // 人脸：纯 CPU 检测器，模拟器上也跑得动。
            var faceCount = 0
            let faces = VNDetectFaceRectanglesRequest()
            if (try? handler.perform([faces])) != nil {
                faceCount = faces.results?.count ?? 0
            }
            // 分类：优先用新的 Swift 接口；老接口在模拟器上会退化成固定输出。
            var names: [String] = []
            if #available(iOS 18.0, *) {
                if let results = try? await ClassifyImageRequest().perform(on: cgImage) {
                    names = results.filter { $0.confidence >= 0.3 }.prefix(8).map(\.identifier)
                }
            }
            if names.isEmpty {
                let classify = VNClassifyImageRequest()
                classify.usesCPUOnly = true
                if (try? handler.perform([classify])) != nil {
                    names = (classify.results ?? [])
                        .filter { $0.confidence >= 0.32 }
                        .prefix(8)
                        .map(\.identifier)
                }
            }
            return (faceCount, Array(names))
        }.value
    }

    // MARK: 聚合结果

    /// 连续几张的分类结果一字不差，说明模型没真正在跑（模拟器上就这样），别再往下看图了。
    private func trackSignature(_ labels: [String]) {
        guard !classificationDegraded, !labels.isEmpty else { return }
        signatureSamples.append(labels.joined(separator: "|"))
        if signatureSamples.count >= 4, Set(signatureSamples).count == 1 {
            classificationDegraded = true
            save()
        }
    }

    /// 某一类的分组（带缓存）：导轨和聚合页都读这一份。
    package func summary(_ kind: MobileVisionKind, library: MobileLocalLibrary) -> MobileVisionSummary {
        load()
        let stamp = analyzedCount &* 1_000_003 &+ library.total
        if let hit = memo[kind], hit.stamp == stamp { return hit.summary }
        let value = compute(kind, library: library)
        memo[kind] = (stamp, value)
        return value
    }

    private func compute(_ kind: MobileVisionKind, library: MobileLocalLibrary) -> MobileVisionSummary {
        let assets = library.archiveSnapshots().filter { !$0.isVideo }
        let groups: [MobileVisionGroup]
        switch kind {
        case .people:
            let single = assets.compactMap { asset in
                faceCounts[asset.id] == 1 ? asset.id : nil
            }
            let group = assets.compactMap { asset in
                (faceCounts[asset.id] ?? 0) >= 2 ? asset.id : nil
            }
            groups = [
                MobileVisionGroup(id: "people.single", title: "单人像", assetIDs: single),
                MobileVisionGroup(id: "people.group", title: "合影", assetIDs: group)
            ].filter { !$0.assetIDs.isEmpty }
        case .scene:
            groups = classificationDegraded ? [] : labelGroups(assets: assets, onlyIn: Self.sceneLexicon, minCount: 1, limit: 12)
        case .keyword:
            groups = classificationDegraded ? [] : labelGroups(assets: assets, onlyIn: nil, minCount: 2, limit: 16)
        case .place:
            groups = placeGroups(assets)
        }
        let ids = Set(groups.flatMap(\.assetIDs))
        let cover = assets.first { ids.contains($0.id) }
        return MobileVisionSummary(groups: groups, count: ids.count, cover: cover)
    }

    private struct Bucket {
        let title: String
        var ids: [String] = []
    }

    private func labelGroups(assets: [MobileLocalAsset],
                             onlyIn allowed: Set<String>?,
                             minCount: Int,
                             limit: Int) -> [MobileVisionGroup] {
        var buckets: [String: Bucket] = [:]
        for asset in assets {
            guard let names = labels[asset.id] else { continue }
            for name in names {
                if let allowed, !allowed.contains(name) { continue }
                buckets[name, default: Bucket(title: Self.displayName(for: name))].ids.append(asset.id)
            }
        }
        return buckets
            .filter { $0.value.ids.count >= minCount }
            .sorted {
                $0.value.ids.count == $1.value.ids.count
                    ? $0.key < $1.key
                    : $0.value.ids.count > $1.value.ids.count
            }
            .prefix(limit)
            .map { MobileVisionGroup(id: "label.\($0.key)", title: $0.value.title, assetIDs: $0.value.ids) }
    }

    /// 地点按约 11km 的格子分堆：同一个城区聚在一起，不会一条街一堆。
    private func placeGroups(_ assets: [MobileLocalAsset]) -> [MobileVisionGroup] {
        var buckets: [String: [String]] = [:]
        for asset in assets {
            guard let lat = asset.latitude, let lon = asset.longitude else { continue }
            let key = String(format: "%.1f,%.1f", lat, lon)
            buckets[key, default: []].append(asset.id)
        }
        return buckets
            .sorted { $0.value.count > $1.value.count }
            .map {
                MobileVisionGroup(id: "place.\($0.key)",
                                  title: placeNames[$0.key] ?? "位置 \($0.key)",
                                  assetIDs: $0.value)
            }
    }

    /// 给还没名字的地点堆反查城市名：最多查 6 个，失败就退回坐标。
    package func resolvePlaces(library: MobileLocalLibrary) async {
        let assets = library.archiveSnapshots()
        var keys: [String] = []
        for asset in assets {
            guard let lat = asset.latitude, let lon = asset.longitude else { continue }
            let key = String(format: "%.1f,%.1f", lat, lon)
            if placeNames[key] == nil, !keys.contains(key) { keys.append(key) }
        }
        guard !keys.isEmpty else { return }
        let geocoder = CLGeocoder()
        for key in keys.prefix(6) {
            let parts = key.split(separator: ",")
            guard parts.count == 2,
                  let lat = Double(parts[0]), let lon = Double(parts[1]) else { continue }
            let placemarks = try? await geocoder.reverseGeocodeLocation(
                CLLocation(latitude: lat, longitude: lon))
            if let place = placemarks?.first {
                placeNames[key] = place.locality ?? place.administrativeArea ?? place.name ?? "位置 \(key)"
            } else {
                placeNames[key] = "位置 \(key)"
            }
            save()
            memo[.place] = nil
        }
    }

    // MARK: 落盘

    private struct Store: Codable {
        var faces: [String: Int] = [:]
        var labels: [String: [String]] = [:]
        var places: [String: String] = [:]
        var degraded: Bool = false
    }

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LumaMobile", isDirectory: true)
            .appendingPathComponent("vision.json")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let store = try? JSONDecoder().decode(Store.self, from: data) else { return }
        faceCounts = store.faces
        labels = store.labels
        placeNames = store.places
        classificationDegraded = store.degraded
        analyzedCount = labels.count
    }

    private func save() {
        let store = Store(faces: faceCounts, labels: labels, places: placeNames,
                          degraded: classificationDegraded)
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: 词表

    /// Vision 的标识符是英文，这里翻成中文；没收录的直接显示原词。
    package static func displayName(for identifier: String) -> String {
        if let hit = lexicon[identifier] { return hit }
        return identifier.replacingOccurrences(of: "_", with: " ")
    }

    private static let sceneLexicon: Set<String> = [
        "beach", "ocean", "sea", "lake", "river", "waterfall", "mountain", "hill",
        "forest", "tree", "grass", "flower", "garden", "sky", "cloud", "sunset",
        "sunrise", "night", "star", "snow", "desert", "field", "city", "street",
        "building", "house", "car", "bicycle", "food", "drink", "coffee", "cake",
        "cat", "dog", "bird", "horse", "animal", "wedding", "concert", "party",
        "indoor", "room", "kitchen", "office", "sports", "swimming", "boat",
        "train", "airplane", "bridge", "park", "museum", "temple", "church",
        "castle", "tower", "fire", "water", "stage", "painting", "sculpture"
    ]

    private static let lexicon: [String: String] = [
        "beach": "海滩", "ocean": "大海", "sea": "海洋", "lake": "湖泊",
        "river": "河流", "waterfall": "瀑布", "mountain": "山", "hill": "山丘",
        "forest": "森林", "tree": "树", "grass": "草地", "flower": "花",
        "garden": "花园", "sky": "天空", "cloud": "云", "sunset": "日落",
        "sunrise": "日出", "night": "夜色", "star": "星空", "snow": "雪",
        "desert": "沙漠", "field": "田野", "city": "城市", "street": "街道",
        "building": "建筑", "house": "房子", "car": "汽车", "bicycle": "自行车",
        "food": "美食", "drink": "饮品", "coffee": "咖啡", "cake": "蛋糕",
        "cat": "猫", "dog": "狗", "bird": "鸟", "horse": "马", "animal": "动物",
        "person": "人", "people": "人群", "portrait": "人像", "child": "孩子",
        "wedding": "婚礼", "concert": "演唱会", "party": "聚会", "crowd": "人群",
        "indoor": "室内", "room": "房间", "kitchen": "厨房", "bathroom": "浴室",
        "bedroom": "卧室", "office": "办公室", "computer": "电脑", "phone": "手机",
        "book": "书本", "art": "艺术", "painting": "画作", "sculpture": "雕塑",
        "sports": "运动", "swimming": "游泳", "music": "音乐", "camera": "相机",
        "stage": "舞台", "light": "灯光", "fire": "火焰", "water": "水",
        "boat": "船", "train": "火车", "airplane": "飞机", "bridge": "桥",
        "park": "公园", "museum": "博物馆", "temple": "寺庙", "church": "教堂",
        "castle": "城堡", "tower": "塔", "screenshot": "截图"
    ]
}

#endif
