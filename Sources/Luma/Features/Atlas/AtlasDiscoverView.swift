import SwiftUI

/// 首页：双主位分屏。
/// 左边数据观察，把覆盖率与缺失摆到台面上；右边主题专题，按地区/标签/作品量策展。
/// 首屏不靠封面墙，因为全库只有一半人物有头像。
struct AtlasDiscoverView: View {
    @Environment(AtlasStore.self) private var atlas
    @State private var notesStore = AtlasNotesStore.shared

    private var currentYear: Int {
        Calendar.current.component(.year, from: Date())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                heroSplit
                todayPerson
                latestWorks
                canvasAndNotes
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.never)
        .task {
            atlas.loadWorksIfNeeded(year: currentYear)
        }
    }

    // MARK: 双主位

    private var heroSplit: some View {
        HStack(alignment: .top, spacing: 14) {
            dataPanel
                .frame(maxWidth: .infinity)
            topicPanel
                .frame(maxWidth: .infinity)
        }
    }

    private var dataPanel: some View {
        let obs = atlas.observatory
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("数据观察")
                    .font(.system(size: 22, weight: .black, design: .serif))
                Text("OBSERVATORY")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(2.2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Text("catalog.sqlite · 2026-11-27")
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)],
                      spacing: 8) {
                stat("\(AtlasLook.compact(obs.people))", "人物")
                stat("\(AtlasLook.compact(obs.works))", "作品条目")
                stat("\(AtlasLook.compact(obs.video))", "影像")
                stat("\(AtlasLook.compact(obs.photo))", "图集")
            }

            VStack(spacing: 9) {
                coverageRow("头像覆盖", obs.avatarCoverage,
                            "\(AtlasLook.compact(obs.avatars)) / \(AtlasLook.compact(obs.people))")
                coverageRow("有作品", obs.people > 0 ? Double(obs.peopleWithWorks) / Double(obs.people) : 0,
                            "\(AtlasLook.compact(obs.peopleWithWorks)) 人有作品 · \(AtlasLook.compact(obs.peopleWithoutWorks)) 人仅档案")
                coverageRow("国内有作品", obs.chinaCoverage,
                            "\(AtlasLook.compact(obs.chinaWithWorks)) / \(AtlasLook.compact(obs.chinaPeople))")
            }

            HStack(spacing: 6) {
                tagChip("标签 \(obs.tags) 种")
                tagChip("分类 \(obs.genres) 种")
                tagChip("国内图集 \(AtlasLook.compact(obs.chinaPhoto))")
                Spacer(minLength: 0)
            }

            Text("统计口径只取聚合值；缺失不补零，覆盖率就是覆盖率。")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(18)
        .background(LinearGradient(colors: [Color.accentColor.opacity(0.10),
                                            Color.primary.opacity(0.02)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .black, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func coverageRow(_ title: String, _ ratio: Double, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                Text("\(Int((ratio * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(detail)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule()
                        .fill(LinearGradient(colors: [LumaBrand.coral.opacity(0.85),
                                                      LumaBrand.violet.opacity(0.65)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(3, geo.size.width * CGFloat(min(max(ratio, 0), 1))))
                }
            }
            .frame(height: 6)
        }
    }

    private func tagChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private var topicPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("主题专题")
                    .font(.system(size: 22, weight: .black, design: .serif))
                Text("CURATED")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(2.2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Text("按地区 / 标签 / 作品量")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 9),
                                GridItem(.flexible(), spacing: 9)],
                      spacing: 9) {
                topicCard("日本", "77,437 人 · 37% 有标签", "globe.asia.australia",
                          AtlasLook.regionColor("japan")) {
                    atlas.regionFilter = "japan"
                    atlas.peopleView = .archive
                    atlas.mode = .people
                    atlas.closePersonDetail()
                }
                topicCard("大陆", "7,854 人 · 98% 有标签", "globe.asia.australia.fill",
                          AtlasLook.regionColor("china")) {
                    atlas.regionFilter = "china"
                    atlas.peopleView = .archive
                    atlas.mode = .people
                    atlas.closePersonDetail()
                }
                topicCard("标签星座", "167 种 · 4,909 个共现对", "tag",
                          LumaBrand.violet) {
                    atlas.regionFilter = nil
                    atlas.peopleView = .tags
                    atlas.mode = .people
                    atlas.closePersonDetail()
                }
                topicCard("作品量", "3,217 人 ≥100 部", "star.circle",
                          LumaBrand.amber) {
                    atlas.peopleView = .works
                    atlas.mode = .people
                    atlas.closePersonDetail()
                }
                topicCard("长河", "1968–2026 · 40 万有日期", "calendar",
                          LumaBrand.cyan) {
                    atlas.openWorks()
                }
                topicCard("影像", "399,591 部 · 有封面", "play.rectangle.fill",
                          LumaBrand.coral) {
                    atlas.workGenre = nil
                    atlas.workYear = nil
                    atlas.searchText = ""
                    atlas.openWorks()
                }
            }

            Text("专题只做入口，不在首屏铺封面；点进去再按数据决定是网格还是列表。")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(18)
        .background(Color.primary.opacity(0.022),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.8)
        }
    }

    private func topicCard(_ title: String, _ subtitle: String, _ symbol: String,
                           _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.92))
                Text(subtitle)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(tint.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tint.opacity(0.14), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: 今日人物

    @ViewBuilder
    private var todayPerson: some View {
        if let person = atlas.featuredPerson {
            HStack(alignment: .top, spacing: 16) {
                AtlasAvatar(person: person, size: 104)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    Text("今日人物")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(2)
                        .foregroundStyle(AtlasLook.regionColor(person.region))
                    Text(person.name)
                        .font(.system(size: 28, weight: .black, design: .serif))
                        .lineLimit(1)
                    Text(person.regionTitle + " · " + (person.nameJA ?? person.nameEN ?? "资料库人物"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !person.tags.isEmpty {
                        FlowChips(items: Array(person.tags.prefix(6)))
                    }
                    HStack(spacing: 10) {
                        Button("打开四栏档案") {
                            atlas.openPerson(person.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        Button("在线图集") {
                            atlas.searchText = person.name
                            atlas.mode = .galleries
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .background(Color.primary.opacity(0.022),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.8)
            }
        }
    }

    // MARK: 作品上新

    private var latestWorks: some View {
        let works = Array(atlas.works(for: currentYear).prefix(8))
        return VStack(alignment: .leading, spacing: 10) {
            AtlasSectionHeader("作品上新", subtitle: "\(currentYear) · 有发行日期的影像") {
                Button("全部作品") { atlas.openWorks() }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.accentColor)
            }

            if works.isEmpty {
                Text("这一年还没有可展示的作品，或资料库尚未加载。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(works) { work in
                            AtlasWorkCard(work: work, width: 112) { item in
                                atlas.searchText = item.dvdID
                                atlas.openWorks()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: 画布与笔记

    private var canvasAndNotes: some View {
        VStack(alignment: .leading, spacing: 10) {
            AtlasSectionHeader("画布与笔记", subtitle: "\(notesStore.totalCount) 条笔记 · 按稳定人物键保存") {
                Button("去人物里记笔记") { atlas.mode = .people }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.accentColor)
            }

            let recent = notesStore.recentNotes(limit: 3)
            if recent.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "square.on.square.dashed")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("画布还没开始")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("先进人物详情写一条笔记；画布会与标签星座共用同一套引擎。")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.03),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(recent) { note in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.text)
                                .font(.system(size: 10.5))
                                .lineLimit(4)
                            Text(note.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.primary.opacity(0.035),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }
}