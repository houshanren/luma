import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {
    static func personRole(for label: String) -> String? {
        let lower = label.lowercased()
        if lower.contains("女优") || lower.contains("女優") || lower.contains("演员")
            || lower.contains("演員") || lower.contains("actress") || lower.contains("cast") {
            return "女优"
        }
        if lower.contains("片商") || lower.contains("厂商") || lower.contains("廠商")
            || lower.contains("出品") || lower.contains("制作") || lower.contains("製作")
            || lower.contains("studio") || lower.contains("maker") || lower.contains("メーカー") {
            return "片商"
        }
        if lower.contains("模特") || lower.contains("model") || lower.contains("福利姬")
            || lower.contains("秀人") {
            return "模特"
        }
        return nil
    }

    /// 一个字段里可能有多个名字（「甲、乙」），拆开各自成按钮。
    static func personNames(_ value: String) -> [String] {
        value.components(separatedBy: CharacterSet(charactersIn: "、,，/|"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 30 }
    }

    // MARK: - 人物与机构（资料库匹配）

    /// 一条匹配结果：资料库命中时带完整档案，没命中就只保留名字与入口。
    struct PersonMatch: Identifiable, Sendable {
        var name: String
        var role: String
        /// 模糊命中的原始写法（与库里的标准名不同时才显示）。
        var matchedFrom: String?
        var info: CatalogPersonInfo?
        /// 资料库标签：单独做成可点击的彩色胶囊，点一下看跨源聚合。
        var tags: [String] = []
        var id: String

        var hasRecord: Bool { info != nil }
    }

    /// 人物识别的输入：全部拆成纯字符串，方便整体搬到后台线程。
    struct PersonScanInput: Sendable {
        var title: String
        var facts: [(label: String, value: String)]
        var haystack: String
    }

    struct PersonScanOutput: Sendable {
        var matches: [PersonMatch]
        var code: String?
    }

    /// 正文最多参与识别 6000 字：再往后基本是站点说明，扫下去只是白花时间。
    static let personHaystackLimit = 6_000
    /// 一屏最多展示多少个人物 / 机构，避免超长字段刷出几十条。
    static let personMatchLimit = 16

    /// 把标题、详情字段和正文合并成一段文本，统一做资料库模糊匹配：
    /// 站点写「冲宫奈美」、库里叫「沖宮奈々美」也能落到同一条记录。
    static func matchPersons(input: PersonScanInput,
                                     parsed: CatalogNameParser.Result) -> [PersonMatch] {
        var results: [PersonMatch] = []
        var seen = Set<String>()

        func add(_ raw: String, role: String) {
            guard results.count < personMatchLimit else { return }
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.count >= 2 else { return }
            let isStudio = role == "片商"
            let actress = isStudio ? nil : CatalogNameDictionary.actress(matching: name)
            let studio = isStudio ? CatalogNameDictionary.studio(matching: name) : nil

            let key: String
            if let actress {
                key = "actress-\(actress.id)"
            } else if let studio {
                key = "studio-\(studio.id)"
            } else {
                key = "name-\(role)-\(CatalogNameParser.normalize(name))"
            }
            guard seen.insert(key).inserted else { return }

            let effectiveRole = actress?.isModel == true ? "模特" : role
            let info = (actress != nil || studio != nil)
                ? CatalogPersonInfoService.shared.cached(name: name, role: effectiveRole)?.info
                : nil
            let canonical = info?.name ?? name
            let matchedFrom = CatalogNameParser.normalize(canonical)
                == CatalogNameParser.normalize(name) ? nil : name
            results.append(PersonMatch(name: canonical,
                                       role: effectiveRole,
                                       matchedFrom: matchedFrom,
                                       info: info,
                                       tags: Array((actress?.tags ?? []).prefix(8)),
                                       id: key))
        }

        // 1. 详情字段里明确标了「女优 / 片商」的，最先采用。
        for fact in input.facts {
            guard let role = personRole(for: fact.label) else { continue }
            for name in personNames(fact.value) {
                add(name, role: role)
            }
        }

        // 2. 标题不给字段时，把详情字段值与正文一起再识别一遍（解析结果由后台算好传进来）。
        for name in parsed.actresses { add(name, role: "女优") }
        for maker in parsed.makers { add(maker, role: "片商") }
        if let label = parsed.label, let maker = CatalogNameDictionary.codeMakers[label] {
            add(maker, role: "片商")
        }
        return results
    }

    /// 人物识别：字符串拼装在主线程做（只是拼接），词典扫描、资料库索引与档案构建
    /// 全部放到后台。首次读库 / 建索引要一两秒，不能再占用主线程。
    func refreshPersonMatches() async {
        guard let detail = catalog.detail else {
            personMatches = []
            personCode = nil
            personMatchKey = ""
            return
        }
        let key = detailPersonKey
        let gallery = isGalleryDetail(detail)
        let input = PersonScanInput(
            title: detail.item.title,
            facts: detail.facts.map { (label: $0.label, value: $0.value) },
            // 图集正文是大段站点文案，识别价值低：只按明确字段（模特 / 片商）认人，
            // 省掉整段正文的词典扫描。
            haystack: gallery ? "" : Self.personHaystack(detail)
        )
        let started = Date()
        let output = await Task.detached(priority: .userInitiated) { () -> PersonScanOutput in
            let parsed = input.haystack.isEmpty
                ? CatalogNameParser.Result()
                : CatalogNameParser.parse(title: input.haystack)
            let titleParsed = CatalogNameParser.parse(title: input.title)
            return PersonScanOutput(matches: Self.matchPersons(input: input, parsed: parsed),
                                    code: titleParsed.code)
        }.value
        guard !Task.isCancelled, key == detailPersonKey else { return }

        personMatches = output.matches
        personCode = output.code
        personMatchKey = key
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        Diagnostics.record("详情人物识别 \(elapsed)ms · \(gallery ? "图集" : "视频") · 命中 \(output.matches.count)")
    }

    /// 标题 + 字段 + 正文的识别文本；正文截断到 `personHaystackLimit`。
    static func personHaystack(_ detail: CatalogDetail) -> String {
        var haystack = detail.item.title
        for fact in detail.facts { haystack += "\n\(fact.value)" }
        for block in detail.blocks where block.kind != .image {
            guard haystack.count < personHaystackLimit else { break }
            haystack += "\n\(block.text)"
        }
        return haystack.count > personHaystackLimit
            ? String(haystack.prefix(personHaystackLimit))
            : haystack
    }

    /// 人物与机构合成一栏：命中资料库的展示完整字段，没命中的保留入口。
    func peopleSection(_ matches: [PersonMatch], code: String?) -> some View {
        let matched = matches.filter(\.hasRecord).count
        let detailText = code.map { "资料库命中 \(matched)/\(matches.count) · \($0)" }
            ?? "资料库命中 \(matched)/\(matches.count)"
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader("人物与机构", detail: detailText)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 292), spacing: 12)],
                      alignment: .leading, spacing: 12) {
                ForEach(matches) { match in
                    personMatchCard(match)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
            }
        }
        .padding(.horizontal, 26)
    }

    /// 匹配卡片：命中资料库时展示完整档案，标签单独做成可点击的彩色胶囊。
    func personMatchCard(_ match: PersonMatch) -> some View {
        PersonMatchCard(match: match,
                        onOpen: { openPerson(match.name, role: match.role) },
                        onTag: { openTagSearch($0) })
    }
}
