import SwiftUI
import AppKit

// MARK: - 本机目录（本地存储）流程
//
// 本地存储与网络存储是两条独立入口：这里只选择「本机来源」，
// 微信 / 钉钉 / 飞书按候选目录自动定位，任意文件夹交给用户自己挑。

/// 本地存储的来源：常见聊天应用自动定位，或任意本机文件夹。
enum LocalDirectorySource: String, CaseIterable, Identifiable {
    case wechat
    case dingtalk
    case feishu
    case folder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wechat: return "微信"
        case .dingtalk: return "钉钉"
        case .feishu: return "飞书"
        case .folder: return "任意文件夹"
        }
    }

    var subtitle: String {
        switch self {
        case .wechat, .dingtalk, .feishu: return "自动定位聊天图片与视频"
        case .folder: return "自己挑一个目录"
        }
    }

    var symbol: String {
        switch self {
        case .wechat: return "message.fill"
        case .dingtalk: return "bubble.left.and.bubble.right.fill"
        case .feishu: return "paperplane.fill"
        case .folder: return "folder"
        }
    }

    /// 聊天应用的数据目录随版本变化：按候选顺序探测，命中第一个存在的即用；
    /// 都找不到就让用户手动选择文件夹，不做任何写入。
    var candidates: [String] {
        let home = NSHomeDirectory()
        switch self {
        case .wechat:
            return [
                // 4.x：xwechat_files/<账号>/msg/...
                "\(home)/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files",
                // 3.x：FileStorage 下按年份分目录
                "\(home)/Library/Containers/com.tencent.xinWeChat/Data/Library/Application Support/com.tencent.xinWeChat"
            ]
        case .dingtalk:
            return [
                "\(home)/Library/Containers/com.alibaba.DingTalkMac/Data/Documents",
                "\(home)/Library/Containers/com.alibaba.DingTalkMac/Data/Library/Application Support/DingTalkMac",
                "\(home)/Library/Application Support/DingTalkMac"
            ]
        case .feishu:
            return [
                "\(home)/Library/Containers/com.bytedance.desktop.feishu/Data/Documents",
                "\(home)/Library/Containers/com.bytedance.desktop.feishu/Data/Library/Application Support/Feishu",
                "\(home)/Library/Application Support/Feishu",
                "\(home)/Library/Application Support/Lark"
            ]
        case .folder:
            return []
        }
    }

    var isApp: Bool { self != .folder }
}

extension CloudSetupWizardView {
    @ViewBuilder
    var localDirectoryContent: some View {
        if step == 0 {
            localSourceStep
        } else {
            localDirectoryConfirmStep
        }
    }

    // MARK: 选择来源

