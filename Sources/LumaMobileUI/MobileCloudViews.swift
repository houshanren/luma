#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit
import LumaSourceKit

// MARK: - 网盘账号列表

struct MobileCloudLibraryView: View {
    /// 作为「我的」里的导航页使用时跳过自带的导航栈与标题栏。
    var embedded = false

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileCloudStore.shared
    @State private var path: [MobileCloudAccount] = []
    @State private var showAdd = false

    var body: some View {
        Group {
            if embedded {
                pageBody
            } else {
                NavigationStack(path: $path) {
                    pageBody
                        .navigationBarHidden(true)
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            MobileCloudAddSheet { account, password in
                store.add(account, password: password)
                toast.show("已添加 \(account.name)")
            }
            .environment(\.phoneTheme, theme)
        }
        .task {
            #if DEBUG
            // 截图与冒烟用：SIMCTL_CHILD_LUMA_DEV_CLOUD_ADDRESS=http://127.0.0.1:8099/webdav
            if path.isEmpty,
               let address = ProcessInfo.processInfo.environment["LUMA_DEV_CLOUD_ADDRESS"],
               !address.isEmpty,
               let normalized = WebDAVClient.normalizedBaseURL(address) {
                if let existing = store.accounts.first {
                    path.append(existing)
                } else {
                    let account = MobileCloudAccount(name: "联调 WebDAV",
                                                     baseURL: normalized.absoluteString,
                                                     username: "")
                    store.add(account, password: "")
                    path.append(account)
                }
            }
            #endif
        }
    }

    private var pageBody: some View {
        VStack(spacing: 0) {
            toolbar
            if store.accounts.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.accounts) { account in
                            accountRow(account)
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
        }
        .background(theme.bg)
        .navigationDestination(for: MobileCloudAccount.self) { account in
            MobileCloudBrowseView(account: account)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text(store.accounts.isEmpty ? "还没有网盘" : "\(store.accounts.count) 个网盘")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
            Spacer()
            Button { showAdd = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11.5, weight: .semibold))
                    Text("接入网盘").font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            PhoneEmptyState(icon: "externaldrive.connected.to.line.below",
                            title: "还没有接入网盘",
                            message: "先支持 WebDAV：群晖、威联通、坚果云、Alist 都行。接入后直接浏览目录、看图、播视频，不走主机。",
                            actionTitle: "添加 WebDAV") {
                showAdd = true
            }
            Text("阿里云盘 / 夸克 / 115 / 百度：解析层已共享，登录界面排队中")
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
                .padding(.top, 2)
            Spacer(minLength: 20)
        }
        .padding(.top, 26)
    }

    private func accountRow(_ account: MobileCloudAccount) -> some View {
        Button {
            path.append(account)
        } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.surface2)
                    .frame(width: 38, height: 38)
                    .overlay(Image(systemName: "externaldrive")
                        .font(.system(size: 15))
                        .foregroundStyle(theme.text2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Text("\(account.kindTitle) · \(account.baseURL)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("删除", role: .destructive) {
                store.remove(account)
                toast.show("已删除 \(account.name)")
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 49)
        }
    }
}

// MARK: - 添加网盘

struct MobileCloudAddSheet: View {
    var onSave: (MobileCloudAccount, String) -> Void

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var allowInsecure = false
    @State private var testing = false
    @State private var errorText: String?

    var body: some View {
        PhoneSheet(title: "接入 WebDAV",
                   subtitle: "地址形如 https://nas.example.com:5006/dav；账号密码只存本机钥匙串。") {
            field("显示名称", placeholder: "家里的 NAS", text: $name)
            field("服务器地址", placeholder: "https://192.168.1.10:5006/dav", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            field("账号", placeholder: "可留空", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            secureField("密码", placeholder: "可留空", text: $password)
            PhoneToggleRow(title: "允许自签名证书", subtitle: "NAS 常用自签证书", isOn: $allowInsecure)
            if let errorText {
                Text(errorText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
            }
            PrimaryButton(title: testing ? "正在连接…" : "连接并保存") {
                Task { await connect() }
            }
            .disabled(testing)
        }
        .environment(\.phoneTheme, theme)
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(theme.text4)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.vertical, 7)
    }

    private func secureField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(theme.text4)
            SecureField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.vertical, 7)
    }

    private func connect() async {
        errorText = nil
        guard let normalized = WebDAVClient.normalizedBaseURL(address) else {
            errorText = "地址格式不对，示例：https://192.168.1.10:5006/dav"
            return
        }
        guard let client = WebDAVClient(baseURLString: address,
                                        username: username,
                                        password: password,
                                        allowsSelfSignedCertificate: allowInsecure) else {
            errorText = "地址格式不对，示例：https://192.168.1.10:5006/dav"
            return
        }
        testing = true
        defer { testing = false }
        do {
            _ = try await client.list(path: "/")
        } catch {
            errorText = "连不上：\(error.localizedDescription)"
            return
        }
        let account = MobileCloudAccount(name: name.isEmpty ? "WebDAV" : name,
                                         baseURL: normalized.absoluteString,
                                         username: username,
                                         allowsInsecureTLS: allowInsecure)
        onSave(account, password)
        dismiss()
    }
}

// MARK: - 目录浏览

struct MobileCloudBrowseView: View {
    let account: MobileCloudAccount

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @Environment(MobilePlaybackCenter.self) private var player
    @State private var path = "/"
    @State private var stack: [String] = []
    @State private var entries: [CloudEntry] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var imageEntry: CloudEntry?
    @State private var didAutoOpen = false

