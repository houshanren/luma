import SwiftUI
import AppKit

/// 审计日志浏览：把 `ai/audit.jsonl` 读成可筛的列表。
/// 只读文件，不改日志，也不展示图片内容与 API Key。
struct AIAuditLogSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    private enum Filter: String, CaseIterable, Identifiable {
        case all
        case writes
        case failures

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .writes: return "写操作"
            case .failures: return "失败"
            }
        }
    }

    @State private var filter: Filter = .all
    @State private var records: [AIAuditRecord] = []

    private var filtered: [AIAuditRecord] {
        switch filter {
        case .all: return records
        case .writes: return records.filter(\.isWrite)
        case .failures: return records.filter { !$0.isOK }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            filterBar
            Divider()
            if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, record in
                            row(record)
                            if index < filtered.count - 1 {
                                Divider().opacity(0.3).padding(.leading, 34)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Divider()
            footer
        }
        .frame(width: 680, height: 580)
        .background(.regularMaterial)
        .tint(settings.accentColor)
        .accentColor(settings.accentColor)
        .task { records = store.loadAIAuditRecords(limit: 400) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Color.accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("审计日志")
                    .font(.system(size: 14, weight: .semibold))
                Text("每次工具调用一行；只记工具名、参数摘要与结果")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(Filter.allCases) { item in
                Button {
                    filter = item
                } label: {
                    Text("\(item.title) \(count(of: item))")
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(filter == item ? Color.accentColor.opacity(0.16)
                                                   : Color.primary.opacity(0.05),
                                    in: Capsule())
                        .foregroundStyle(filter == item ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
            Text(records.isEmpty ? "还没有记录" : "最近 \(records.count) 条")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func count(of filter: Filter) -> Int {
        switch filter {
        case .all: return records.count
        case .writes: return records.filter(\.isWrite).count
        case .failures: return records.filter { !$0.isOK }.count
        }
    }

    private func row(_ record: AIAuditRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: record.risk?.symbol ?? "questionmark.circle")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint(record))
                .frame(width: 18, height: 18)
                .background(tint(record).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(record.tool)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    if let risk = record.risk, risk != .read {
                        Text(risk.title)
                            .font(.system(size: 8.5, weight: .medium))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(tint(record))
                            .background(tint(record).opacity(0.12), in: Capsule())
                    }
                    if !record.isOK {
                        Text("失败")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.red)
                    }
                    Spacer(minLength: 4)
                    Text(timeText(record.at))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if !record.summary.isEmpty {
                    Text(record.summary)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if !record.args.isEmpty {
                    Text(record.args)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    private func tint(_ record: AIAuditRecord) -> Color {
        guard let risk = record.risk else { return .secondary }
        switch risk {
        case .read: return .secondary
        case .reversible: return .accentColor
        case .destructive: return .red
        case .external: return .orange
        }
    }

    private func timeText(_ date: Date?) -> String {
        guard let date else { return "—" }
        return Self.timeFormatter.string(from: date)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text(filter == .all ? "还没有审计记录" : "这个筛选项下没有记录")
                .font(.system(size: 11.5, weight: .medium))
            Text("助手每次调用工具都会写一行，记在 ai/audit.jsonl。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("不含图片内容与 API Key；清空对话不会删除日志。")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Button("在 Finder 中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([store.aiAuditLogURL])
            }
            .controlSize(.small)
            Button("完成") {
                dismiss()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()
}
