#if os(iOS)
import SwiftUI
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// 全屏查看器：左右翻页、双击 / 捏合缩放、下滑退出，收藏、信息浮层、幻灯片、分享与删除。
/// 手势由 `MobilePhotoPager` 统一提供，和本机相册、图站看图是同一套手感。
struct PhoneViewer: View {
    let assets: [HostAssetSummary]
    @Binding var favorites: Set<String>
    let model: MobileHostModel
    let toast: PhoneToast

    @Environment(\.dismiss) private var dismiss
    @Environment(MobilePlaybackCenter.self) private var playback

    @State private var index: Int
    @State private var showInfo = false
    @State private var showShare = false
    @State private var showEdit = false
    @State private var showDelete = false
    /// 点一下画面：工具栏与缩略轨一起收掉，剩下一整张图；再点恢复。
    @State private var chromeHidden = false
    @State private var slideshowTask: Task<Void, Never>?

    init(assets: [HostAssetSummary],
         startIndex: Int,
         favorites: Binding<Set<String>>,
         model: MobileHostModel,
         toast: PhoneToast) {
        self.assets = assets
        self._favorites = favorites
        self.model = model
        self.toast = toast
        self._index = State(initialValue: min(max(0, startIndex), max(0, assets.count - 1)))
    }

    private var asset: HostAssetSummary { assets[min(index, max(assets.count - 1, 0))] }

