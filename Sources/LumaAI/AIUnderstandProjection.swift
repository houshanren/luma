import Foundation

/// `understand` 的一条证据：某个 ref 的哪个字段、取到什么值、来自哪里。
package struct AIEvidence: Equatable, Sendable {
    package var ref: String
    package var field: String
    package var value: String
    package var source: String
    package var updatedAt: String?

    package init(ref: String,
                 field: String,
                 value: String,
                 source: String,
                 updatedAt: String? = nil) {
        self.ref = ref
        self.field = field
        self.value = value
        self.source = source
        self.updatedAt = updatedAt
    }

    package var jsonObject: [String: Any] {
        var object: [String: Any] = [
            "ref": ref,
            "field": field,
            "value": value,
            "source": source
        ]
        if let updatedAt { object["updated_at"] = updatedAt }
        return object
    }
}

/// 画像里的一条关系：同行人物、常去地点等。
package struct AIUnderstandRelation: Equatable, Sendable {
    package var kind: String
    package var ref: String?
    package var label: String
    package var count: Int

    package init(kind: String, ref: String? = nil, label: String, count: Int) {
        self.kind = kind
        self.ref = ref
        self.label = label
        self.count = count
    }

    package var jsonObject: [String: Any] {
        var object: [String: Any] = ["kind": kind, "label": label, "count": count]
        if let ref { object["ref"] = ref }
        return object
    }
}

/// 数值聚合：照片数、活跃年份等。
package struct AIUnderstandAggregate: Equatable, Sendable {
    package var name: String
    package var value: Double
    package var unit: String

    package init(name: String, value: Double, unit: String) {
        self.name = name
        self.value = value
        self.unit = unit
    }

    package var jsonObject: [String: Any] {
        ["name": name, "value": value, "unit": unit]
    }
}

/// 语义结论：只给标签与可信度，并带上支撑它的证据 ref。
package struct AIUnderstandSemantic: Equatable, Sendable {
    package var label: String
    package var confidence: Double
    package var evidenceRefs: [String]

    package init(label: String, confidence: Double, evidenceRefs: [String]) {
        self.label = label
        self.confidence = confidence
        self.evidenceRefs = evidenceRefs
    }

    package var jsonObject: [String: Any] {
        ["label": label, "confidence": confidence, "evidence_refs": evidenceRefs]
    }
}

/// 诊断：为什么是这样，以及下一步能做什么（只读或需审批的 operate）。
package struct AIUnderstandDiagnosis: Equatable, Sendable {
    package var cause: String
    package var evidenceRefs: [String]
    package var nextAction: String

    package init(cause: String, evidenceRefs: [String], nextAction: String) {
        self.cause = cause
        self.evidenceRefs = evidenceRefs
        self.nextAction = nextAction
    }

    package var jsonObject: [String: Any] {
        ["cause": cause, "evidence_refs": evidenceRefs, "next_action": nextAction]
    }
}

/// 对象能做什么：是否可播放、有哪些动作、需要什么权限。
package struct AIUnderstandCapabilities: Equatable, Sendable {
    package var playable: Bool
    package var actions: [String]
    package var permissions: [String]

    package init(playable: Bool = false,
                 actions: [String] = [],
                 permissions: [String] = []) {
        self.playable = playable
        self.actions = actions
        self.permissions = permissions
    }

    package var jsonObject: [String: Any] {
        ["playable": playable, "actions": actions, "permissions": permissions]
    }
}

/// `understand` 的返回卡：结论 + 证据 + 聚合 + 诊断。
/// 没有证据时不允许输出结论，统一走 `insufficient`。
package struct AIUnderstandCard: Equatable, Sendable {
    package var ref: String
    package var summary: String
    package var relations: [AIUnderstandRelation]
    package var aggregates: [AIUnderstandAggregate]
    package var semantic: [AIUnderstandSemantic]
    package var capabilities: AIUnderstandCapabilities
    package var diagnosis: [AIUnderstandDiagnosis]
    package var evidence: [AIEvidence]
    package var confidence: Double
    package var freshness: [String: String]
    package var insufficient: Bool

    package init(ref: String,
                 summary: String,
                 relations: [AIUnderstandRelation] = [],
                 aggregates: [AIUnderstandAggregate] = [],
                 semantic: [AIUnderstandSemantic] = [],
                 capabilities: AIUnderstandCapabilities = AIUnderstandCapabilities(),
                 diagnosis: [AIUnderstandDiagnosis] = [],
                 evidence: [AIEvidence] = [],
                 confidence: Double = 0,
                 freshness: [String: String] = [:],
                 insufficient: Bool = false) {
        self.ref = ref
        self.summary = summary
        self.relations = relations
        self.aggregates = aggregates
        self.semantic = semantic
        self.capabilities = capabilities
        self.diagnosis = diagnosis
        self.evidence = evidence
        self.confidence = confidence
        self.freshness = freshness
        self.insufficient = insufficient
    }

    /// 没有足够证据时的唯一合法返回：不编结论。
    package static func insufficient(ref: String, message: String) -> AIUnderstandCard {
        AIUnderstandCard(ref: ref, summary: message, insufficient: true)
    }

    /// 支持的方面：只返回调用方要的部分，`ref` / `confidence` / `evidence` 始终保留。
    package static let supportedAspects: Set<String> = [
        "summary", "relations", "aggregates", "semantic", "capabilities", "diagnosis"
    ]

    /// `brief` 只给 summary 与证据摘要；`full` 带全部聚合与语义。
    /// `aspects` 非空时按它裁剪；缺省返回全部已实现方面。
    package func jsonObject(brief: Bool, aspects: Set<String> = []) -> [String: Any] {
        let requested = aspects.isEmpty ? Self.supportedAspects : aspects
        var object: [String: Any] = ["ref": ref, "confidence": confidence]
        if insufficient {
            object["summary"] = summary
            object["insufficient_evidence"] = true
            object["code"] = "insufficient_evidence"
            return object
        }
        if requested.contains("summary") { object["summary"] = summary }
        if requested.contains("capabilities") { object["capabilities"] = capabilities.jsonObject }
        object["evidence"] = evidence.map(\.jsonObject)
        if requested.contains("diagnosis"), !diagnosis.isEmpty {
            object["diagnosis"] = diagnosis.map(\.jsonObject)
        }
        if !freshness.isEmpty {
            object["freshness"] = freshness
        }
        guard !brief else { return object }
        if requested.contains("relations") { object["relations"] = relations.map(\.jsonObject) }
        if requested.contains("aggregates") { object["aggregates"] = aggregates.map(\.jsonObject) }
        if requested.contains("semantic") { object["semantic"] = semantic.map(\.jsonObject) }
        return object
    }
}
