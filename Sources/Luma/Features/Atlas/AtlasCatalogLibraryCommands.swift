import AppKit
import UniformTypeIdentifiers

/// 星图资料库的桌面交互：选择文件、在访达显示、失败弹窗。
/// 状态本身留在 `Store/Atlas/AtlasCatalogLibrary.swift`，这里只负责 AppKit 那一层。
extension AtlasCatalogLibrary {
    /// 菜单入口：选文件 → 校验 → 加载；失败直接弹窗说明原因。
    func presentPicker() {
        let panel = NSOpenPanel()
        panel.title = "选择星图资料库"
        panel.message = "选择拾光星图的 catalog.sqlite（内置人物 / 作品资料库）。"
        panel.prompt = "加载"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let sqlite = UTType(filenameExtension: "sqlite") {
            panel.allowedContentTypes = [sqlite, .database]
        }
        if let path {
            panel.directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent()
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !load(url: url) {
            presentError(lastError ?? "加载失败，请换一份 catalog.sqlite 再试。")
        }
    }

    func revealInFinder() {
        guard let path else { return }
        SystemUIActions.revealInFinder([URL(fileURLWithPath: path)])
    }

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "无法加载星图资料库"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}