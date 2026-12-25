#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import LumaDomain
import LumaMobileKit

/// 资源页的「全部站点」：站点多了以后的收口页。
/// 按综合 / 图集 / 影视分节，点一行就写回当前站点并退回资源页；
/// 启停、删除、导入都留在这里，不再占资源页顶部的轨道。
struct MobileResourceSiteLibraryPage: View {
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared
    @State private var showImporter = false
    @State private var showGuide = false
    /// 左滑展开的删除块：同一时刻只留一行。
    @State private var swipe = PhoneSwipeCoordinator()

    private var sources: [CatalogSource] { store.sources(for: .catalogResource) }

    private struct Section: Identifiable {
        let kind: CatalogSiteCategory
        let items: [CatalogSource]
        var id: String { kind.rawValue }
    }

    private var sections: [Section] {
        CatalogSiteCategory.displayOrder.compactMap { kind in
            let items = sources.filter { $0.kind.siteCategory == kind }
            return items.isEmpty ? nil : Section(kind: kind, items: items)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if sections.isEmpty {
                    emptyState
                } else {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text(sectionTitle(section.kind))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(theme.text)
                                Text("\(section.items.count)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(theme.text4)
                                Spacer()
                            }
                            .padding(.horizontal, PhoneSpacing.page)

                            VStack(spacing: 0) {
                                ForEach(section.items) { source in
                                    row(source)
                                }
                            }
                            .padding(.horizontal, 12)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5))
                            .padding(.horizontal, PhoneSpacing.page)
                        }
                    }
                }

                Button { showGuide = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "questionmark.circle").font(.system(size: 12))
                        Text("怎么把 mac 的源带过来").font(.system(size: 12))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(theme.text3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, PhoneSpacing.page)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(theme.bg)
        .navigationTitle("全部站点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showGuide) {
            MobileSourceGuideSheet {
                showGuide = false
                showImporter = true
            }
            .environment(\.phoneTheme, theme)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(sources.count) 个站点")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text4)
            Spacer()
            Button("导入 JSON") { showImporter = true }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.accent)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private var emptyState: some View {
        PhoneEmptyState(icon: "play.rectangle.on.rectangle",
                        title: "还没有资源站",
                        message: "在 mac 上「网络资源」页导出配置，把 json 放进「文件 › 我的 iPhone › 拾光」，或直接选文件导入。",
                        actionTitle: "导入 JSON 配置") {
            showImporter = true
        }
        .padding(.top, 20)
    }

    private func row(_ source: CatalogSource) -> some View {
        PhoneSwipeDelete(id: source.id.uuidString, coordinator: swipe) {
            // 删的是当前选中的站点时要先清掉选择，避免资源页指着一个已经不在的源。
            let wasSelected = isSelected(source)
            Task {
                let message = await store.remove(sourceID: source.id, scope: .catalogResource)
                if wasSelected {
                    UserDefaults.standard.removeObject(forKey: SettingsKeys.mobileResourceSource)
                }
                toast.show(message)
            }
        } content: {
            Button {
                pick(source)
            } label: {
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.surface2)
                        .frame(width: 36, height: 36)
                        .overlay(Image(systemName: icon(for: source.kind))
                            .font(.system(size: 14))
                            .foregroundStyle(source.isEnabled ? MobileSourcePalette.color(for: source) : theme.text4))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(source.isEnabled ? theme.text : theme.text3)
                            .lineLimit(1)
                        Text("\(sectionTitle(source.kind.siteCategory)) · \(source.host)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if !source.isEnabled {
                        Text("已停用")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.text4)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(theme.surface3, in: Capsule())
                    }
                    if isSelected(source) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accent)
                    }
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(source.isEnabled ? "停用" : "启用") {
                    store.setEnabled(!source.isEnabled, sourceID: source.id, scope: .catalogResource)
                    toast.show(source.isEnabled ? "已停用 \(source.name)" : "已启用 \(source.name)")
                }
                Button("删除", role: .destructive) {
                    let wasSelected = isSelected(source)
                    Task {
                        let message = await store.remove(sourceID: source.id, scope: .catalogResource)
                        if wasSelected {
                            UserDefaults.standard.removeObject(forKey: SettingsKeys.mobileResourceSource)
                        }
                        toast.show(message)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 47)
        }
    }

    private func isSelected(_ source: CatalogSource) -> Bool {
        UserDefaults.standard.string(forKey: SettingsKeys.mobileResourceSource) == source.id.uuidString
    }

    private func pick(_ source: CatalogSource) {
        guard source.isEnabled else {
            toast.show("这条源已停用，长按可以启用")
            return
        }
        UserDefaults.standard.set(source.id.uuidString, forKey: SettingsKeys.mobileResourceSource)
        UserDefaults.standard.set(source.kind.siteCategory.rawValue, forKey: SettingsKeys.mobileResourceGroup)
        if !path.isEmpty { path.removeLast() }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var messages: [String] = []
            for url in urls {
                do {
                    messages.append(try store.importFile(at: url))
                } catch {
                    messages.append(error.localizedDescription)
                }
            }
            toast.show(messages.joined(separator: " · "))
        case .failure(let error):
            toast.show("导入失败：\(error.localizedDescription)")
        }
    }

    private func sectionTitle(_ kind: CatalogSiteCategory) -> String {
        switch kind {
        case .comprehensive: return "综合站"
        case .gallery: return "图集站"
        case .video: return "影视站"
        }
    }

    private func icon(for kind: CatalogProviderKind) -> String {
        switch kind {
        case .maccms: return "film.stack"
        case .fofo, .ikanpp, .iyf: return "film"
        case .huangguo, .madou, .javgg: return "play.tv"
        default: return kind.isGallerySite ? "photo.on.rectangle.angled" : "globe"
        }
    }
}
#endif