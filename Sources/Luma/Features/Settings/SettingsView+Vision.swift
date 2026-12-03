import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    // MARK: - 图像理解

    var visionPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LocalModelsSettingsSection(scope: .vision, embedInScrollView: false)
                visionIndexCard
                visionCapabilitiesCard
                    .id("sec-vision-capability")
                visionQualityCard
                    .id("sec-vision-quality")
                visionPerformanceCard
                    .id("sec-vision-perf")
            }
            .padding(.bottom, 22)
        }
        .scrollIndicators(.never)
        .confirmationDialog("重新分析全部照片？",
                            isPresented: $confirmReanalyze,
                            titleVisibility: .visible) {
            Button("开始分析", role: .destructive) { store.reanalyzeIntelligence() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会按当前识别能力与阈值重扫 \(store.visibleCount.formatted()) 项，耗时较长但可随时继续使用。")
        }
    }

    var visionIndexCard: some View {
        visionCard("语义索引", note: "特征向量只存本机，不上传") {
            HStack(spacing: 12) {
                SettingsRing(fraction: visionCoverage,
                             tint: .accentColor,
                             lineWidth: 5,
                             size: 46)
                    .overlay {
                        Text("\(Int((visionCoverage * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.accentColor)
                    }
                    .help("已建索引 / 图库总数")
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.isAnalyzingIntelligence
                         ? "正在分析 \(store.intelligenceDone.formatted()) / \(store.intelligenceTotal.formatted())"
                         : "\(store.analyzedCount.formatted()) 张已建索引")
                        .font(.system(size: 12, weight: .medium))
                    if store.isAnalyzingIntelligence, store.intelligenceTotal > 0 {
                        ProgressView(value: Double(store.intelligenceDone),
                                     total: Double(store.intelligenceTotal))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                    Text("相似照片与语义搜索都基于这组端侧向量")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(store.isAnalyzingIntelligence ? "进行中…" : "重建") {
                    store.reanalyzeIntelligence()
                }
                .controlSize(.small)
                .disabled(!store.canAnalyzeIntelligence || store.isAnalyzingIntelligence)
            }
            .id("sec-vision-index")
        }
    }

    /// 已建索引占图库的比例：环与百分比同时给，扫一眼就能判断要不要重扫。
    var visionCoverage: Double {
        let total = max(store.visibleCount, 1)
        return min(1, Double(store.analyzedCount) / Double(total))
    }

    var tagCatalogCount: Int {
        PhotoTagCatalog.shared?.tags.count ?? 0
    }

    var visionEnabledCount: Int {
        let flags = [settings.visionScene, settings.visionOCR, settings.visionBarcode,
                     settings.visionPeople, settings.visionObjects, settings.visionDocuments,
                     settings.visionColors, settings.visionEmbedding]
        return flags.filter { $0 }.count
    }

    var visionCapabilitiesCard: some View {
        visionCard("识别能力", note: "已启用 \(visionEnabledCount) / 8 · 关掉后不再执行对应 Vision 请求") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4),
                      alignment: .leading,
                      spacing: 8) {
                VisionCapabilityTile(icon: "sparkles", title: "场景标签", detail: "SigLIP2 主识别",
                                     isOn: Bindable(settings).visionScene)
                VisionCapabilityTile(icon: "text.viewfinder", title: "文字 OCR", detail: "截图、票据、书页",
                                     isOn: Bindable(settings).visionOCR)
                VisionCapabilityTile(icon: "qrcode.viewfinder", title: "二维码 / 条码", detail: "内容并入搜索",
                                     isOn: Bindable(settings).visionBarcode)
                VisionCapabilityTile(icon: "person.crop.rectangle", title: "人物与构图", detail: "特写 / 半身 / 全身",
                                     isOn: Bindable(settings).visionPeople)
                VisionCapabilityTile(icon: "cube.transparent", title: "物体检测", detail: "标签不足时补充",
                                     isOn: Bindable(settings).visionObjects)
                VisionCapabilityTile(icon: "doc.text.viewfinder", title: "证件与票据", detail: "发票 / 证件校验",
                                     isOn: Bindable(settings).visionDocuments)
                VisionCapabilityTile(icon: "paintpalette", title: "颜色", detail: "主色统计",
                                     isOn: Bindable(settings).visionColors)
                VisionCapabilityTile(icon: "point.3.connected.trianglepath.dotted", title: "特征向量",
                                     detail: "相似与语义检索",
                                     isOn: Bindable(settings).visionEmbedding)
            }
            Text("物体检测默认关闭：只在标签不足时补充，开启会多出约 12% 的分析耗时。")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    var visionQualityCard: some View {
        visionCard("识别质量与关键词") {
            visionRow("OCR 语言", detail: "语言越多越慢，只勾常用") {
                Menu {
                    ForEach(Self.ocrLanguages, id: \.code) { item in
                        Toggle(item.title, isOn: ocrLanguageBinding(item.code))
                    }
                } label: {
                    Text(ocrLanguageSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            visionDivider
            visionRow("只识别文档区域", detail: "先裁出文档再 OCR，小字命中更高") {
                HStack(spacing: 8) {
                    Picker("", selection: Bindable(settings).visionDocumentMinRatio) {
                        Text("15%").tag(0.15)
                        Text("25%").tag(0.25)
                        Text("35%").tag(0.35)
                    }
                    .labelsHidden()
                    .frame(width: 96)
                    Toggle("", isOn: Bindable(settings).visionDocuments)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            visionDivider
            visionRow("分析图边长", detail: "越大越准，也越慢") {
                Picker("", selection: Bindable(settings).visionAnalysisPixel) {
                    Text("800").tag(800)
                    Text("1200").tag(1200)
                    Text("1600").tag(1600)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            visionDivider
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("分类置信度")
                            .font(.system(size: 12))
                        Text("调高标签更准但更少")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Slider(value: Bindable(settings).visionConfidence, in: 0.05...0.40)
                        .frame(width: 150)
                    Text(String(format: "%.2f", settings.visionConfidence))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                ThresholdSample(threshold: settings.visionConfidence)
            }
            visionDivider
            visionRow("每张标签上限", detail: "影响关键词噪声") {
                Picker("", selection: Bindable(settings).visionMaxTags) {
                    Text("10").tag(10)
                    Text("20").tag(20)
                    Text("30").tag(30)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 130)
            }
            visionDivider
            visionToggle("自动写入关键词", detail: "从白名单标签里挑，不是所有标签都写",
                         isOn: Bindable(settings).visionAutoKeywords)
            visionRow("每张自动关键词上限", detail: nil) {
                Picker("", selection: Bindable(settings).visionAutoKeywordLimit) {
                    Text("1").tag(1)
                    Text("3").tag(3)
                    Text("5").tag(5)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 96)
                .disabled(!settings.visionAutoKeywords)
            }
            visionDivider
            visionToggle("把 OCR 文本也写入关键词",
                         detail: "搜索发票号、门票编码时更直接",
                         isOn: Bindable(settings).visionOCRToKeywords)
            visionDivider
            visionToggle("只补未标注照片",
                         detail: "关闭后重跑会覆盖已有自动标签",
                         isOn: Bindable(settings).visionOnlyUnlabeled)
            visionDivider
            visionRow("白名单词表", detail: "\(tagCatalogCount) 个可写标签 · 随模型安装，只写这些") {
                Button {
                    showTagList.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(settings.visionAutoKeywords ? "已启用" : "未启用")
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundStyle(settings.visionAutoKeywords ? Color.accentColor : Color.secondary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                .help("看看这份词表里都有哪些标签")
                .popover(isPresented: $showTagList, arrowEdge: .bottom) {
                    TagCatalogPopover(query: $tagQuery)
                }
            }
        }
    }

    var visionPerformanceCard: some View {
        visionCard("性能与相似") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("相似照片阈值")
                        .font(.system(size: 12))
                    Text("越高越严格，用于相似照片与重复分组预览")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Slider(value: Bindable(settings).visionSimilarThreshold, in: 0.80...0.98)
                    .frame(width: 150)
                Text(String(format: "%.2f", settings.visionSimilarThreshold))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
            ThresholdSample(threshold: settings.visionSimilarThreshold)
            visionDivider
            visionRow("相似返回数量", detail: "一次最多列出几张候选") {
                Picker("", selection: Bindable(settings).visionSimilarCount) {
                    Text("12").tag(12)
                    Text("24").tag(24)
                    Text("48").tag(48)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 130)
            }
            visionDivider
            visionToggle("语义结果参与统一搜索", detail: "关闭后只用关键词与元数据",
                         isOn: Bindable(settings).visionSemanticSearch)
            visionDivider
            HStack {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("重新分析全部照片")
                        .font(.system(size: 12))
                    Text(store.isAnalyzingIntelligence ? "正在后台分析…" : "按当前识别能力与阈值重扫标签、文字与特征向量")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新分析…") { confirmReanalyze = true }
                    .controlSize(.small)
                    .disabled(!store.canAnalyzeIntelligence || store.isAnalyzingIntelligence)
            }
        }
    }

    static let ocrLanguages: [(code: String, title: String)] = [
        ("zh-Hans", "简中"), ("zh-Hant", "繁中"), ("en-US", "英文"), ("ja-JP", "日文")
    ]

    var ocrLanguageSummary: String {
        let codes = Set(settings.visionOCRLanguages.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces)
        })
        let titles = Self.ocrLanguages.filter { codes.contains($0.code) }.map(\.title)
        return titles.isEmpty ? "简中" : titles.joined(separator: " · ")
    }

    func ocrLanguageBinding(_ code: String) -> Binding<Bool> {
        Binding(
            get: {
                settings.visionOCRLanguages
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .contains(code)
            },
            set: { enabled in
                var codes = Set(settings.visionOCRLanguages.split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces)
                })
                if enabled { codes.insert(code) } else { codes.remove(code) }
                if codes.isEmpty { codes.insert("zh-Hans") }
                settings.visionOCRLanguages = codes.sorted().joined(separator: ",")
            }
        )
    }

    func visionCard<Content: View>(_ title: String,
                                           note: String? = nil,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                if let note {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .padding(.horizontal, 24)
    }

    func visionToggle(_ title: String,
                              detail: String? = nil,
                              isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    func visionRow<Trailing: View>(_ title: String,
                                           detail: String? = nil,
                                           @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12))
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }

    var visionDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.06))
            .frame(height: 0.5)
    }

    // MARK: - 数据与来源

    var connectedSourceCount: Int {
        var count = 0
        if !cloud.networkMounts.isEmpty { count += 1 }
        if !cloud.localMounts.isEmpty { count += 1 }
        if !store.catalogModel.sources.isEmpty { count += 1 }
        if !store.tvModel.playlists.isEmpty { count += 1 }
        if AtlasCatalogLibrary.shared.isLoaded { count += 1 }
        return count
    }

    /// 环图的图例：颜色块 + 名称 + 实际占用，统计完之前用骨架。
    func legendRow(_ title: String, bytes: Int64, color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 10.5))
            Spacer(minLength: 6)
            if statsReady {
                Text(byteText(bytes))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                SettingsSkeleton(width: 40, height: 7)
            }
        }
        .frame(width: 196)
    }

    /// 星图资料库文件体积：只读文件属性，不打开数据库。
    var atlasFileSizeText: String? {
        guard let path = AtlasCatalogLibrary.shared.path,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else { return nil }
        return byteText(size.int64Value)
    }
}


/// 识别能力卡：图标 + 标题 + 小字，右上角小开关；整卡可点。
struct VisionCapabilityTile: View {
    let icon: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                        .frame(width: 20, height: 20)
                        .background((isOn ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Spacer(minLength: 0)
                    Toggle("", isOn: $isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .allowsHitTesting(false)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.40) : Color.primary.opacity(0.07),
                                  lineWidth: 0.9)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}


/// 白名单词表：可搜索的标签网格，只读展示，不改词表。
struct TagCatalogPopover: View {
    @Binding var query: String

    private var tags: [PhotoTagDefinition] {
        PhotoTagCatalog.shared?.tags ?? []
    }

    private var filtered: [PhotoTagDefinition] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return tags }
        return tags.filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || $0.group.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索标签", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text("\(tags.count) 个可写标签 · 自动关键词只会从这里挑")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 4)],
                          alignment: .leading,
                          spacing: 4) {
                    ForEach(Array(filtered.prefix(400).enumerated()), id: \.offset) { _, tag in
                        Text(tag.title)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                }
            }
            .frame(height: 190)
            .scrollIndicators(.never)
        }
        .padding(12)
        .frame(width: 300)
    }
}
