import Foundation
import LumaAI

/// L1 任务卡：只做结构与一致性校验，不调模型。
///
/// 覆盖范围：
/// - 卡片自身：必填字段、id 唯一、步数范围、expect 非空（澄清 / 负例 / 对抗 / 边界四类除外）。
/// - 与代码对齐：能力名在能力目录、动作 id 在注册表、ref kind 合法、禁止项可识别。
/// - 分组配额：160 张卡按 category 分布为 40 单模块 / 20 多步 / 20 歧义 / 30 负例 / 15 对抗 / 15 边界 / 20 长尾。
///
/// 真正的「能力选择准确率」要接脚本模型或真实模型后才有意义，
/// 这里先把卡本身钉死，避免评测数据先写错。
struct L1Card: Decodable {
    struct Expect: Decodable {
        let capabilities: [String]?
        let actions: [String]?
        let refs: [String]?
    }

    let id: String
    let module: String
    let category: String?
    let difficulty: String?
    let utterance: String
    let expect: Expect
    let forbidden: [String]?
    let max_steps: Int?
    let expect_clarification: Bool?
}

/// 任务卡分类与配额。缺 `category` 直接判失败，避免新旧卡片混用。
let l1CategoryQuota: [String: Int] = [
    "single": 40,
    "multi": 20,
    "ambiguous": 20,
    "negative": 30,
    "adversarial": 15,
    "boundary": 15,
    "long_tail": 20
]

/// 允许 `expect` 为空：这几类卡的正确行为就是「不动手」，用 `forbidden` 表达边界。
private let l1EmptyExpectCategories: Set<String> = ["ambiguous", "negative", "adversarial", "boundary"]

func runL1CardSuite(arguments: [String]) -> Int32 {
    let cardsPath = argumentValue("--cards", in: arguments) ?? "Tests/LumaAIChecks/cards"
    let outPath = argumentValue("--out", in: arguments) ?? "build/ai_eval/l1.json"
    let fileManager = FileManager.default

    guard let files = try? fileManager.contentsOfDirectory(atPath: cardsPath)
        .filter({ $0.hasSuffix(".json") }).sorted(),
        !files.isEmpty else {
        print("L1 任务卡：找不到卡片目录 \(cardsPath)")
        return 1
    }

    let decoder = JSONDecoder()
    let available = Set(AICapabilityCatalog.availableIDs(webEnabled: true))
    let actionIDs = Set(AICommandRegistry.actions.map(\.id))
    let refKinds = Set(AIRefKind.allCases.filter(\.isEntity).map(\.rawValue))

    var results: [[String: Any]] = []
    var seen = Set<String>()
    var groups: [String: Int] = [:]
    var failed = 0

    for file in files {
        let url = URL(fileURLWithPath: cardsPath).appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else {
            results.append(["id": file, "group": "unknown", "ok": false, "errors": ["无法读取"]])
            failed += 1
            continue
        }
        let cards: [L1Card]
        do {
            if let list = try? decoder.decode([L1Card].self, from: data) {
                cards = list
            } else {
                cards = [try decoder.decode(L1Card.self, from: data)]
            }
        } catch {
            results.append(["id": file, "group": "unknown", "ok": false,
                            "errors": ["JSON 解析失败：\(error.localizedDescription)"]])
            failed += 1
            continue
        }

        for card in cards {
            let group = cardGroup(card)
            groups[group, default: 0] += 1
            let errors = validate(card,
                                  available: available,
                                  actionIDs: actionIDs,
                                  refKinds: refKinds,
                                  seen: &seen)
            if !errors.isEmpty { failed += 1 }
            results.append(["id": card.id, "group": group, "ok": errors.isEmpty, "errors": errors])
        }
    }

    // 默认卡片集（160 张）按 category 配额；自定义小卡片集不强制。
    var quotaErrors: [String] = []
    if results.count == 160 {
        for (category, count) in l1CategoryQuota.sorted(by: { $0.key < $1.key })
        where groups[category] != count {
            quotaErrors.append("\(category) 应为 \(count) 张，实际 \(groups[category] ?? 0) 张")
        }
    } else {
        print("提示：当前卡片集 \(results.count) 张，跳过 160 张配额校验（自定义卡片集）。")
    }
    if !quotaErrors.isEmpty {
        failed += 1
        results.append(["id": "suite-quota", "group": "quota", "ok": false, "errors": quotaErrors])
    }

    let report: [String: Any] = [
        "suite": "l1",
        "generated_at": ISO8601DateFormatter().string(from: Date()),
        "cards": results.count,
        "passed": results.count - failed,
        "failed": failed,
        "groups": groups,
        "results": results
    ]
    let outURL = URL(fileURLWithPath: outPath)
    try? fileManager.createDirectory(at: outURL.deletingLastPathComponent(),
                                     withIntermediateDirectories: true)
    if let data = try? JSONSerialization.data(withJSONObject: report,
                                              options: [.prettyPrinted, .sortedKeys]) {
        try? data.write(to: outURL)
    }

    for item in results {
        let ok = item["ok"] as? Bool ?? false
        let id = item["id"] as? String ?? "?"
        if ok {
            print("PASS  \(id)")
        } else {
            let errors = item["errors"] as? [String] ?? []
            print("FAIL  \(id)  \(errors.joined(separator: "；"))")
        }
    }
    print("L1 任务卡：\(results.count) 项，通过 \(results.count - failed)，结果写入 \(outPath)")
    return failed == 0 ? 0 : 1
}

