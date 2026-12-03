import AppKit

/// 目录 / 窗口 / 进程级的 AppKit 交互集中在这里。
/// `Store/` 只表达「要做什么」，不再直接持有 `NSWorkspace` / `NSApp`。
enum SystemUIActions {
    /// 在访达里选中给定文件（或文件夹）。
    static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// 交给系统默认应用打开。
    static func openExternal(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// PhotoKit 绑定的是启动那一刻的图库：在「照片」里切库之后，
    /// 拾光必须换一个新进程才能把写入目标切过去。
    static func relaunchApp() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    /// 切换当前主窗口的全屏状态。
    static func toggleKeyWindowFullScreen() {
        (NSApp.keyWindow ?? NSApp.mainWindow)?.toggleFullScreen(nil)
    }

    /// ⌘Z / ⇧⌘Z 先交给正在编辑的文本控件；返回 `true` 表示已被它处理。
    static func forwardTextEdit(redoing: Bool) -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder as? NSTextView,
              let manager = responder.undoManager else { return false }
        if redoing {
            manager.redo()
        } else {
            manager.undo()
        }
        return true
    }
}