    private var client: WebDAVClient? { MobileCloudStore.shared.client(for: account) }
    private var title: String { stack.last.map(displayName) ?? account.name }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumb
            content
        }
        .background(theme.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load(path)
            await autoOpenForSmokeTest()
        }
        .refreshable { await load(path) }
        .fullScreenCover(item: $imageEntry) { entry in
            MobileCloudImageScreen(account: account, entry: entry)
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            if !stack.isEmpty {
                Button {
                    stack.removeLast()
                    Task { await load(stack.last ?? "/") }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("上一级").font(.system(size: 11.5))
                    }
                    .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            Text(path)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && entries.isEmpty {
            VStack {
                ProgressView().tint(theme.text2).padding(.top, 60)
                Spacer()
            }
        } else if let errorText {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "externaldrive.badge.exclamationmark",
                                title: "打不开这个目录",
                                message: errorText,
                                actionTitle: "重试") {
                    Task { await load(path) }
                }
                Spacer()
            }
            .padding(.top, 30)
        } else if entries.isEmpty {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "folder", title: "这个目录是空的",
                                message: "换个目录，或确认 WebDAV 地址指向了正确的共享路径。")
                Spacer()
            }
            .padding(.top, 30)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        fileRow(entry)
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private func fileRow(_ entry: CloudEntry) -> some View {
        let kind = MobileCloudFileKind.of(entry)
        return Button {
            open(entry, kind: kind)
        } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(theme.surface2)
                    .frame(width: 34, height: 34)
                    .overlay(Image(systemName: icon(for: kind))
                        .font(.system(size: 14))
                        .foregroundStyle(theme.text2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName(entry.name))
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if kind != .folder {
                        Text(metaLine(entry, kind: kind))
                            .font(.system(size: 10))
                            .foregroundStyle(theme.text4)
                    }
                }
                Spacer(minLength: 6)
                if kind == .folder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.text4)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 53)
        }
    }

    private func icon(for kind: MobileCloudFileKind) -> String {
        switch kind {
        case .folder: return "folder"
        case .video: return "play.rectangle"
        case .image: return "photo"
        case .other: return "doc"
        }
    }

    private func metaLine(_ entry: CloudEntry, kind: MobileCloudFileKind) -> String {
        var parts: [String] = []
        if entry.size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
        }
        if let modified = entry.modifiedAt {
            parts.append(modified.formatted(date: .abbreviated, time: .omitted))
        }
        if kind == .other { parts.append("不支持预览") }
        return parts.joined(separator: " · ")
    }

    private func displayName(_ raw: String) -> String {
        raw.split(separator: "/").last.map(String.init) ?? raw
    }

    // MARK: - 打开

    private func open(_ entry: CloudEntry, kind: MobileCloudFileKind) {
        switch kind {
        case .folder:
            stack.append(entry.path)
            Task { await load(entry.path) }
        case .image:
            imageEntry = entry
        case .video:
            playVideo(entry)
        case .other:
            toast.show("这个格式 iOS 解不了：\(entry.name)")
        }
    }

    private func playVideo(_ entry: CloudEntry) {
        guard let client else { return }
        Task {
            do {
                guard let url = try await client.resolveFileURL(path: entry.path) else {
                    toast.show("取不到直链")
                    return
                }
                player.play(MobilePlaybackTarget(title: displayName(entry.name),
                                                subtitle: account.name,
                                                url: url.absoluteString,
                                                headers: client.requestHeaders,
                                                trustSelfSigned: account.allowsInsecureTLS))
            } catch {
                toast.show("播放失败：\(error.localizedDescription)")
            }
        }
    }

    private func autoOpenForSmokeTest() async {
        #if DEBUG
        guard !didAutoOpen else { return }
        didAutoOpen = true
        let env = ProcessInfo.processInfo.environment
        guard let name = env["LUMA_DEV_CLOUD_OPEN"],
              let entry = entries.first(where: { $0.name.contains(name) }) else { return }
        open(entry, kind: MobileCloudFileKind.of(entry))
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if env["LUMA_DEV_CLOUD_OPEN_IMAGE"] == "1",
           let image = entries.first(where: { MobileCloudFileKind.of($0) == .image }) {
            imageEntry = image
        }
        #endif
    }

    private func load(_ target: String) async {
        guard let client else {
            errorText = "账号配置不完整"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            var list = try await client.list(path: target)
            list.sort { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            entries = list
            path = target
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 网盘看图

struct MobileCloudImageScreen: View {
    let account: MobileCloudAccount
    let entry: CloudEntry

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var errorText: String?

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if let image {
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image).resizable().scaledToFit()
                }
                .ignoresSafeArea()
            } else if let errorText {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(errorText).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
                }
            } else {
                ProgressView().tint(.white)
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer()
                Text(entry.name)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .statusBarHidden(true)
        .task { await load() }
    }

    private func load() async {
        if let hit = await MobileCloudStore.shared.cachedImage(account: account, path: entry.path) {
            image = hit
            return
        }
        guard let client = MobileCloudStore.shared.client(for: account) else {
            errorText = "账号配置不完整"
            return
        }
        do {
            let data = try await client.data(path: entry.path)
            guard let decoded = UIImage(data: data) else {
                errorText = "这张图解不了"
                return
            }
            MobileCloudStore.shared.storeImageData(data, account: account, path: entry.path)
            image = decoded
        } catch {
            errorText = error.localizedDescription
        }
    }
}
#endif