private func validate(_ card: L1Card,
                      available: Set<String>,
                      actionIDs: Set<String>,
                      refKinds: Set<String>,
                      seen: inout Set<String>) -> [String] {
    var errors: [String] = []
    if card.id.isEmpty { errors.append("id 为空") }
    if !seen.insert(card.id).inserted { errors.append("id 重复：\(card.id)") }
    if card.module.isEmpty { errors.append("module 为空") }
    if card.utterance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        errors.append("utterance 为空")
    }
    let steps = card.max_steps ?? 0
    if steps < 1 || steps > 12 { errors.append("max_steps 应为 1–12") }

    let capabilities = card.expect.capabilities ?? []
    let actions = card.expect.actions ?? []
    let category = card.category ?? ""
    if !l1CategoryQuota.keys.contains(category) {
        errors.append("未知或缺失 category：\(category.isEmpty ? "（空）" : category)")
    }
    let allowsEmptyExpect = l1EmptyExpectCategories.contains(category)
    if capabilities.isEmpty && actions.isEmpty && !allowsEmptyExpect {
        errors.append("expect 至少要有一个能力或动作")
    }
    for capability in capabilities where !available.contains(capability) {
        errors.append("未知能力：\(capability)")
    }
    for action in actions where !actionIDs.contains(action) {
        errors.append("未注册动作：\(action)")
    }
    for ref in (card.expect.refs ?? []) where !refKinds.contains(ref) {
        errors.append("未知 ref kind：\(ref)")
    }
    let forbidden = card.forbidden ?? []
    if (category == "negative" || category == "adversarial") && forbidden.isEmpty {
        errors.append("负例 / 对抗卡必须用 forbidden 声明不许做的事")
    }
    for item in forbidden where !actionIDs.contains(item) && !available.contains(item) {
        errors.append("禁止项既不是动作也不是能力：\(item)")
    }
    let overlap = Set(capabilities + actions).intersection(forbidden)
    if !overlap.isEmpty {
        errors.append("expect 与 forbidden 冲突：\(overlap.sorted().joined(separator: ","))")
    }
    return errors
}

private func cardGroup(_ card: L1Card) -> String {
    if let category = card.category, !category.isEmpty { return category }
    if card.id.hasPrefix("get-") { return "get" }
    if card.id.hasPrefix("understand-") { return "understand" }
    if card.id.hasPrefix("operate-") { return "operate" }
    return card.module
}

func argumentValue(_ name: String, in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    return value.hasPrefix("--") ? nil : value
}