    private var localSourceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("选择本机来源")
                .font(.system(size: 13, weight: .semibold))
            Text("拾光只读取图片与视频，不会修改、移动或删除任何文件。微信、钉钉、飞书会自动定位聊天数据目录；微信自己加密的 .dat 文件无法识别，会被自动跳过。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                ForEach(LocalDirectorySource.allCases) { source in
                    localSourceCard(source)
                }
            }

            if !localRootPath.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localRootPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if localDirectoryVerified {
                        Label("目录可读", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.green)
                    }
                }
            }

            if localAttempted && !localDirectoryVerified {
                localFailurePanel
            }

            if localSource == .folder && localRootPath.isEmpty && !localAttempted {
                Button("选择文件夹…") { pickLocalDirectory() }
            }
        }
    }

    private func localSourceCard(_ source: LocalDirectorySource) -> some View {
        let selected = localSource == source
        let detected = localDetected[source] != nil
        return Button {
            chooseLocalSource(source)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: source.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.title)
                        .font(.system(size: 12.5, weight: .medium))
                    Text(source.isApp ? (detected ? "已自动找到" : source.subtitle) : source.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(10)
            .frame(height: 60)
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(selected
                          ? AnyShapeStyle(Color.accentColor.opacity(0.12))
                          : AnyShapeStyle(Color.primary.opacity(0.05)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .stroke(selected ? Color.accentColor.opacity(0.55) : Color.clear,
                            lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var localFailurePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localFailureText)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("重试") { retryLocalAccess() }
                    .font(.system(size: 11))
                Button("选择文件夹…") { pickLocalDirectory() }
                    .font(.system(size: 11))
                if localAccessDenied || localSource.isApp {
                    Button("打开完全磁盘访问设置") { openFullDiskAccessSettings() }
                        .font(.system(size: 11))
                }
            }
            if localAccessDenied {
                Text("授权后点「重试」即可生效，无需重启。若仍提示无权限，请确认已在列表中勾选的是「拾光」（而非其他同名进程），然后退出并重新打开拾光。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localFailureText: String {
        if localAccessDenied {
            return "没有读取该目录的权限。请在「系统设置 › 隐私与安全性 › 完全磁盘访问」里勾选拾光，然后点「重试」。"
        }
        if localRootPath.isEmpty {
            return "没有自动找到\(localSource.title)的数据目录。请确认应用已登录并用过聊天，或点「选择文件夹…」手动定位。"
        }
        return "这个目录暂时读不出图片。可以点「重试」，或换一个文件夹。"
    }

    private var localDirectoryConfirmStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("确认并添加")
                .font(.system(size: 13, weight: .semibold))
            labeledField("名称", text: $mountName, prompt: localDefaultName)
            VStack(alignment: .leading, spacing: 6) {
                infoRow("来源", localSource.isApp ? localSource.title : "任意文件夹")
                infoRow("目录", localRootPath)
            }
            Text("只读接入：浏览、缩略图与播放都直接读原文件，不复制、不写回；目录里的文件不会被修改、移动或删除。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 选择与校验

    private var localDefaultName: String {
        if localSource.isApp { return localSource.title }
        let last = URL(fileURLWithPath: localRootPath).lastPathComponent
        return last.isEmpty ? "本地目录" : last
    }

    /// 探测各聊天应用的候选目录：只有真的存在且可读的才会出现在卡片上。
    /// 使用 POSIX `opendir` 而非 `FileManager.fileExists`：后者会缓存 TCC 授权状态，
    /// 用户在「完全磁盘访问」里勾选后进程内不生效；POSIX 调用直接走内核，授权后立刻能读到。
    func detectLocalSources() {
        var hits: [LocalDirectorySource: String] = [:]
        for source in LocalDirectorySource.allCases where source.isApp {
            if let hit = source.candidates.first(where: { LocalDirectoryClient.isReadable($0) }) {
                hits[source] = hit
            }
        }
        localDetected = hits
    }

    func chooseLocalSource(_ source: LocalDirectorySource) {
        localSource = source
        status = nil
        statusIsError = false
        localAttempted = false
        if source == .folder {
            localRootPath = ""
            localDirectoryVerified = false
            localAccessDenied = false
            pickLocalDirectory()
            return
        }
        if localDetected[source] == nil { detectLocalSources() }
        // 微信目录较固定：即便系统还没授予完全磁盘访问、探测不到，也先按已知路径读一次，
        // 好把「没有权限」的引导直接摆出来。
        let path = localDetected[source]
            ?? (source == .wechat ? source.candidates.first : nil)
        if let path {
            applyLocalDirectory(path)
        } else {
            localRootPath = ""
            localDirectoryVerified = false
            localAccessDenied = false
            localAttempted = true
        }
    }

    func pickLocalDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "接入"
        panel.message = "选择要只读接入的本机目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        localSource = .folder
        applyLocalDirectory(url.path)
    }

    /// 授权之后重试：先重新探测聊天目录（权限补上后目录才会可见），再校验选中的目录。
    func retryLocalAccess() {
        detectLocalSources()
        if let path = localDetected[localSource] {
            applyLocalDirectory(path)
        } else if !localRootPath.isEmpty {
            applyLocalDirectory(localRootPath)
        } else {
            localAttempted = true
            status = nil
        }
    }

    func applyLocalDirectory(_ path: String) {
        localRootPath = path
        localDirectoryVerified = false
        localAccessDenied = false
        localAttempted = true
        do {
            _ = try LocalDirectoryClient.list(root: path, relativePath: "")
            localDirectoryVerified = true
            status = nil
            statusIsError = false
            if mountName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                mountName = localDefaultName
            }
        } catch {
            let message = error.localizedDescription
            localAccessDenied = !message.isEmpty && message.contains("权限")
            // 权限问题由下方引导面板完整呈现，不再重复一条红色状态。
            status = localAccessDenied ? nil : message
            statusIsError = !localAccessDenied
        }
    }

    func openFullDiskAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: 添加

    func addLocalDirectory() {
        guard !localRootPath.isEmpty else {
            status = "请先选择本机目录"
            statusIsError = true
            return
        }
        let error = store.saveCloudMount(existing: nil,
                                         name: mountName,
                                         address: localRootPath,
                                         username: "",
                                         password: "",
                                         kind: .localDirectory)
        if let error {
            status = error
            statusIsError = true
            return
        }
        close()
    }
}
