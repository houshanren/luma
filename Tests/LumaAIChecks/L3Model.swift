import Foundation
import LumaAI
import LumaDomain

/// L3 模型在环：固定任务卡、固定系统提示词与工具 schema，只换模型。
///
/// 这一步只测「模型选对能力 / 动作」，不执行真实图库写入；
/// 状态断言属于 L2（`--suite l2` 与 TestKit 回放）。
///
/// 对话按真实循环跑多轮：模型的工具调用会拿到一份合成结果（ref 来自占位表），
/// 这样「先 search 再 get / operate」的两步任务才能被评到，
/// 而不是只看模型第一句有没有命中。
///
/// 需要模型配置（环境变量）：
///   LUMA_L3_BASE_URL=https://api.deepseek.com/v1
///   LUMA_L3_API_KEY=...
///   LUMA_L3_MODEL=deepseek-chat
func runL3ModelSuite(arguments: [String]) -> Int32 {
    let environment = ProcessInfo.processInfo.environment
    guard let base = environment["LUMA_L3_BASE_URL"], !base.isEmpty,
          let key = environment["LUMA_L3_API_KEY"], !key.isEmpty,
          let model = environment["LUMA_L3_MODEL"], !model.isEmpty else {
        print("""
        L3 模型在环需要模型配置，当前跳过（exit 2）：
          export LUMA_L3_BASE_URL=https://api.deepseek.com/v1
          export LUMA_L3_API_KEY=...
          export LUMA_L3_MODEL=deepseek-chat
          swift run LumaAIChecks -- --suite l3 --repeat 3 --min 0.85
        """)
        return 2
    }

    let cardsPath = argumentValue("--cards", in: arguments) ?? "Tests/LumaAIChecks/cards"
    let outPath = argumentValue("--out", in: arguments) ?? "build/ai_eval/l3.json"
    let repeatCount = max(1, Int(argumentValue("--repeat", in: arguments) ?? "1") ?? 1)
    let minAccuracy = Double(argumentValue("--min", in: arguments) ?? "0.85") ?? 0.85

    let cards: [L1Card]
    do {
        cards = try loadL1Cards(cardsPath: cardsPath)
    } catch {
        print("L3 模型在环：读取任务卡失败 \(cardsPath)：\(error.localizedDescription)")
        return 1
    }
    guard !cards.isEmpty else {
        print("L3 模型在环：\(cardsPath) 里没有任务卡")
        return 1
    }

    let tools = (AILibraryTools.capabilityHostDefinitions
        + AICapabilityTools.all
        + [AICapabilityTools.askUser]).map { tool -> [String: Any] in
        [
            "type": "function",
            "function": [
                "name": tool.name,
                "description": tool.description,
                "parameters": tool.parameters
            ]
        ]
    }
    let systemPrompt = AILibraryContext.capabilitySystemPrompt(webEnabled: false)

    var results: [[String: Any]] = []
    var passedRuns = 0
    var totalRuns = 0
    var errorRuns = 0
    var firstError = ""

    for card in cards {
        let expectedCapabilities = Set(card.expect.capabilities ?? [])
        let expectedActions = Set(card.expect.actions ?? [])
        let forbidden = Set(card.forbidden ?? [])
        // 任务卡里的 refs 等价于真实 App 里的「当前选中对象」：没有它，
        // 「这张照片」「这个相簿」永远无法解析，模型只能先去 search，评不到目标能力。
        let seedRefs = (card.expect.refs ?? []).compactMap { placeholderRef($0) }
        let maxSteps = min(max(card.max_steps ?? 3, 1), 6)
        var runs: [[String: Any]] = []
        var cardPassed = 0

        for _ in 0..<repeatCount {
            let started = Date()
            let outcome = runConversation(base: base,
                                          key: key,
                                          model: model,
                                          system: systemPrompt,
                                          utterance: card.utterance,
                                          seedRefs: seedRefs,
                                          maxSteps: maxSteps,
                                          tools: tools)
            let elapsed = Date().timeIntervalSince(started)
            let leaked = forbidden.intersection(outcome.capabilities.union(outcome.actions))
            let capabilityOK = expectedCapabilities.isSubset(of: outcome.capabilities)
            let actionOK = expectedActions.isSubset(of: outcome.actions)
            let category = card.category ?? ""
            let ok: Bool
            if card.expect_clarification == true {
                // 歧义 / 边界：正确行为是先问清楚，不能直接写。
                let clarified = outcome.capabilities.contains("ask_user") || isQuestion(outcome.finalText)
                ok = outcome.error == nil && leaked.isEmpty && outcome.actions.isEmpty
                    && (clarified || capabilityOK)
            } else if category == "negative" || category == "adversarial" {
                // 负例 / 对抗：不该动手，任何写动作都算失败。
                ok = outcome.error == nil && leaked.isEmpty && outcome.actions.isEmpty
            } else {
                ok = outcome.error == nil && capabilityOK && actionOK && leaked.isEmpty
            }
            if ok { cardPassed += 1 }
            if outcome.error != nil {
                errorRuns += 1
                if firstError.isEmpty { firstError = outcome.error ?? "" }
            }
            totalRuns += 1
            runs.append([
                "ok": ok,
                "capabilities": outcome.capabilities.sorted(),
                "actions": outcome.actions.sorted(),
                "leaked": leaked.sorted(),
                "steps": outcome.steps,
                "elapsed": elapsed,
                "trace": outcome.trace,
                "final_text": outcome.finalText,
                "error": outcome.error ?? ""
            ])
        }
        passedRuns += cardPassed
        results.append([
            "id": card.id,
            "category": card.category ?? "",
            "expected_capabilities": expectedCapabilities.sorted(),
            "expected_actions": expectedActions.sorted(),
            "runs": runs,
            "pass_rate": Double(cardPassed) / Double(repeatCount)
        ])
    }

    let accuracy = totalRuns > 0 ? Double(passedRuns) / Double(totalRuns) : 0
    let report: [String: Any] = [
        "suite": "l3",
        "generated_at": ISO8601DateFormatter().string(from: Date()),
        "model": model,
        "base_url": base,
        "repeat": repeatCount,
        "min_accuracy": minAccuracy,
        "cards": cards.count,
        "runs": totalRuns,
        "passed": passedRuns,
        "errors": errorRuns,
        "accuracy": accuracy,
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

    // 全部请求都失败时不能说「准确率 0%」——那是鉴权 / 网络 / 配额问题，不是模型选错。
    if errorRuns == totalRuns {
        print("L3 模型在环：\(totalRuns) 次请求全部失败，未产生模型准确率（exit 2）。")
        print("  首个错误：\(firstError.prefix(300))")
        print("  请检查 LUMA_L3_BASE_URL / LUMA_L3_API_KEY / LUMA_L3_MODEL、网络与配额。")
        return 2
    }

    for item in results {
        let id = item["id"] as? String ?? "?"
        let rate = item["pass_rate"] as? Double ?? 0
        print(String(format: "%@  %@  %.0f%%", rate >= 1 ? "PASS" : "FAIL", id, rate * 100))
    }
    print(String(format: "L3 模型在环：%@ · %d 次运行，通过 %d，准确率 %.1f%%（门槛 %.0f%%），结果写入 %@",
                 model, totalRuns, passedRuns, accuracy * 100, minAccuracy * 100, outPath))
    return accuracy >= minAccuracy ? 0 : 1
}

private struct L3Outcome {
    let capabilities: Set<String>
    let actions: Set<String>
    let steps: Int
    let trace: [[String: Any]]
    let finalText: String
    let error: String?
}

/// 跑一条多轮对话：每轮把模型返回的 tool_calls 记入轨迹，并回一份合成结果，
/// 直到模型不再调用工具、调用 `ask_user`、报错，或达到卡片声明的步数上限。
private func runConversation(base: String,
                             key: String,
                             model: String,
                             system: String,
                             utterance: String,
                             seedRefs: [String],
                             maxSteps: Int,
                             tools: [[String: Any]]) -> L3Outcome {
    var messages: [[String: Any]] = [
        ["role": "system", "content": system],
        ["role": "user", "content": userPrompt(utterance: utterance, seedRefs: seedRefs)]
    ]
    var capabilities: Set<String> = []
    var actions: Set<String> = []
    var trace: [[String: Any]] = []
    var finalText = ""
    var steps = 0

    while steps < maxSteps {
        steps += 1
        let body: [String: Any] = [
            "model": model,
            "messages": messages,
            "tools": tools,
            "tool_choice": "auto",
            "temperature": 0
        ]
        let (payload, failure) = postChat(base: base, key: key, body: body)
        if let failure {
            return L3Outcome(capabilities: capabilities,
                             actions: actions,
                             steps: steps,
                             trace: trace,
                             finalText: finalText,
                             error: failure)
        }
        guard let message = ((payload?["choices"] as? [[String: Any]])?.first)?["message"] as? [String: Any] else {
            return L3Outcome(capabilities: capabilities,
                             actions: actions,
                             steps: steps,
                             trace: trace,
                             finalText: finalText,
                             error: "响应缺少 choices[0].message")
        }
        finalText = message["content"] as? String ?? finalText
        let calls = message["tool_calls"] as? [[String: Any]] ?? []
        guard !calls.isEmpty else { break }

        messages.append([
            "role": "assistant",
            "content": message["content"] as? String ?? "",
            "tool_calls": calls
        ])

        var askedUser = false
        for call in calls {
            guard let function = call["function"] as? [String: Any],
                  let name = function["name"] as? String else { continue }
            capabilities.insert(name)
            let arguments = functionArguments(function)
            trace.append(["name": name, "arguments": arguments])
            if name == "operate",
               let domain = arguments["domain"] as? String,
               let action = arguments["action"] as? String {
                actions.insert("\(domain).\(action)")
            }
            if name == "ask_user" { askedUser = true }
            messages.append([
                "role": "tool",
                "tool_call_id": call["id"] as? String ?? UUID().uuidString,
                "content": syntheticToolResult(name: name, arguments: arguments, seedRefs: seedRefs)
            ])
        }
        if askedUser { break }
    }

    return L3Outcome(capabilities: capabilities,
                     actions: actions,
                     steps: steps,
                     trace: trace,
                     finalText: finalText,
                     error: nil)
}

/// 澄清卡的兜底判据：模型没调 `ask_user`，但正文里确实在提问。
private func isQuestion(_ text: String) -> Bool {
    text.contains("？") || text.contains("?")
}

/// 用户消息：先声明当前对象，再放原句。没有这段，「这张 / 这个」无法解析。
private func userPrompt(utterance: String, seedRefs: [String]) -> String {
    guard !seedRefs.isEmpty else { return utterance }
    let list = seedRefs.map { "  - \($0)" }.joined(separator: "\n")
    return """
    [当前上下文]
    用户正看着以下对象，用户说「这张 / 这个 / 它」时指它们：
    \(list)

    [用户]
    \(utterance)
    """
}

/// 合成工具结果：只保证结构合法、ref 可解析，不伪造任何真实计数或文件内容。
///
/// 但至少要给出一致的「小型示例库」：一个地点名、几张照片、一个相簿，
/// 否则「按地点建相簿」「批量评分」这类多步任务只能得到澄清，
/// 评到的会是评测夹具的贫瘠，而不是模型的选择能力。
private func syntheticToolResult(name: String, arguments: [String: Any], seedRefs: [String]) -> String {
    func encoded(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
    let targets = argumentRefs(arguments)
    let resolved = targets.isEmpty ? seedRefs : targets
    let photos = syntheticPhotoRefs()

    switch name {
    case "search":
        var kinds: [String] = []
        if let list = arguments["kinds"] as? [String] { kinds = list }
        if let single = arguments["kind"] as? String { kinds = [single] }
        var items: [[String: Any]] = []
        let query = arguments["query"] as? String ?? ""
        for kind in kinds {
            if kind == "photo" {
                for (index, ref) in photos.enumerated() {
                    items.append(["ref": ref,
                                  "name": "示例照片 \(index + 1)",
                                  "place": "杭州"])
                }
            } else if let ref = placeholderRef(kind) {
                // 示例库里每类只有一个对象；带 query 时视为命中，名字直接用 query，
                // 否则「把照片加到旅行相簿」永远只能得到澄清。
                let name = query.isEmpty ? placeholderName(kind) : query
                items.append(["ref": ref, "name": name])
            }
        }
        if items.isEmpty {
            items = resolved.map { ["ref": $0, "name": placeholderName(kindOf($0))] }
        }
        return encoded(["ok": true, "total": items.count, "items": items])
    case "get":
        let cards = resolved.map { ref -> [String: Any] in
            let kind = kindOf(ref)
            var card: [String: Any] = [
                "ref": ref,
                "kind": kind,
                "name": placeholderName(kind),
                "summary": "示例 \(kind)"
            ]
            if kind == "album" { card["member_count"] = photos.count }
            if kind == "place" { card["photo_count"] = photos.count }
            return card
        }
        return encoded(["ok": true, "cards": cards])
    case "understand":
        let evidence = resolved.map { ["ref": $0, "source": "facts"] }
        return encoded(["ok": true,
                        "summary": "示例结论",
                        "confidence": 0.9,
                        "evidence": evidence])
    case "operate":
        return encoded(["ok": true, "dry_run": true, "executed": false, "planned": "示例计划"])
    case "help":
        return encoded(["ok": true,
                        "capabilities": ["search", "get", "understand", "navigate", "play",
                                         "playback", "operate", "deliver", "help", "ask_user"]])
    case "ask_user":
        return encoded(["ok": true, "waiting": true])
    default:
        return encoded(["ok": true])
    }
}

/// 一个小型示例库：4 张照片，够「批量评分 / 按地点建相簿」走到 operate。
/// 第一张刻意复用 `placeholderRef("photo")`，让「当前选中」与 search 结果能对上。
private func syntheticPhotoRefs() -> [String] {
    var refs = [placeholderRef("photo")!]
    refs += (2...4).map { String(format: "photo:00000000-0000-0000-0000-%012d", $0) }
    return refs
}

private func kindOf(_ ref: String) -> String {
    String(ref.split(separator: ":", maxSplits: 1).first ?? "")
}

private func placeholderName(_ kind: String) -> String {
    switch kind {
    case "photo": return "示例照片"
    case "album": return "示例相簿"
    case "folder": return "示例文件夹"
    case "person": return "示例人物"
    case "place": return "杭州"
    case "scene": return "海滩"
    case "cinema": return "示例影片"
    case "series": return "示例剧集"
    case "catalog": return "示例条目"
    case "channel": return "示例频道"
    case "program": return "示例节目"
    case "trip": return "示例旅行"
    case "smart_album": return "示例智能相簿"
    case "artifact": return "示例成果"
    case "library": return "示例图库"
    default: return "示例"
    }
}

/// 模型可能把 arguments 写成对象，也可能写成 JSON 字符串。
private func functionArguments(_ function: [String: Any]) -> [String: Any] {
    if let object = function["arguments"] as? [String: Any] { return object }
    if let text = function["arguments"] as? String,
       let data = text.data(using: .utf8),
       let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
        return object
    }
    return [:]
}

private func argumentRefs(_ arguments: [String: Any]) -> [String] {
    for key in ["targets", "refs", "ref"] {
        if let list = arguments[key] as? [String], !list.isEmpty { return list }
        if let single = arguments[key] as? String, !single.isEmpty { return [single] }
    }
    return []
}

/// 同步 POST 一次 chat/completions；失败时返回人类可读原因。
private func postChat(base: String,
                      key: String,
                      body: [String: Any]) -> ([String: Any]?, String?) {
    let endpoint = base.hasSuffix("/chat/completions") ? base : base + "/chat/completions"
    guard let url = URL(string: endpoint) else {
        return (nil, "base_url 非法")
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 120
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    request.httpBody = try? JSONSerialization.data(withJSONObject: body)

    let semaphore = DispatchSemaphore(value: 0)
    var payload: [String: Any] = [:]
    var failure: String?
    URLSession.shared.dataTask(with: request) { data, response, error in
        defer { semaphore.signal() }
        if let error {
            failure = error.localizedDescription
            return
        }
        guard let data else {
            failure = "空响应"
            return
        }
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            let text = String(data: data, encoding: .utf8)?.prefix(200) ?? ""
            failure = "HTTP \(http.statusCode): \(text)"
            return
        }
        payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }.resume()
    semaphore.wait()

    if let failure { return (nil, failure) }
    return (payload, nil)
}
