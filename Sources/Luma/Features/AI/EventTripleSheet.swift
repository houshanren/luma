import SwiftUI
import AppKit

/// 事件识别面板：识别一张就出现一张，同一活动 + 地点自动并进同一张事件卡。
/// 不需要逐项确认：可写图库边说边写关键词；只读图库（系统图库 / 网盘）把三元组存进拾光本机数据库。
struct EventTripleSheet: View {
    @Environment(LibraryStore.self) private var store
    @ObservedObject private var ai = AIAssistCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .padding(18)
        .frame(width: 760, height: 580)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "person.2.badge.gearshape")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(LumaBrand.violet)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("事件识别")
                        .font(.system(size: 14, weight: .semibold))
                    if !ai.eventScopeTitle.isEmpty {
                        Text(ai.eventScopeTitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
                Text(ai.eventStoredLocally
                     ? "边识别边出现，不需要确认；只读图库不改原库，三元组存进拾光本机数据库。"
                     : "边识别边出现，不需要确认；每张识别完即把活动与地点写入关键词，可整批撤销。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            progressBar
            if ai.eventGroups.isEmpty {
                if ai.eventLoading {
                    searching
                } else if let error = ai.eventError {
                    failure(error)
                } else {
                    empty
                }
            } else {
                groupGrid
            }
        }
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            if ai.eventLoading {
                ProgressView(value: Double(ai.eventDone), total: Double(max(1, ai.eventTotal)))
                    .progressViewStyle(.linear)
            }
            HStack(spacing: 6) {
                Text("\(ai.eventDone) / \(ai.eventTotal) 张")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("\(ai.eventGroups.count) 个事件")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                if ai.eventLoading, let status = ai.eventStatus {
                    Text("· \(status)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var searching: some View {
        VStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("正在看第一张照片…")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 20))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 9) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
            Text("还没有识别结果")
                .font(.system(size: 12, weight: .medium))
            Text("在相册 / 文件夹或选中的照片上右键「AI 识别事件」，或直接点重新识别。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var groupGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 10)],
                      alignment: .leading,
                      spacing: 10) {
                ForEach(ai.eventGroups) { group in
                    groupCard(group)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.never)
    }

    private func groupCard(_ group: PhotoEventGroup) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let cover = group.cover {
                PhotoThumbnailView(photo: cover, purpose: .cover(72))
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 72, height: 72)
                    .overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(.tertiary)
                    }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(group.activity)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if group.needsReview {
                        Text("建议看一眼")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.green.opacity(0.85))
                }
                HStack(spacing: 5) {
                    Text(group.setting.isEmpty ? "地点未知" : group.setting)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.teal.opacity(0.10), in: Capsule())
                    Text("\(group.photoIDs.count) 张")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                if !group.participants.isEmpty {
                    Text("参与者：\(group.participants.joined(separator: "、"))")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(ai.eventStoredLocally ? "已存本机" : "已写入关键词：\(group.title)")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        }
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 9) {
            Text("识别在后台继续，关掉面板不影响进度")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
            if ai.eventLoading {
                Button("停止") { store.cancelEventScan() }
                    .controlSize(.small)
            } else {
                Button("重新识别") { store.rerunEventScan() }
                    .controlSize(.small)
                    .disabled(store.lastEventScanTargets.isEmpty)
            }
            Button("关闭") { ai.showEventSheet = false }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
        }
    }
}