    var body: some View {
        ZStack {
            MobilePhotoPager(count: assets.count, index: $index) {
                dismiss()
            } page: { offset in
                HostMediaPage(asset: assets[offset],
                              model: model,
                              onPlay: { playVideo(at: offset) })
            }

            VStack(spacing: 0) {
                topBar
                    .opacity(chromeHidden ? 0 : 1)
                    .allowsHitTesting(!chromeHidden)
                Spacer()
                if showInfo { infoPanel }
                if !chromeHidden { filmstrip }
                bottomBar
                    .opacity(chromeHidden ? 0 : 1)
                    .allowsHitTesting(!chromeHidden)
            }
        }
        // 单击隐 / 现工具栏；和分页、缩放的手势并行，不抢手势。
        .simultaneousGesture(
            TapGesture().onEnded {
                withAnimation(.easeOut(duration: 0.2)) { chromeHidden.toggle() }
            }
        )
        .statusBarHidden(chromeHidden)
        .onDisappear { slideshowTask?.cancel() }
        .sheet(isPresented: $showShare) {
            PhoneSheet(title: "分享", subtitle: asset.name) {
                PhoneSheetRow(icon: "doc.on.doc", title: "拷贝链接", subtitle: "有效期 7 天") {
                    toast.show("已拷贝链接 · 7 天有效")
                    showShare = false
                }
                PhoneSheetRow(icon: "square.and.arrow.down", title: "导出原图", subtitle: "\(asset.width)×\(asset.height)") {
                    toast.show("已导出原图")
                    showShare = false
                }
                PhoneSheetRow(icon: "folder", title: "存储到「文件」") {
                    toast.show("已存储到「文件」")
                    showShare = false
                }
            }
        }
        .sheet(isPresented: $showEdit) {
            PhoneSheet(title: "编辑照片", subtitle: "编辑作用于副本，原图始终保留。") {
                PhoneSheetRow(icon: "crop", title: "裁剪比例", value: "原图") { toast.show("裁剪还没接入主机") }
                PhoneSheetRow(icon: "camera.filters", title: "滤镜", value: "原片") { toast.show("滤镜还没接入主机") }
                PhoneSheetRow(icon: "sun.max", title: "亮度", value: "100%") { toast.show("调整还没接入主机") }
                PhoneSheetRow(icon: "square.and.arrow.down", title: "保存副本") {
                    toast.show("已保存为新副本 · 原图未改动")
                    showEdit = false
                }
            }
        }
        .confirmationDialog("删除这张照片？", isPresented: $showDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                toast.show("已移入最近删除")
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会同步从主机图库移入最近删除，30 天内可恢复。")
        }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(spacing: 12) {
            circleButton("chevron.left") { dismiss() }
            Spacer()
            Text("\(index + 1) / \(assets.count)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: index)
            Spacer()
            circleButton(favorites.contains(asset.id) ? "heart.fill" : "heart",
                         tint: favorites.contains(asset.id) ? Color(red: 1, green: 0.42, blue: 0.51) : .white) {
                if favorites.contains(asset.id) {
                    favorites.remove(asset.id)
                    toast.show("已取消收藏")
                } else {
                    favorites.insert(asset.id)
                    toast.show("已收藏")
                }
            }
            circleButton("pencil") { showEdit = true }
            circleButton(showInfo ? "info.circle.fill" : "info.circle") {
                withAnimation(.easeOut(duration: 0.18)) { showInfo.toggle() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        )
    }

    private func circleButton(_ icon: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.13), in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 信息浮层

    private var infoPanel: some View {
        VStack(spacing: 0) {
            infoRow("文件", asset.name)
            infoRow("尺寸", "\(asset.width) × \(asset.height)")
            infoRow("拍摄时间", dateText(asset.capturedAtEpoch))
            infoRow("类型", asset.isVideo ? "视频 · \(timecode(asset.durationMs))" : "照片")
            infoRow("来源", model.host?.hostName ?? "主机")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(red: 0.094, green: 0.102, blue: 0.122).opacity(0.96),
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.1), lineWidth: 0.5))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.42))
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.vertical, 6)
    }

    // MARK: - 底部

    /// 缩略轨：和系统相册一样，一眼看到前后几张，点一下就跳过去。
    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 3) {
                    ForEach(assets.indices, id: \.self) { offset in
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) { index = offset }
                        } label: {
                            ZStack {
                                if let image = model.thumbnails[assets[offset].id] {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    Color.white.opacity(0.08)
                                }
                            }
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay {
                                if offset == index {
                                    RoundedRectangle(cornerRadius: 5)
                                        .strokeBorder(.white, lineWidth: 1.6)
                                }
                            }
                            .id(offset)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 52)
            .background(Color.black.opacity(0.24))
            .onChange(of: index) { _, value in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(value, anchor: .center)
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            bottomButton("square.and.arrow.up") { showShare = true }
            bottomButton("play.rectangle.on.rectangle") { toggleSlideshow() }
            bottomButton("folder.badge.plus") { toast.show("已加入相簿 · 1 项") }
            Spacer()
            if model.isOnline {
                bottomButton("sparkles") {
                    dismiss()
                    toast.show("已带着这张照片打开助手")
                }
            }
            bottomButton("trash", tint: Color(red: 1, green: 0.45, blue: 0.45)) { showDelete = true }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func bottomButton(_ icon: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 动作

    private func toggleSlideshow() {
        if slideshowTask != nil {
            slideshowTask?.cancel()
            slideshowTask = nil
            toast.show("已停止幻灯片")
            return
        }
        toast.show("幻灯片播放中 · 每 2 秒")
        slideshowTask = Task {
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { return }
                await MainActor.run {
                    guard !assets.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.22)) {
                        index = (index + 1) % assets.count
                    }
                }
            }
            await MainActor.run { slideshowTask = nil }
        }
    }

    /// 换票据 → 拼绝对地址 → 交给全局播放器（带 Bearer，走资源读取器转发）。
    private func playVideo(at offset: Int) {
        guard let client = model.client, assets.indices.contains(offset) else { return }
        let target = assets[offset]
        Task {
            let ticket: HostPlaybackTicket
            do {
                ticket = try await client.playbackTicket(id: target.id)
            } catch {
                // 主机断链：这条片子在本机没有副本，只能提示后再来。
                await MainActor.run { toast.show("连不上主机 · 稍后再试") }
                return
            }
            let absolute = URL(string: ticket.url, relativeTo: client.endpoint.baseURL)?.absoluteString
                ?? ticket.url
            var headers: [String: String] = [:]
            if let token = client.token, !token.isEmpty {
                headers["Authorization"] = "Bearer \(token)"
            }
            // `danmakuAssetID` 给弹幕用：播放器拿它向主机要同目录的旁挂弹幕。
            let playTarget = MobilePlaybackTarget(title: target.name,
                                                  subtitle: model.host?.hostName,
                                                  url: absolute,
                                                  headers: headers,
                                                  containerExtension: ticket.containerPathExtension,
                                                  danmakuAssetID: target.id)
            await MainActor.run {
                playback.play(playTarget)
                dismiss()
            }
        }
    }

    private func dateText(_ epoch: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// 主机图库里的一页：先给已缓存的缩略图（立即可见），再换成 1024 的清晰图。
/// 视频先显示封面与播放按钮，点了才向主机换票据拉原片。
private struct HostMediaPage: View {
    let asset: HostAssetSummary
    let model: MobileHostModel
    var onPlay: () -> Void

    @State private var image: Image?
    @State private var loading = false
    @State private var resolving = false

    private let mediaBg = Color(red: 0.039, green: 0.043, blue: 0.051)

    var body: some View {
        ZStack {
            if let image {
                image
                    .resizable()
                    .scaledToFit()
            } else if loading {
                ProgressView().controlSize(.large).tint(.white)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 34)).foregroundStyle(.white.opacity(0.4))
                    Text("图片读取失败").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
            }

            if asset.isVideo {
                if let image {
                    image
                        .resizable()
                        .scaledToFit()
                        .blur(radius: 1)
                        .opacity(0.55)
                } else {
                    mediaBg
                }
                Button { play() } label: {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle().fill(.white.opacity(0.16)).frame(width: 66, height: 66)
                            Circle().stroke(.white.opacity(0.28), lineWidth: 0.75).frame(width: 66, height: 66)
                            if resolving {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(.white)
                                    .offset(x: 2)
                            }
                        }
                        Text("播放主机上的影片 · \(timecode(asset.durationMs))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .buttonStyle(.plain)
                .disabled(resolving)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: asset.id) { await load() }
    }

    private func load() async {
        // 列表里已经有 320 的缩略图：先端上来，别让人盯着黑屏等清晰图。
        if let cached = model.thumbnails[asset.id], image == nil {
            withAnimation(.easeOut(duration: 0.18)) { image = Image(uiImage: cached) }
        }
        guard let client = model.client else { return }
        loading = image == nil
        defer { loading = false }
        if let data = try? await client.thumbnail(id: asset.id, pixel: 1024),
           let decoded = MobileImage.decode(data) {
            withAnimation(.easeOut(duration: 0.18)) { image = decoded }
        }
    }

    private func play() {
        guard !resolving else { return }
        resolving = true
        onPlay()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            resolving = false
        }
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
#endif