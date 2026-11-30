import Foundation

/// 统一实体引用：`kind:component/component`。
/// 规则见 docs/ai/luma-ai-capability-architecture-2026-11.md 5.1：
/// 稳定优先、短期序号只用于展示、跨库拒绝、不暴露绝对路径与密钥。
package enum AIRefKind: String, CaseIterable, Codable, Sendable {
    case photo
    case album
    case folder
    case person
    case place
    case scene

    case cinema
    case series
    case catalog
    case networkCinema = "network_cinema"

    case channel
    case program
    case trip
    case memory

    case smartAlbum = "smart_album"
    case cinemaScope = "cinema_scope"
    case cinemaList = "cinema_list"
    case catalogSource = "catalog_source"
    case catalogPerson = "catalog_person"
    case networkCinemaSource = "network_cinema_source"
    case tvSource = "tv_source"

    case cloudMount = "cloud_mount"
    case cloudFile = "cloud_file"
    case cloudFolder = "cloud_folder"

    case artifact
    case task
    case plan
    case note
    case schedule
    case job
    case session
    case library

    /// 外部网页 / 媒体；不是可 `get` 的实体。
    case url
    /// 短期搜索结果序号；带 TTL，只用于展示。
    case result

    /// 是否为「实体」：`url` 与 `result` 是引用，但不走实体卡片。
    package var isEntity: Bool { self != .url && self != .result }
}

