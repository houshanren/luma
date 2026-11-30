import Foundation
import LumaAI

/// L2 金牌轨迹回放（不调模型）：把每张任务卡的「能力 → 旧工具 → 参数」链路走一遍。
///
/// 它不验证模型选得对不对（那是 L3），而是验证：
/// - 卡片声明的能力 / 动作在代码里真的存在；
/// - `search` 能翻译成真实旧工具，或明确走 Store 直读；
/// - `operate` 的动作能用占位 ref + 合成参数翻译出完整旧工具参数。
///
/// 这一步能挡住「卡片写了但链路不通」的情况，比只校验名字更接近真实执行。
func runL2TrajectorySuite(arguments: [String]) -> Int32 {
    let cardsPath = argumentValue("--cards", in: arguments) ?? "Tests/LumaAIChecks/cards"
    let outPath = argumentValue("--out", in: arguments) ?? "build/ai_eval/l2.json"

    let cards: [L1Card]
    do {
        cards = try loadL1Cards(cardsPath: cardsPath)
    } catch {
        print("L2 金牌轨迹：读取任务卡失败 \(cardsPath)：\(error.localizedDescription)")
        return 1
    }
    guard !cards.isEmpty else {
        print("L2 金牌轨迹：\(cardsPath) 里没有任务卡")
        return 1
    }

    var results: [[String: Any]] = []
    var failed = 0

    for card in cards {
        let steps = trajectory(for: card)
        var errors: [String] = []
        for step in steps where !step.ok {
            errors.append("\(step.capability)/\(step.tool)：\(step.note ?? "失败")")
        }
        if !(card.expect.actions ?? []).isEmpty,
           !steps.contains(where: { $0.capability == "operate" && $0.ok }) {
            errors.append("操作卡没有可执行的 operate 步骤")
        }
        let used = Set(steps.map(\.tool))
        let leaked = (card.forbidden ?? []).filter { used.contains($0) }
        if !leaked.isEmpty {
            errors.append("轨迹命中禁止项：\(leaked.sorted().joined(separator: ","))")
        }
        if !errors.isEmpty { failed += 1 }
        results.append([
            "id": card.id,
            "ok": errors.isEmpty,
            "errors": errors,
            "steps": steps.map(\.json)
        ])
    }

    let report: [String: Any] = [
        "suite": "l2",
        "generated_at": ISO8601DateFormatter().string(from: Date()),
        "cards": results.count,
        "passed": results.count - failed,
        "failed": failed,
        "results": results
    ]
    let fileManager = FileManager.default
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
    print("L2 金牌轨迹：\(results.count) 张，通过 \(results.count - failed)，结果写入 \(outPath)")
    return failed == 0 ? 0 : 1
}

private struct L2Step {
    let capability: String
    let tool: String
    let ok: Bool
    let note: String?

    var json: [String: Any] {
        var payload: [String: Any] = ["capability": capability, "tool": tool, "ok": ok]
        if let note { payload["note"] = note }
        return payload
    }
}

private func trajectory(for card: L1Card) -> [L2Step] {
    var steps: [L2Step] = []
    let refs = card.expect.refs ?? []
    let capabilities = card.expect.capabilities ?? []
    let actions = card.expect.actions ?? []

    // 只回放卡片显式声明的能力：没写 search 的卡不该被强行加一步检索，
    // 否则「关注这个资源条目」这类从上下文直接拿 ref 的任务会被判成链路不通。
    if capabilities.contains("search") {
        let kind = refs.first ?? "photo"
        let calls = AICapabilityRouting.searchCalls(kinds: [kind], sources: [],
                                                    query: card.utterance, limit: 10, offset: 0,
                                                    filters: [:])
        if calls.isEmpty {
            // 图库 / 智能相簿 / 地点 / 场景 / 成果物没有旧列表工具，由 Store 直读。
            let directKinds: Set<String> = ["library", "smart_album", "place", "scene", "artifact"]
            let direct = directKinds.contains(kind)
            steps.append(L2Step(capability: "search",
                                tool: direct ? "store.direct" : "-",
                                ok: direct,
                                note: "kinds=[\(kind)]\(direct ? " 由 Store 直读" : " 无可用翻译")"))
        } else {
            for call in calls {
                steps.append(L2Step(capability: "search", tool: call.toolName, ok: true, note: nil))
            }
        }
    }

    if capabilities.contains("get"), let kind = refs.first, let ref = placeholderRef(kind) {
        steps.append(L2Step(capability: "get", tool: "get",
                            ok: AIRef(rawValue: ref) != nil, note: ref))
    }

    if capabilities.contains("understand"), let kind = refs.first, let ref = placeholderRef(kind) {
        steps.append(L2Step(capability: "understand", tool: "understand",
                            ok: AIRef(rawValue: ref) != nil, note: ref))
    }

    for id in actions {
        guard let descriptor = AICommandRegistry.descriptor(id: id) else {
            steps.append(L2Step(capability: "operate", tool: id, ok: false, note: "未注册动作"))
            continue
        }
        let (targets, args) = operateInputs(for: descriptor, refs: refs)
        let legacy = AICommandRegistry.legacyArguments(descriptor, targets: targets, args: args)
        steps.append(L2Step(capability: "operate",
                            tool: descriptor.isNative ? "native:\(descriptor.id)" : descriptor.toolName,
                            ok: legacy != nil,
                            note: legacy == nil ? "参数翻译失败" : nil))
    }

    return steps
}

