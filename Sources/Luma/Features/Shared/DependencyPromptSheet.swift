import SwiftUI

/// 缺依赖时的统一确认卡：说明要下什么、多大，确认后下载并自动开启。
struct DependencyPromptSheet: View {
    @Environment(LibraryStore.self) private var store
    let requirement: DependencyGate.Requirement

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: requirement.bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("需要下载「\(requirement.title)」")
                        .font(.system(size: 14, weight: .semibold))
                    Text("下载完成后会自动开启；进度显示在左下角任务中心，可以边用边等。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !requirement.components.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(requirement.components) { id in
                        if let descriptor = ModelRegistry.descriptor(id) {
                            HStack(spacing: 8) {
                                Image(systemName: "shippingbox")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Text(descriptor.title)
                                    .font(.system(size: 11.5))
                                Spacer(minLength: 8)
                                Text(descriptor.approxSize)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack {
                Text("合计约 \(sizeText)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("稍后") {
                    store.dependencyGate.cancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("下载并开启") {
                    store.dependencyGate.confirm(store: store)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 420)
    }
}