/// 一个稳定的实体引用。解析后每个组件都是已解码的原始值。
package struct AIRef: Hashable, Codable, Sendable, CustomStringConvertible {
    package let kind: AIRefKind
    package let components: [String]

    package init?(kind: AIRefKind, components: [String]) {
        let cleaned = components.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !cleaned.isEmpty, cleaned.allSatisfy({ !$0.isEmpty }) else { return nil }
        self.kind = kind
        self.components = cleaned
    }

    /// 解析 `kind:component/component`。组件按 `/` 切分后逐个百分号解码；
    /// `url` 例外，冒号后的整段原样保留，避免把 `https://` 拆坏。
    package init?(rawValue: String) {
        guard let colon = rawValue.firstIndex(of: ":") else { return nil }
        let prefix = String(rawValue[..<colon])
        guard let kind = AIRefKind(rawValue: prefix) else { return nil }
        let rest = String(rawValue[rawValue.index(after: colon)...])
        guard !rest.isEmpty else { return nil }

        if kind == .url {
            self.init(kind: kind, components: [rest])
            return
        }

        let parts = rest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        let decoded = parts.map { $0.removingPercentEncoding ?? $0 }
        self.init(kind: kind, components: decoded)
    }

    package var rawValue: String {
        if kind == .url {
            return "\(kind.rawValue):\(components.joined(separator: "/"))"
        }
        let encoded = components.map(Self.encodeComponent)
        return "\(kind.rawValue):\(encoded.joined(separator: "/"))"
    }

    package var description: String { rawValue }

    /// 单组件 ref 的主 ID；多组件 ref 返回第一段。
    package var primaryID: String? { components.first }

    package var uuid: UUID? {
        guard components.count == 1 else { return nil }
        return UUID(uuidString: components[0])
    }

    // MARK: - 便捷构造

    package static func photo(_ id: UUID) -> AIRef {
        AIRef(kind: .photo, components: [id.uuidString])!
    }

    package static func album(_ id: UUID) -> AIRef {
        AIRef(kind: .album, components: [id.uuidString])!
    }

    package static func folder(_ id: UUID) -> AIRef {
        AIRef(kind: .folder, components: [id.uuidString])!
    }

    /// 影院条目的稳定键由「作用域 + 条目 UUID」组成。
    package static func cinema(scope: String, entry: UUID) -> AIRef {
        AIRef(kind: .cinema, components: [scope, entry.uuidString])!
    }

    /// 剧集聚合的稳定键由「作用域 + 剧集 ID」组成；`scope` 为空时退化成单组件，
    /// 解析时会在当前作用域内查找。
    package static func series(scope: String?, id: String) -> AIRef {
        AIRef(kind: .series, components: scope.map { [$0, id] } ?? [id])!
    }

    package static func catalog(source: UUID, item: String) -> AIRef {
        AIRef(kind: .catalog, components: [source.uuidString, item])!
    }

    package static func channel(_ id: String) -> AIRef {
        AIRef(kind: .channel, components: [id])!
    }

    package static func person(_ id: String) -> AIRef {
        AIRef(kind: .person, components: [id])!
    }

    package static func scene(_ id: String) -> AIRef {
        AIRef(kind: .scene, components: [id])!
    }

    package static func smartAlbum(_ id: UUID) -> AIRef {
        AIRef(kind: .smartAlbum, components: [id.uuidString])!
    }

    package static func trip(_ id: String) -> AIRef {
        AIRef(kind: .trip, components: [id])!
    }

    package static func memory(_ id: String) -> AIRef {
        AIRef(kind: .memory, components: [id])!
    }

    package static func cinemaScope(_ token: String) -> AIRef {
        AIRef(kind: .cinemaScope, components: [token])!
    }

    package static func cinemaList(_ id: UUID) -> AIRef {
        AIRef(kind: .cinemaList, components: [id.uuidString])!
    }

    package static func catalogSource(_ id: UUID) -> AIRef {
        AIRef(kind: .catalogSource, components: [id.uuidString])!
    }

    package static func tvSource(_ id: UUID) -> AIRef {
        AIRef(kind: .tvSource, components: [id.uuidString])!
    }

    package static func cloudMount(_ id: UUID) -> AIRef {
        AIRef(kind: .cloudMount, components: [id.uuidString])!
    }

    package static func cloudFile(mount: UUID, path: String) -> AIRef {
        AIRef(kind: .cloudFile, components: [mount.uuidString, path])!
    }

    package static func cloudFolder(mount: UUID, path: String) -> AIRef {
        AIRef(kind: .cloudFolder, components: [mount.uuidString, path])!
    }

    package static func place(_ id: String) -> AIRef {
        AIRef(kind: .place, components: [id])!
    }

    package static func networkCinema(source: UUID, item: String) -> AIRef {
        AIRef(kind: .networkCinema, components: [source.uuidString, item])!
    }

    package static func networkCinemaSource(_ id: UUID) -> AIRef {
        AIRef(kind: .networkCinemaSource, components: [id.uuidString])!
    }

    package static func catalogPerson(_ id: String) -> AIRef {
        AIRef(kind: .catalogPerson, components: [id])!
    }

    package static func artifact(_ id: UUID) -> AIRef {
        AIRef(kind: .artifact, components: [id.uuidString])!
    }

    package static func task(_ id: UUID) -> AIRef {
        AIRef(kind: .task, components: [id.uuidString])!
    }

    package static func plan(_ id: UUID) -> AIRef {
        AIRef(kind: .plan, components: [id.uuidString])!
    }

    package static func note(_ id: UUID) -> AIRef {
        AIRef(kind: .note, components: [id.uuidString])!
    }

    package static func schedule(_ id: UUID) -> AIRef {
        AIRef(kind: .schedule, components: [id.uuidString])!
    }

    package static func job(_ id: UUID) -> AIRef {
        AIRef(kind: .job, components: [id.uuidString])!
    }

    package static func session(_ id: String = "current") -> AIRef {
        AIRef(kind: .session, components: [id])!
    }

    package static func library(_ id: String = "current") -> AIRef {
        AIRef(kind: .library, components: [id])!
    }

    package static func program(channel: String, start: Date) -> AIRef {
        AIRef(kind: .program, components: [channel, Self.timestamp(start)])!
    }

    // MARK: - 时间戳

    package static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    package static func date(fromTimestamp value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    // MARK: - 编码

    /// 只保留 RFC 3986 的非保留字符；斜杠、空格、中文都会被编码，
    /// 保证一个组件不会在 ref 里被拆成两段。
    private static let allowedComponentCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func encodeComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: allowedComponentCharacters) ?? value
    }
}
