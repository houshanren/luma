import SwiftUI
import UniformTypeIdentifiers

/// 「打开磁力链接…」：应用内的小卡片，替代原来的系统 NSAlert。
///
/// 粘贴 magnet 直接播放，也可以挑一个本地 `.torrent`；两种入口都走
/// `TorrentPlayback`，提示仍由底部提示条给出。
struct MagnetPromptSheet: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @FocusState private var focused: Bool

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canPlay: Bool {
        trimmed.lowercased().hasPrefix("magnet:?") || trimmed.lowercased().hasSuffix(".torrent")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("打开磁力链接")
                    .font(.system(size: 14, weight: .semibold))
            }

            Text("粘贴 magnet 链接，或选择一个本地的 .torrent 文件。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            TextField("magnet:?xt=urn:btih:…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .focused($focused)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                }
                .onSubmit { playPasted() }

            HStack(spacing: 10) {
                Button("选择 .torrent…") { chooseFile() }
                    .controlSize(.small)
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("播放") { playPasted() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canPlay)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { focused = true }
    }

    private func playPasted() {
        guard canPlay else {
            store.showToast("请输入 magnet 链接，或选择一个 .torrent 文件")
            return
        }
        dismiss()
        if trimmed.lowercased().hasSuffix(".torrent") {
            let path = (trimmed as NSString).expandingTildeInPath
            TorrentPlayback.shared.play(torrentFile: URL(fileURLWithPath: path), in: store)
        } else {
            TorrentPlayback.shared.play(magnet: trimmed, in: store)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let type = UTType(filenameExtension: "torrent") {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        dismiss()
        TorrentPlayback.shared.play(torrentFile: url, in: store)
    }
}