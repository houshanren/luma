import AppKit

/// 打印命令（⌘P）。
///
/// 放在 Features 而不是 `Store/`：这里要构造 AppKit 的 `PhotoPrintView` 并驱动 `NSPrintOperation`，
/// 属于桌面表现层；`LibraryStore` 只提供 `photos(forIDs:)` 这类数据接口。
extension LibraryStore {
    /// 打印所选项目（⌘P）：每张照片一页，等比缩放居中。
    func printCommand() {
        let items = photos(forIDs: commandTargetIDs)
        guard !items.isEmpty else {
            showToast("没有可打印的项目")
            return
        }
        let localItems = items.filter { !$0.isCloud }
        guard !localItems.isEmpty else {
            showToast("云端项目请先导出后再打印")
            return
        }

        let printView = PhotoPrintView(items: localItems)
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        info.topMargin = 30
        info.bottomMargin = 30
        info.leftMargin = 30
        info.rightMargin = 30
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true

        let operation = NSPrintOperation(view: printView, printInfo: info)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.jobTitle = "拾光照片"
        operation.run()
    }
}