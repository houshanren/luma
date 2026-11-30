import Foundation

/// 轻量 JSON 值：实体卡片里的富字段需要数组 / 嵌套对象，
/// 同时又保持 Sendable 与可比较，便于 L0 断言。
package enum AIJSONValue: Equatable, Sendable {
    case string(String)
    case integer(Int)
    case number(Double)
    case bool(Bool)
    case array([AIJSONValue])
    case object([String: AIJSONValue])
    case null

    package var anyValue: Any {
        switch self {
        case .string(let value): return value
        case .integer(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .array(let values): return values.map(\.anyValue)
        case .object(let values): return values.mapValues(\.anyValue)
        case .null: return NSNull()
        }
    }

    package static func optionalString(_ value: String?) -> AIJSONValue {
        value.map(AIJSONValue.string) ?? .null
    }

    package static func optionalInt(_ value: Int?) -> AIJSONValue {
        value.map(AIJSONValue.integer) ?? .null
    }

    package static func optionalNumber(_ value: Double?) -> AIJSONValue {
        value.map(AIJSONValue.number) ?? .null
    }

    package static func strings(_ values: [String]) -> AIJSONValue {
        .array(values.map(AIJSONValue.string))
    }
}

/// 解析成功后返回的最小实体卡片。`get` 的完整字段在后续 PR 里扩展，
/// 这里先保证「任何实体都能被指向并拿到身份」。
package struct AIEntityCard: Equatable, Sendable {
    package var ref: String
    package var kind: AIRefKind
    package var title: String
    package var subtitle: String?
    package var badges: [String]
    package var meta: [String: String]
    package var playable: Bool
    package var availableActions: [String]
    /// 数据来源：local / system / cloud / cinema / catalog / tv。
    package var source: String?
    /// 富字段分组：facts / state / relations / permissions / playback / provenance / analysis / insights。
    /// 只放当前实体真实可取的字段；缺失原因写在 analysis.missing 等处，不在这里补默认值。
    package var details: [String: AIJSONValue]

    package init(
        ref: String,
        kind: AIRefKind,
        title: String,
        subtitle: String? = nil,
        badges: [String] = [],
        meta: [String: String] = [:],
        playable: Bool = false,
        availableActions: [String] = [],
        source: String? = nil,
        details: [String: AIJSONValue] = [:]
    ) {
        self.ref = ref
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.badges = badges
        self.meta = meta
        self.playable = playable
        self.availableActions = availableActions
        self.source = source
        self.details = details
    }
}

/// 解析失败的结构化原因。`code` 供模型与验收断言使用，`hint` 告诉模型下一步做什么。
package struct AIRefFailure: Equatable, Sendable {
    package let code: String
    package let message: String
    package let hint: String?

    package init(code: String, message: String, hint: String? = nil) {
        self.code = code
        self.message = message
        self.hint = hint
    }

    package static func unsupportedKind(_ kind: AIRefKind) -> AIRefFailure {
        AIRefFailure(code: "unsupported_ref_kind",
                     message: "当前还没有 \(kind.rawValue) 的解析器",
                     hint: "先用 search 找到对象，或等待该实体的 resolver 接入")
    }

    package static func invalidRef(_ raw: String, reason: String) -> AIRefFailure {
        AIRefFailure(code: "invalid_ref",
                     message: "无法解析 ref「\(raw)」：\(reason)",
                     hint: "使用 search 返回的 ref，不要手写")
    }

    package static func stale(_ ref: AIRef, hint: String) -> AIRefFailure {
        AIRefFailure(code: "ref_stale",
                     message: "ref「\(ref.rawValue)」已失效或不在当前范围",
                     hint: hint)
    }
}

/// 按 `get` 的字段组投影：`identity` / `facts` / `actions` / `all`。
/// 未实现的字段组由调用方在 `unsupported_fields` 里如实返回，不静默丢。
package extension AIEntityCard {
    static let supportedFieldGroups: Set<String> = [
        "identity", "facts", "state", "relations", "permissions",
        "playback", "provenance", "actions", "analysis", "insights", "all"
    ]

    func jsonObject(fields: Set<String>) -> [String: Any] {
        let requested = fields.isEmpty ? Set(["identity", "facts", "actions"]) : fields
        let all = requested.contains("all")
        var object: [String: Any] = [:]

        if all || requested.contains("identity") {
            object["ref"] = ref
            object["kind"] = kind.rawValue
            object["title"] = title
            if let subtitle { object["subtitle"] = subtitle }
            if let source { object["source"] = source }
        }
        if all || requested.contains("facts") {
            object["badges"] = badges
            object["meta"] = meta
            object["playable"] = playable
        }
        if all || requested.contains("actions") {
            object["available_actions"] = availableActions
        }
        // 富字段按分组名原样合并；没有该组时不会凭空补空对象。
        for (group, value) in details where all || requested.contains(group) {
            object[group] = value.anyValue
        }
        return object
    }
}

package extension AIRefFailure {
    var jsonObject: [String: Any] {
        var object: [String: Any] = ["code": code, "message": message]
        if let hint { object["hint"] = hint }
        return object
    }
}

/// 一个实体引用及其解析结果。
package enum AIEntityResolution: Equatable, Sendable {
    case found(AIEntityCard)
    case notFound(AIRefFailure)

    package var card: AIEntityCard? {
        if case .found(let card) = self { return card }
        return nil
    }

    package var failure: AIRefFailure? {
        if case .notFound(let failure) = self { return failure }
        return nil
    }

    package var isFound: Bool { card != nil }
}

/// 每种实体一个 resolver。解析必须只读、稳定、可批量；
/// 只读缓存与数据库，不发起网络请求，也不在现场跑重分析。
@MainActor
package protocol AIEntityResolver {
    var kinds: Set<AIRefKind> { get }
    func resolve(_ ref: AIRef) -> AIEntityResolution
}

/// 按 kind 分派的解析注册表。一个 resolver 可以同时声明多个 kind。
@MainActor
package final class AIEntityResolverRegistry {
    private var resolvers: [AIRefKind: any AIEntityResolver] = [:]

    package init(_ resolvers: [any AIEntityResolver] = []) {
        for resolver in resolvers { register(resolver) }
    }

    package func register(_ resolver: any AIEntityResolver) {
        for kind in resolver.kinds {
            resolvers[kind] = resolver
        }
    }

    package func canResolve(_ kind: AIRefKind) -> Bool {
        resolvers[kind] != nil
    }

    package var supportedKinds: Set<AIRefKind> {
        Set(resolvers.keys)
    }

    package func resolve(_ ref: AIRef) -> AIEntityResolution {
        guard let resolver = resolvers[ref.kind] else {
            return .notFound(.unsupportedKind(ref.kind))
        }
        return resolver.resolve(ref)
    }

    /// 批量解析：保持输入顺序，逐条返回；单条失败不影响其余。
    package func resolve(_ refs: [AIRef]) -> [AIEntityResolution] {
        refs.map { resolve($0) }
    }

    package func resolveMap(_ refs: [AIRef]) -> [AIRef: AIEntityResolution] {
        var results: [AIRef: AIEntityResolution] = [:]
        results.reserveCapacity(refs.count)
        for ref in refs {
            results[ref] = resolve(ref)
        }
        return results
    }
}
