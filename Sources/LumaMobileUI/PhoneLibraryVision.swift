#if os(iOS)
import CoreLocation
import LumaDomain
import LumaMobileKit
import Photos
import SwiftUI
import UIKit
import Vision

// MARK: - 聚合页

/// 点开导轨上的「人物 / 场景 / 地点 / 关键词」后的聚合页。
struct PhoneVisionView: View {
    let kind: MobileVisionKind
    /// iPad 内容区直接嵌进来时为 true：不自带 `NavigationStack`。
    var embedded: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme
    @State private var local = MobileLocalLibrary.shared
    @State private var index = MobileVisionIndex.shared
    @State private var selected: String?

    private var summary: MobileVisionSummary {
        index.summary(kind, library: local)
    }

    private var current: MobileVisionGroup? {
        summary.groups.first { $0.id == selected } ?? summary.groups.first
    }

    /// 场景 / 关键词靠分类模型；模型没跑起来时改个说法，别装作「一张都没有」。
    private var degradedEmpty: Bool {
        index.classificationDegraded && (kind == .scene || kind == .keyword)
    }

    private var assets: [MobileLocalAsset] {
        guard let current else { return [] }
        let byID = Dictionary(local.archiveSnapshots().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return current.assetIDs.compactMap { byID[$0] }
    }

    var body: some View {
        PhoneEmbeddedPage(embedded: embedded) { page }
            .presentationDetents([.large])
    }

    private var page: some View {
        ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(kind.hint)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                        .padding(.horizontal, PhoneSpacing.page)
                    if let progress = index.progressText {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.mini)
                            Text(progress)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.text2)
                        }
                        .padding(.horizontal, PhoneSpacing.page)
                    }
                    if summary.groups.isEmpty {
                        PhoneEmptyState(icon: kind.symbol,
                                        title: degradedEmpty ? "本机识别没跑起来" : kind.emptyTitle,
                                        message: degradedEmpty
                                            ? "这台设备上的分类模型暂时不可用，下次打开会自动重试；人脸与地点不受影响。"
                                            : kind.emptyMessage)
                            .padding(.top, 26)
                    } else {
                        chipRow
                        if let current {
                            PhoneLocalAssetGrid(assets: assets, columns: 3, limit: 600)
                                .padding(.horizontal, PhoneSpacing.page)
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task {
                await index.indexIfNeeded(library: local)
            }
    }

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(summary.groups) { group in
                    let active = group.id == current?.id
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { selected = group.id }
                    } label: {
                        HStack(spacing: 5) {
                            Text(group.title)
                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                            Text("\(group.count)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(active ? theme.accent : theme.text3)
                        }
                        .foregroundStyle(active ? theme.text : theme.text2)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(active ? theme.accentSoft : theme.surface2,
                                    in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }
}

#endif