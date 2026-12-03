import AppKit
import SwiftUI

/// 人物详情：身份 / 作品 / 关系 / 笔记四栏。
///
/// 约束来自资料库本身：
/// - 头像只有约一半人，缺图必须走首字母占位；
/// - 国内图集没有封面、番号、发行日期，作品卡要能退化成排版卡；
/// - 单人作品最多 5,048 部，作品栏必须分页；
/// - 关系限 1 跳，避免 152 万条人物-作品关系把界面拖垮。
struct AtlasPersonDetailColumns: View {
    let detail: AtlasPersonDetail

    @Environment(AtlasStore.self) private var atlas
    @EnvironmentObject private var sidebarChrome: SidebarChrome

    @State private var notesStore = AtlasNotesStore.shared
    @State private var sidebarWasVisible: Bool?
    @State private var showNotesInThird = false
    @State private var noteText = ""
    @State private var noteTags = ""

    private var person: AtlasPerson { detail.person }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 1180
            VStack(spacing: 0) {
                topBar(wide: wide)
                Divider().opacity(0.12)
                HStack(spacing: 0) {
                    identityColumn
                        .frame(width: 260)
                    columnDivider
                    worksColumn
                        .frame(maxWidth: .infinity)
                    columnDivider
                    if wide {
                        relationsColumn
                            .frame(width: 320)
                        columnDivider
                        notesColumn
                            .frame(width: 280)
                    } else {
                        thirdColumn
                            .frame(width: 320)
                    }
                }
            }
        }
        .onAppear { collapseSidebarIfNeeded() }
        .onDisappear { restoreSidebarIfNeeded() }
        .task(id: person.id) {
            noteText = ""
            noteTags = ""
        }
    }

    // MARK: 顶栏

    private func topBar(wide: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                atlas.closePersonDetail()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                    Text("人物")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)

            VStack(alignment: .leading, spacing: 1) {
                Text(person.name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text("\(person.regionTitle) · \(person.nameEN ?? person.nameJA ?? "档案")")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !wide {
                Picker("", selection: $showNotesInThird) {
                    Text("关系").tag(false)
                    Text("笔记").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
                .controlSize(.small)
            }

            Button {
                atlas.searchText = person.name
                atlas.mode = .galleries
            } label: {
                Label("在线图集", systemImage: "safari")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                atlas.mode = .constellation
            } label: {
                Label("星图定位", systemImage: "sparkles")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
            .padding(.vertical, 10)
    }

    // MARK: 身份

    private var identityColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    AtlasAvatar(person: person, size: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(person.name)
                            .font(.system(size: 22, weight: .black, design: .serif))
                            .lineLimit(2)
                        Text(person.regionTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AtlasLook.regionColor(person.region))
                        if !person.hasAvatar {
                            Text("无头像 · 首字母占位")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                factsGrid

                if person.bust != nil || person.waist != nil || person.hips != nil {
                    measurementBlock
                }

                if !person.tags.isEmpty {
                    tagBlock
                }

                linkBlock

                let aliases = person.aliases.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if !aliases.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionTitle("别名", "\(aliases.count) 个")
                        FlowChips(items: Array(aliases.prefix(10)))
                    }
                }

                if let summary = person.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !summary.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionTitle("档案摘录", nil)
                        Text(summary)
                            .font(.system(size: 10.5))
                            .lineSpacing(3)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(16)
        }
        .scrollIndicators(.never)
    }

    private var factsGrid: some View {
        let items: [(String, String)] = {
            var result: [(String, String)] = []
            let total = atlas.personWorkCounts.video + atlas.personWorkCounts.photo
            result.append(("库内条目", "\(total)"))
            if let height = person.heightCM { result.append(("身高", "\(height) cm")) }
            if let cup = person.cup { result.append(("罩杯", cup)) }
            if let birth = person.birthDate, birth.count >= 4 { result.append(("出生", String(birth.prefix(4)))) }
            if let place = person.birthplace, !place.isEmpty { result.append(("出身地", place)) }
            if let blood = person.bloodType, !blood.isEmpty { result.append(("血型", blood)) }
            if let debut = person.debutYear { result.append(("出道", "\(debut)")) }
            if let agency = person.agency, !agency.isEmpty { result.append(("事务所", agency)) }
            return result
        }()

        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                   GridItem(.flexible(), spacing: 8)],
                         alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.1)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Text(item.0)
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var measurementBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("三围", person.cup.map { "\($0) 杯" })
            measurementRow("胸", person.bust, color: LumaBrand.coral)
            measurementRow("腰", person.waist, color: LumaBrand.amber)
            measurementRow("臀", person.hips, color: LumaBrand.mint)
        }
    }

    private var tagBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("标签", "\(person.tags.count) 个")
            FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach(person.tags, id: \.self) { tag in
                    Button {
                        atlas.tagFilter = tag
                        atlas.peopleView = .tags
                        atlas.closePersonDetail()
                    } label: {
                        Text(tag)
                            .font(.system(size: 9.5))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.09), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("按「\(tag)」筛人")
                }
            }
        }
    }

    @ViewBuilder
    private var linkBlock: some View {
        let links = detail.links
        let official = person.officialSite?.trimmingCharacters(in: .whitespaces) ?? ""
        if !links.isEmpty || !official.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("数字名片", "有公开账号才显示")
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(links) { link in
                        Button {
                            if let url = link.url { NSWorkspace.shared.open(url) }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: link.symbol)
                                    .font(.system(size: 9, weight: .semibold))
                                Text(link.displayHandle ?? link.title)
                                    .font(.system(size: 9.5))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(socialColor(link.kind))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(socialColor(link.kind).opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if !official.isEmpty, let url = AtlasDatabase.webURL(official) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("个人主页", systemImage: "globe")
                                .font(.system(size: 9.5))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: 作品

    private var worksColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("作品")
                    .font(.system(size: 15, weight: .bold, design: .serif))
                Text("影像 \(AtlasLook.compact(atlas.personWorkCounts.video)) · 图集 \(AtlasLook.compact(atlas.personWorkCounts.photo))")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                Picker("", selection: workKindBinding) {
                    Text("全部").tag("all")
                    Text("影像").tag("video")
                    Text("图集").tag("photo")
                }
                .pickerStyle(.segmented)
                .frame(width: 144)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.08)

            ScrollView {
                LazyVStack(spacing: 6) {
                    if atlas.isLoadingPersonWorks && atlas.personWorkItems.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在读作品…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 40)
                    } else if atlas.personWorkItems.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "archivebox")
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(.secondary)
                            Text("这位没有库内作品条目")
                                .font(.system(size: 12, weight: .semibold))
                            Text("全库有 37,989 人只有档案，没有作品；这不是空态故障。")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                    } else {
                        ForEach(atlas.personWorkItems) { work in
                            workRow(work)
                        }
                        if atlas.personWorkItems.count < atlas.personWorkTotal {
                            Button {
                                atlas.loadMorePersonWorks()
                            } label: {
                                HStack(spacing: 6) {
                                    if atlas.isLoadingPersonWorks {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text("加载更多 · 还有 \(atlas.personWorkTotal - atlas.personWorkItems.count)")
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)
        }
    }

    private var workKindBinding: Binding<String> {
        Binding(
            get: { atlas.personWorkKind ?? "all" },
            set: { atlas.setPersonWorkKind($0 == "all" ? nil : $0) }
        )
    }

    private func workRow(_ work: AtlasWork) -> some View {
        Button {
            if work.isPhoto || work.dvdID.isEmpty {
                atlas.searchText = work.title
                atlas.mode = .galleries
            } else {
                atlas.searchText = work.dvdID
                atlas.openWorks()
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                if work.coverURL != nil || work.thumbURL != nil {
                    AtlasRemoteImage(urlString: work.thumbURL ?? work.coverURL, seed: Int(work.id))
                        .frame(width: 46, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    typographicCover(work)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(work.title)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(2)
                        .foregroundStyle(.primary.opacity(0.92))
                    HStack(spacing: 6) {
                        Text(work.displayCode)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if let date = work.releaseDate, !date.isEmpty {
                            Text(String(date.prefix(10)))
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if let label = work.label, !label.isEmpty {
                        Text(label)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: work.isPhoto ? "photo.stack" : "play.rectangle")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(work.title)
    }

    private func typographicCover(_ work: AtlasWork) -> some View {
        let color = AtlasLook.regionColor(person.region)
        return ZStack {
            LinearGradient(colors: [color.opacity(0.24), color.opacity(0.06)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(work.title.prefix(1)))
                .font(.system(size: 20, weight: .black, design: .serif))
                .foregroundStyle(color.opacity(0.85))
            VStack {
                Spacer()
                Text("图集")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
            }
        }
        .frame(width: 46, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: 关系

    private var relationsColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                relationSection("共演", "限 1 跳 · \(detail.coStars.count) 位") {
                    if detail.coStars.isEmpty {
                        emptyRelation("没有共演记录；国内条目与海外几乎不连通。")
                    } else {
                        VStack(spacing: 2) {
                            ForEach(detail.coStars) { star in
                                Button {
                                    atlas.openPerson(star.id)
                                } label: {
                                    HStack(spacing: 7) {
                                        CatalogAvatarView(name: star.name,
                                                          base64: CatalogAvatarStore.personBase64(star.id),
                                                          size: 22,
                                                          ringColor: AtlasLook.regionColor(person.region))
                                        Text(star.name)
                                            .font(.system(size: 10.5))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        Text("\(star.count)")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                relationSection("厂牌", detail.labels.isEmpty ? nil : "\(detail.labels.count) 个") {
                    if detail.labels.isEmpty {
                        emptyRelation("没有厂牌记录。国内图集条目不落厂牌。")
                    } else {
                        FlowLayout(spacing: 5, lineSpacing: 5) {
                            ForEach(detail.labels) { item in
                                Text("\(item.name) \(item.count)")
                                    .font(.system(size: 9.5))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.05), in: Capsule())
                            }
                        }
                    }
                }

                relationSection("分类", detail.genres.isEmpty ? nil : "作品最多的 \(detail.genres.count) 类") {
                    if detail.genres.isEmpty {
                        emptyRelation("没有分类。图集条目在库里没有 work_genres。")
                    } else {
                        let maxCount = detail.genres.map(\.count).max() ?? 1
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(detail.genres) { item in
                                HStack(spacing: 7) {
                                    Text(item.name)
                                        .font(.system(size: 9.5))
                                        .lineLimit(1)
                                        .frame(width: 88, alignment: .leading)
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.primary.opacity(0.06))
                                            Capsule()
                                                .fill(Color.accentColor.opacity(0.55))
                                                .frame(width: max(4, geo.size.width * CGFloat(item.count) / CGFloat(max(maxCount, 1))))
                                        }
                                    }
                                    .frame(height: 5)
                                    Text("\(item.count)")
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 26, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollIndicators(.never)
    }

    private func relationSection<Content: View>(_ title: String, _ subtitle: String?,
                                                @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle(title, subtitle)
            content()
        }
    }

    private func emptyRelation(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 笔记

    private var notesColumn: some View {
        let notes = notesStore.notes(for: person.stableKey)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("笔记")
                    .font(.system(size: 15, weight: .bold, design: .serif))
                Text("\(notes.count) 条")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.08)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    composer

                    if notes.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "note.text")
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(.secondary)
                            Text("还没有笔记")
                                .font(.system(size: 11, weight: .semibold))
                            Text("记一句，或把这个人挂到画布上。")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    } else {
                        ForEach(notes) { note in
                            noteCard(note)
                        }
                    }
                }
                .padding(12)
            }
            .scrollIndicators(.never)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("写一条笔记…", text: $noteText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .lineLimit(2...5)
                .padding(8)
                .background(Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack(spacing: 6) {
                TextField("标签，用逗号分隔", text: $noteTags)
                    .textFieldStyle(.plain)
                    .font(.system(size: 9.5))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Color.primary.opacity(0.04), in: Capsule())
                Button("保存") {
                    saveNote()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func saveNote() {
        let tags = noteTags
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map(String.init)
        notesStore.add(text: noteText, tags: tags, for: person.stableKey)
        noteText = ""
        noteTags = ""
    }

    private func noteCard(_ note: AtlasNote) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(note.text)
                .font(.system(size: 10.5))
                .lineSpacing(2)
                .textSelection(.enabled)
            if !note.tags.isEmpty {
                FlowLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(note.tags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 8.5))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.09), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            HStack(spacing: 6) {
                Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Button {
                    notesStore.delete(note)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var thirdColumn: some View {
        VStack(spacing: 0) {
            if showNotesInThird {
                notesColumn
            } else {
                relationsColumn
            }
        }
    }

    // MARK: 零件

    private func sectionTitle(_ title: String, _ subtitle: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }

    private func measurementRow(_ title: String, _ value: Int?, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .frame(width: 12, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Capsule()
                        .fill(color.opacity(0.8))
                        .frame(width: value.map {
                            geo.size.width * CGFloat(min(max($0, 60), 110) - 60) / 50
                        } ?? 4)
                }
            }
            .frame(height: 5)
            Text(value.map { "\($0)" } ?? "—")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
    }

    private func socialColor(_ kind: String) -> Color {
        switch kind {
        case "douyin": return Color.primary.opacity(0.82)
        case "weibo": return Color(red: 0.92, green: 0.30, blue: 0.20)
        case "instagram": return Color(red: 0.76, green: 0.26, blue: 0.55)
        case "twitter", "x": return Color.primary.opacity(0.82)
        case "bilibili": return Color(red: 0.95, green: 0.42, blue: 0.60)
        case "xiaohongshu": return Color(red: 0.92, green: 0.20, blue: 0.26)
        case "youtube": return Color(red: 0.88, green: 0.16, blue: 0.16)
        default: return Color.accentColor
        }
    }

    // MARK: 侧边栏

    private func collapseSidebarIfNeeded() {
        guard sidebarWasVisible == nil else { return }
        sidebarWasVisible = sidebarChrome.isVisible
        if sidebarChrome.isVisible {
            sidebarChrome.isVisible = false
        }
    }

    private func restoreSidebarIfNeeded() {
        defer { sidebarWasVisible = nil }
        guard sidebarWasVisible == true, !sidebarChrome.isVisible else { return }
        sidebarChrome.isVisible = true
    }
}