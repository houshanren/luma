#if os(iOS)
import AVFoundation
import SwiftUI
import LumaMobileKit

/// 本机相册的大图查看器：左右翻页、双击 / 捏合缩放、下滑退出，视频点一下就地播放。
/// 手势由 `MobilePhotoPager` 统一提供，和主机图库、图站看图是同一套手感。
struct PhoneLocalViewer: View {
    let assets: [MobileLocalAsset]

    @Environment(\.dismiss) private var dismiss

    @State private var index: Int
    @State private var showInfo = false
    @State private var favorites: Set<String> = []
    @State private var editing = false

    init(assets: [MobileLocalAsset], startIndex: Int) {
        self.assets = assets
        self._index = State(initialValue: min(max(0, startIndex), max(0, assets.count - 1)))
    }

    private var asset: MobileLocalAsset { assets[min(index, max(assets.count - 1, 0))] }

    var body: some View {
        ZStack {
            MobilePhotoPager(count: assets.count, index: $index) {
                dismiss()
            } page: { offset in
                LocalMediaPage(asset: assets[offset])
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                if showInfo { infoPanel }
            }
        }
        .fullScreenCover(isPresented: $editing) {
            PhonePhotoEditor(asset: asset)
        }
        #if DEBUG
        // 冒烟：SIMCTL_CHILD_LUMA_DEV_EDIT=1 打开第一张照片的编辑页。
        .task {
            guard ProcessInfo.processInfo.environment["LUMA_DEV_EDIT"] == "1",
                  !asset.isVideo else { return }
            try? await Task.sleep(for: .milliseconds(700))
            editing = true
        }
        #endif
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(spacing: 12) {
            circleButton("chevron.left") { dismiss() }
            Text("本机")
                .font(.system(size: 9.5, weight: .bold))
                .kerning(0.6)
                .foregroundStyle(.white.opacity(0.86))
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(.white.opacity(0.14), in: Capsule())
            Spacer()
            Text("\(index + 1) / \(assets.count)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.white.opacity(0.72))
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: index)
            Spacer()
            if !asset.isVideo {
                circleButton("slider.horizontal.3") { editing = true }
            }
            circleButton(favorites.contains(asset.id) ? "heart.fill" : "heart",
                         tint: favorites.contains(asset.id) ? Color(red: 1, green: 0.42, blue: 0.51) : .white) {
                if favorites.contains(asset.id) { favorites.remove(asset.id) }
                else { favorites.insert(asset.id) }
            }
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

    // MARK: - 信息

    private var infoPanel: some View {
        VStack(spacing: 0) {
            infoRow("文件", asset.name)
            infoRow("尺寸", asset.pixelWidth > 0 ? "\(asset.pixelWidth) × \(asset.pixelHeight)" : "—")
            infoRow("拍摄时间", dateText(asset.capturedAt))
            infoRow("类型", asset.isVideo ? "视频 · \(timecode(asset.durationMs))" : "照片")
            infoRow("来源", "iPhone 本机相册")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(red: 0.094, green: 0.102, blue: 0.122).opacity(0.96),
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.1), lineWidth: 0.5))
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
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

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// 本机相册里的一页：照片给原图，视频先给一帧封面与播放按钮，点了就地播放。
private struct LocalMediaPage: View {
    let asset: MobileLocalAsset

    @State private var image: UIImage?
    @State private var loading = false
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var preparingVideo = false
    @State private var videoError: String?

    var body: some View {
        ZStack {
            if asset.isVideo, let player {
                LocalVideoLayer(player: player)
                    .onTapGesture { togglePlayback() }
            } else if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                if asset.isVideo {
                    Button { startPlayback() } label: {
                        VStack(spacing: 10) {
                            ZStack {
                                Circle().fill(.white.opacity(0.16)).frame(width: 66, height: 66)
                                Circle().stroke(.white.opacity(0.28), lineWidth: 0.75)
                                    .frame(width: 66, height: 66)
                                Image(systemName: "play.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(.white)
                                    .offset(x: 2)
                            }
                            Text("播放本机视频 · \(timecode(asset.durationMs))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .buttonStyle(.plain)
                }
            } else if loading {
                ProgressView().controlSize(.large).tint(.white)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 34)).foregroundStyle(.white.opacity(0.4))
                    Text("这张照片读不出来").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
            }

            if preparingVideo {
                VStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("正在准备视频…").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            }
            if let videoError {
                Text(videoError)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 30)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: asset.id) { await load() }
        .onDisappear { stopPlayback() }
    }

    private func load() async {
        stopPlayback()
        image = nil
        loading = true
        defer { loading = false }
        let loaded: UIImage?
        if asset.isVideo {
            loaded = await MobileLocalLibrary.shared.thumbnail(for: asset, pixel: 1200)
        } else {
            loaded = await MobileLocalLibrary.shared.fullImage(for: asset)
        }
        // 淡入而不是硬切：翻到这一页时不会先黑一下再「啪」地出现。
        withAnimation(.easeOut(duration: 0.18)) { image = loaded }
        #if DEBUG
        // 冒烟：SIMCTL_CHILD_LUMA_DEV_AUTOPLAY_VIDEO=1 打开视频后直接起播。
        if ProcessInfo.processInfo.environment["LUMA_DEV_AUTOPLAY_VIDEO"] == "1", asset.isVideo {
            startPlayback()
        }
        #endif
    }

    private func startPlayback() {
        guard asset.isVideo, player == nil, !preparingVideo else { return }
        videoError = nil
        preparingVideo = true
        Task {
            defer { preparingVideo = false }
            guard let item = await MobileLocalLibrary.shared.playerItem(for: asset) else {
                videoError = "这段视频暂时读不出来，可能还在 iCloud 里；等下载完再试。"
                return
            }
            guard !Task.isCancelled else { return }
            let created = AVPlayer(playerItem: item)
            player = created
            created.play()
            isPlaying = true
        }
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    private func stopPlayback() {
        player?.pause()
        player = nil
        isPlaying = false
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// 本机视频的画面层：AVPlayerLayer 铺满，保持等比。
private struct LocalVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> LocalVideoContainer {
        let view = LocalVideoContainer()
        view.backgroundColor = .black
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer.addSublayer(layer)
        view.playerLayer = layer
        return view
    }

    func updateUIView(_ uiView: LocalVideoContainer, context: Context) {
        uiView.playerLayer?.player = player
    }
}

private final class LocalVideoContainer: UIView {
    var playerLayer: AVPlayerLayer?

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer?.frame = bounds
    }
}
#endif