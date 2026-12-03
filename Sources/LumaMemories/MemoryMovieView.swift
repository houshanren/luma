import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LumaContentCore
import LumaDomain

/// 回忆影片的转场：交叉淡入 / 推近 / 横移。
package enum MemoryTransition: String, CaseIterable, Identifiable {
    case crossfade
    case zoom
    case slide

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .crossfade: return "交叉淡入"
        case .zoom: return "推近"
        case .slide: return "横移"
        }
    }

    var transition: AnyTransition {
        switch self {
        case .crossfade:
            return .opacity
        case .zoom:
            return .asymmetric(insertion: .scale(scale: 1.05).combined(with: .opacity),
                               removal: .opacity)
        case .slide:
            return .asymmetric(insertion: .move(edge: .trailing),
                               removal: .move(edge: .leading))
        }
    }

    var animation: Animation {
        switch self {
        case .crossfade: return .easeInOut(duration: 0.6)
        case .zoom: return .easeOut(duration: 0.65)
        case .slide: return .easeInOut(duration: 0.55)
        }
    }
}

/// 全窗口回忆影片：Ken Burns 推进 + 可选转场 + 本地配乐。
/// 宿主能力由 `MemoryHost` 注入，不直接依赖 App 的 `LibraryStore`。
package struct MemoryMovieView<Host: MemoryHost>: View {
    @EnvironmentObject private var host: Host

    package let memory: PhotoMemory

    package init(memory: PhotoMemory) {
        self.memory = memory
    }

    @State private var index = 0
    @State private var isPlaying = true
    @State private var progress: Double = 0
    @State private var images: [Int: NSImage] = [:]
    @State private var keyMonitor: Any?
    @State private var kenBurnsScale: CGFloat = 1
    @State private var kenBurnsOffset: CGSize = .zero
    @State private var style: MemoryStyle = .classic
    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    /// 可编辑片段：默认是回忆里的全部照片，用户可以在播放前删减。
    @State private var clips: [PhotoItem] = []
    @State private var showsClipEditor = false
    /// 转场、配乐与每段时长都记忆上次的选择。
    @AppStorage("memoryTransition") private var transitionRaw = MemoryTransition.crossfade.rawValue
    @AppStorage("memoryMusicPath") private var musicPath = ""
    @AppStorage("memoryClipSeconds") private var secondsPerClip: Double = 4.0

    private var transition: MemoryTransition {
        MemoryTransition(rawValue: transitionRaw) ?? .crossfade
    }

    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    private var photos: [PhotoItem] { clips.isEmpty ? memory.photos : clips }
    private var current: PhotoItem? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    package var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image = images[index] {
                GeometryReader { proxy in
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(kenBurnsScale)
                        .offset(kenBurnsOffset)
                        .clipped()
                }
                .ignoresSafeArea()
                .clipped()
                .id(index)
                .transition(transition.transition)
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)

            if style.showsLetterbox {
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        Color.black.frame(height: proxy.size.height * 0.09)
                        Spacer(minLength: 0)
                        Color.black.frame(height: proxy.size.height * 0.09)
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack {
                topBar
                Spacer()
                bottomBar
            }
            .padding(20)

            if isExporting {
                exportOverlay
            }
        }
        .onAppear {
            style = memory.style
            if clips.isEmpty { clips = memory.photos }
            preload(after: 0)
            loadImage(at: 0)
            startKenBurns()
            installKeyMonitor()
            // 配乐：上次选过的文件还在就接着用。
            if !musicPath.isEmpty, FileManager.default.fileExists(atPath: musicPath) {
                MemoryAudioPlayer.shared.load(URL(fileURLWithPath: musicPath))
                MemoryAudioPlayer.shared.play()
            }
        }
        .onDisappear {
            removeKeyMonitor()
            MemoryAudioPlayer.shared.pause()
        }
        .onReceive(timer) { _ in
            guard isPlaying, !isExporting else { return }
            progress += 0.05 / max(1.0, secondsPerClip)
            if progress >= 1 {
                advance(1)
            }
        }
        .onChange(of: index) { _, newValue in
            loadImage(at: newValue)
            preload(after: newValue)
            startKenBurns()
        }
    }

    private var exportOverlay: some View {
        VStack(spacing: 12) {
            ProgressView(value: exportProgress)
                .frame(width: 240)
                .tint(.white)
            Text("正在导出回忆影片… \(Int(exportProgress * 100))%")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
            Text("导出期间请保持窗口打开")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
    }

    /// 按当前风格推进 Ken Burns，切换风格或换页都会重新开始这一段动画。
    private func startKenBurns() {
        let range = style.zoomRange
        kenBurnsScale = range.start
        kenBurnsOffset = .zero
        let horizontal: CGFloat = index % 2 == 0 ? 1 : -1
        let vertical: CGFloat = index % 4 < 2 ? 1 : -1
        let travel = style.panAmount * 900
        withAnimation(.easeInOut(duration: max(1.0, secondsPerClip))) {
            kenBurnsScale = range.end
            kenBurnsOffset = CGSize(width: horizontal * travel, height: vertical * travel * 0.5)
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(memory.title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                Text(memory.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
            }
            Spacer()

            Menu {
                ForEach(MemoryStyle.allCases) { option in
                    Button {
                        style = option
                        startKenBurns()
                    } label: {
                        if option == style {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Label(option.title, systemImage: option.icon)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: style.icon)
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(style.title)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("回忆风格")

            // 转场：交叉淡入 / 推近 / 横移。
            Menu {
                ForEach(MemoryTransition.allCases) { option in
                    Button {
                        transitionRaw = option.rawValue
                    } label: {
                        if option == transition {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(transition.title)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("转场效果")

            // 片段编辑：删减照片、调整每段时长。
            Button {
                showsClipEditor.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("\(photos.count) 段")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsClipEditor, arrowEdge: .bottom) {
                clipEditor
            }
            .help("编辑片段：删减照片、调整每段时长")

            // 本地配乐。
            Menu {
                Button("选择本地音乐…") {
                    if let url = MemoryAudioPlayer.shared.chooseFile() {
                        musicPath = url.path
                        MemoryAudioPlayer.shared.load(url)
                        if isPlaying { MemoryAudioPlayer.shared.play() }
                    }
                }
                if !musicPath.isEmpty {
                    Button("移除配乐") {
                        musicPath = ""
                        MemoryAudioPlayer.shared.clear()
                    }
                }
            } label: {
                Image(systemName: musicPath.isEmpty ? "music.note" : "music.note.list")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(musicPath.isEmpty ? "选择本地音乐作为配乐" : "当前配乐：\(MemoryAudioPlayer.shared.title ?? "")")

            Button {
                exportMovie()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(isExporting)
            .help("导出为视频…")

            Button {
                host.activeMemory = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(Color.white.opacity(0.16), in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(isExporting)
            .help("退出回忆 (Esc)")
        }
    }

    /// 片段编辑面板：缩略图可删、时长可调。
    private var clipEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("片段")
                    .font(.system(size: 12, weight: .semibold))
                Text("\(clips.count) 段")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复全部") {
                    clips = memory.photos
                    images = [:]
                    index = 0
                    progress = 0
                    loadImage(at: 0)
                    startKenBurns()
                }
                .controlSize(.small)
                .disabled(clips.count == memory.photos.count)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { offset, photo in
                        ClipThumb(photo: photo) { removeClip(at: offset) }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(height: 80)
            HStack(spacing: 8) {
                Text("每段时长")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Slider(value: $secondsPerClip, in: 2...8, step: 0.5) { editing in
                    guard !editing else { return }
                    progress = 0
                    startKenBurns()
                }
                Text(String(format: "%.1f 秒", secondsPerClip))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 400)
    }

    private func removeClip(at offset: Int) {
        guard clips.indices.contains(offset), clips.count > 1 else { return }
        clips.remove(at: offset)
        images = [:]
        if index >= clips.count { index = max(0, clips.count - 1) }
        progress = 0
        loadImage(at: index)
        startKenBurns()
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2))
                    Capsule().fill(Color.white.opacity(0.9))
                        .frame(width: max(0, proxy.size.width * min(1, progress)))
                }
            }
            .frame(height: 3)

            HStack(spacing: 18) {
                controlButton("backward.end.fill", help: "上一张 (←)") { advance(-1) }
                controlButton(isPlaying ? "pause.fill" : "play.fill",
                              help: isPlaying ? "暂停 (空格)" : "播放 (空格)") {
                    setPlaying(!isPlaying)
                }
                controlButton("forward.end.fill", help: "下一张 (→)") { advance(1) }
                Spacer()
                if !photos.isEmpty {
                    Text("\(min(index + 1, photos.count)) / \(photos.count)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
        .disabled(isExporting)
    }

    /// 把当前回忆渲染为无声 mp4，尺寸 1280×720、24fps。
    private func exportMovie() {
        guard !isExporting else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = memory.title + ".mp4"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let wasPlaying = isPlaying
        isPlaying = false
        isExporting = true
        exportProgress = 0
        // 渲染 + 编码是分钟级任务：登记到统一任务中心，导出期间切页也能看到进度。
        let jobID = host.beginSourceJob(
            SourceJob(sourceID: .library(host.memoryJobPath),
                      kind: .export,
                      title: "导出回忆影片",
                      isCancellable: false),
            cancel: nil
        )

        var snapshot = memory
        snapshot.photos = photos
        let chosenStyle = style
        Task {
            do {
                try await MemoryExporter.export(memory: snapshot, style: chosenStyle,
                                                secondsPerClip: secondsPerClip, to: url) { value in
                    Task { @MainActor in
                        exportProgress = value
                        host.updateSourceJob(jobID,
                                             completed: nil,
                                             total: nil,
                                             message: "正在导出 \(Int((value * 100).rounded()))%",
                                             fraction: value)
                    }
                }
                await MainActor.run {
                    isExporting = false
                    isPlaying = wasPlaying
                    host.finishSourceJob(jobID, message: "已导出 \(url.lastPathComponent)")
                    host.showToast("已导出「\(url.lastPathComponent)」")
                }
            } catch {
                await MainActor.run {
                    isExporting = false
                    isPlaying = wasPlaying
                    host.failSourceJob(jobID, message: error.localizedDescription)
                    host.showToast("导出失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func controlButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.12), in: Circle())
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func advance(_ delta: Int) {
        guard !photos.isEmpty else { return }
        progress = 0
        withAnimation(transition.animation) {
            index = (index + delta + photos.count) % photos.count
        }
    }

    /// 播放状态与配乐一起切换。
    private func setPlaying(_ playing: Bool) {
        isPlaying = playing
        if playing {
            MemoryAudioPlayer.shared.play()
        } else {
            MemoryAudioPlayer.shared.pause()
        }
    }

    private func loadImage(at position: Int) {
        guard images[position] == nil, photos.indices.contains(position) else { return }
        let photo = photos[position]
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                MemoryFrameLoader.image(for: photo, maxPixel: 2600)
            }.value
            if let loaded {
                images[position] = loaded
            }
        }
    }

    private func preload(after position: Int) {
        guard !photos.isEmpty else { return }
        let next = (position + 1) % photos.count
        loadImage(at: next)
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = NSApp.keyWindow, event.window === window else { return event }
            guard window.attachedSheet == nil else { return event }
            // 导出期间不响应快捷键，避免误关窗口打断写入。
            if isExporting { return nil }

            if event.keyCode == 53 {
                host.activeMemory = nil
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard !flags.contains(.command), flags.intersection([.option, .control]).isEmpty else {
                return event
            }
            switch event.keyCode {
            case 123, 126:
                advance(-1)
                return nil
            case 124, 125:
                advance(1)
                return nil
            case 49:
                setPlaying(!isPlaying)
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

/// 片段面板里的一小格胶片：缩略图 + 右上角删除。
private struct ClipThumb: View {
    let photo: PhotoItem
    let onRemove: () -> Void

    @State private var image: NSImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.16))
                }
            }
            .frame(width: 96, height: 72)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white, .black.opacity(0.55))
            }
            .buttonStyle(.plain)
            .padding(3)
            .help("从回忆中移除这一段")
        }
        .task {
            image = await Task.detached(priority: .utility) {
                MemoryFrameLoader.image(for: photo, maxPixel: 240)
            }.value
        }
    }
}