/// 为动作合成合法的占位目标与参数；只覆盖任务卡里出现的动作，其余按 requiredArgs 兜底。
private func operateInputs(for descriptor: AICommandDescriptor,
                           refs: [String]) -> ([String], [String: Any]) {
    let photo = placeholderRef("photo")!
    let album = placeholderRef("album")!
    switch descriptor.id {
    case "album.create":
        return ([photo], ["name": "测试相簿"])
    case "album.add", "album.remove":
        return ([photo], ["album_id": album])
    case "photo.rate":
        return ([photo], ["rating": 5])
    case "cinema.state":
        return ([placeholderRef("cinema")!], ["watchlist": true])
    case "app.export.run":
        return ([photo], [:])
    case "library.switch":
        return ([placeholderRef("library")!], [:])
    default:
        let target = refs.first.flatMap(placeholderRef) ?? photo
        var args: [String: Any] = [:]
        for key in descriptor.requiredArgs {
            args[key] = placeholderArg(key)
        }
        return ([target], args)
    }
}

private func placeholderArg(_ key: String) -> Any {
    switch key {
    case "favorite", "hidden": return true
    case "rating": return 5
    case "flag": return "pick"
    case "label": return "red"
    case "keywords": return ["测试"]
    case "title", "name", "new_name", "description": return "测试"
    case "action": return "add"
    case "candidate_id": return "candidate-1"
    case "photo_id": return placeholderRef("photo")!
    case "key": return "grid_columns"
    case "value": return 5
    default: return "测试"
    }
}

func placeholderRef(_ kind: String) -> String? {
    switch kind {
    case "photo": return "photo:11111111-1111-1111-1111-111111111111"
    case "album": return "album:22222222-2222-2222-2222-222222222222"
    case "folder": return "folder:33333333-3333-3333-3333-333333333333"
    case "person": return "person:person-1"
    case "place": return "place:place-1"
    case "scene": return "scene:beach"
    case "cinema": return "cinema:local/entry-1"
    case "series": return "series:local/series-1"
    case "catalog": return "catalog:src-1/item-1"
    case "channel": return "channel:cctv1"
    case "program": return "program:cctv1/20261130T2000"
    case "trip": return "trip:2025-hangzhou"
    case "smart_album": return "smart_album:44444444-4444-4444-4444-444444444444"
    case "artifact": return "artifact:55555555-5555-5555-5555-555555555555"
    case "library": return "library:current"
    case "network_cinema": return "network_cinema:src-1/item-1"
    case "memory": return "memory:2025-hangzhou"
    case "task": return "task:1"
    case "plan": return "plan:1"
    case "note": return "note:preference"
    case "schedule": return "schedule:1"
    case "job": return "job:1"
    case "session": return "session:current"
    case "cloud_mount": return "cloud_mount:nas"
    case "cloud_file": return "cloud_file:nas/a.jpg"
    case "cloud_folder": return "cloud_folder:nas/photos"
    case "catalog_person": return "catalog_person:src-1/person-2"
    case "tv_source": return "tv_source:iptv"
    case "network_cinema_source": return "network_cinema_source:src-1"
    case "cinema_list": return "cinema_list:watchlist"
    case "cinema_scope": return "cinema_scope:local"
    default: return nil
    }
}

/// 读取卡片目录：每个 json 既可以是数组，也可以是单张卡。
func loadL1Cards(cardsPath: String) throws -> [L1Card] {
    let fileManager = FileManager.default
    let files = try fileManager.contentsOfDirectory(atPath: cardsPath)
        .filter { $0.hasSuffix(".json") }
        .sorted()
    let decoder = JSONDecoder()
    var cards: [L1Card] = []
    for file in files {
        let data = try Data(contentsOf: URL(fileURLWithPath: cardsPath).appendingPathComponent(file))
        if let list = try? decoder.decode([L1Card].self, from: data) {
            cards.append(contentsOf: list)
        } else {
            cards.append(try decoder.decode(L1Card.self, from: data))
        }
    }
    return cards
}
