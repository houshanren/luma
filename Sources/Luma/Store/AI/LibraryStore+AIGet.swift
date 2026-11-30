import Foundation
import LumaAI
import LumaDomain

extension LibraryStore {
    /// `get`：按统一 Ref 批量取实体身份与事实。只读缓存与 Store，不跑重分析。
    func getEntitiesTool(_ args: [String: Any]) -> AIToolExecution {
        let rawRefs = AILibraryTools.stringArray(args["refs"])
        guard !rawRefs.isEmpty else {
            return failure("refs 不能为空；先用 search 拿到实体 ref")
        }

        let format = (AILibraryTools.string(args["response_format"]) ?? "normal").lowercased()
        let requestedFields = AILibraryTools.stringArray(args["fields"])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let fields = requestedFields.isEmpty
            ? Self.getFieldGroups(for: format, refCount: rawRefs.count)
            : Set(requestedFields)
        let unsupportedFields = fields
            .subtracting(AIEntityCard.supportedFieldGroups)
            .sorted()

        let registry = aiRefResolver
        var cards: [[String: Any]] = []
        var errors: [[String: Any]] = []
        var photoIDs: [UUID] = []
        let limit = 50
        let selected = Array(rawRefs.prefix(limit))

        for raw in selected {
            guard let ref = AIRef(rawValue: raw) else {
                var error = AIRefFailure.invalidRef(raw, reason: "不是 kind:id 形式").jsonObject
                error["ref"] = raw
                errors.append(error)
                continue
            }
            switch registry.resolve(ref) {
            case .found(let card):
                cards.append(card.jsonObject(fields: fields))
                if card.kind == .photo,
                   let id = UUID(uuidString: ref.components[0]) {
                    photoIDs.append(id)
                }
            case .notFound(let failure):
                var error = failure.jsonObject
                error["ref"] = ref.rawValue
                errors.append(error)
            }
        }

        var payload: [String: Any] = [
            "count": cards.count,
            "cards": cards,
            "errors": errors,
            "response_format": format,
            "fields": fields.sorted()
        ]
        if !unsupportedFields.isEmpty {
            payload["unsupported_fields"] = unsupportedFields
        }
        if rawRefs.count > limit {
            payload["truncated"] = true
            payload["total"] = rawRefs.count
        }

        let summary = errors.isEmpty
            ? "获取 \(cards.count) 个对象"
            : "获取 \(cards.count) 个对象，\(errors.count) 个失败"
        return success(payload, summary: summary, photoIDs: photoIDs)
    }

    private static func getFieldGroups(for format: String, refCount: Int) -> Set<String> {
        switch format {
        case "brief": return ["identity"]
        case "full": return ["all"]
        default:
            // 单条 / 少量对象时默认带上分析与洞察；批量时只给身份、事实与动作，控制 token。
            return refCount <= 3
                ? ["identity", "facts", "state", "relations", "playback", "analysis", "insights", "actions"]
                : ["identity", "facts", "actions"]
        }
    }
}
