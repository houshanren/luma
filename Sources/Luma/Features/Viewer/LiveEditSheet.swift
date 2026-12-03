import SwiftUI
import AppKit
import AVFoundation
import AVKit
import UniformTypeIdentifiers

/// 实况照片编辑最小集（C3）：选关键帧、静音、裁剪前 3 秒、导出副本。
///
/// 与原片解耦：所有操作都只产出新文件（封面 PNG / 实况视频 MOV），
/// 不改动图库里的实况照片本身，用户对比满意后再自行替换。
struct LiveEditSheet: View {
    @Environment(LibraryStore.self) private var store
    let photo: PhotoItem

    @Environment(\.dismiss) private var dismiss

    @State private var asset: AVURLAsset?
    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    /// 关键帧时刻：导出封面用的那一帧。
    @State private var keyTime: Double = 0
    /// 裁剪起点：0 表示完整时长。
    @State private var startTime: Double = 0
    @State private var mute = false
    @State private var isPlaying = false
    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    @State private var status: String?

    private var sourceURL: URL? {
        guard let url = LibraryPaths.livePhotoURL(for: photo),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }
    private var trimmedDuration: Double { max(0, duration - startTime) }
    private var canExport: Bool { asset != nil && !isExporting && trimmedDuration >= 0.2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 18) {
                preview
                controls
            }
            .padding(20)
            Divider()
            footer
        }
        .frame(width: 660)
        .task { await load() }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("实况照片编辑")
                    .font(.system(size: 16, weight: .semibold))
                Text(photo.displayFilename)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: 预览

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black)
                if let player {
                    VideoPlayer(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    ProgressView().controlSize(.small).tint(.white)
                }
            }
            .frame(width: 320, height: 200)
            HStack(spacing: 10) {
                Button(isPlaying ? "暂停" : "从裁剪起点播放") {
                    togglePlayback()
                }
                .controlSize(.small)
                .disabled(player == nil)
                Text("静音只影响预览，不写回原片")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: 控制

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            sliderRow(title: "关键帧", value: $keyTime, range: 0...max(duration, 0.1)) {
                seek(to: keyTime)
            }

            HStack(spacing: 8) {
                Button("取中间") {
                    keyTime = duration / 2
                    seek(to: keyTime)
                }
                .controlSize(.small)
                Button("取开头") {
                    keyTime = 0
                    seek(to: 0)
                }
                .controlSize(.small)
                Spacer()
            }

            Divider()

            sliderRow(title: "裁剪起点", value: $startTime, range: 0...max(duration - 0.2, 0.1)) {
                seek(to: startTime)
            }

            HStack(spacing: 8) {
                Text("裁剪后时长")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(formatted(trimmedDuration))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                Spacer()
                Button("裁剪前 3 秒") {
                    startTime = min(3, max(0, duration - 0.2))
                    seek(to: startTime)
                }
                .controlSize(.small)
                Button("恢复完整时长") {
                    startTime = 0
                    seek(to: 0)
                }
                .controlSize(.small)
            }

            Toggle("静音（预览与导出都不带声音）", isOn: $mute)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .onChange(of: mute) { _, newValue in
                    player?.isMuted = newValue
                }

            if let status {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sliderRow(title: String, value: Binding<Double>,
                           range: ClosedRange<Double>,
                           onChange: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatted(value.wrappedValue))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range) { editing in
                if !editing { onChange() }
            }
        }
    }

    // MARK: 底部

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                Task { await exportKeyframe() }
            } label: {
                Label("导出关键帧…", systemImage: "photo")
            }
            .disabled(asset == nil || isExporting)

            Spacer()

            if isExporting {
                ProgressView(value: exportProgress)
                    .frame(width: 140)
            }

            Button("导出实况副本…") {
                Task { await exportTrimmedCopy() }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!canExport)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: 播放

    private func seek(to seconds: Double) {
        guard let player else { return }
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        player.seek(to: CMTime(seconds: startTime, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        isPlaying = true
    }

    // MARK: 加载

    private func load() async {
        guard let url = sourceURL else {
            status = "找不到实况照片的配对视频"
            return
        }
        let loaded = AVURLAsset(url: url)
        asset = loaded
        let seconds = (try? await loaded.load(.duration).seconds) ?? 0
        duration = max(0.2, seconds)
        keyTime = 0
        startTime = 0
        let item = AVPlayerItem(asset: loaded)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.isMuted = mute
        player = newPlayer
        newPlayer.pause()
        // 播到结尾自动回到暂停态，再点播放会从裁剪起点重来。
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            Task { @MainActor in isPlaying = false }
        }
    }

    // MARK: 导出

    private func exportKeyframe() async {
        guard let asset else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (photo.displayFilename as NSString).deletingPathExtension + "-关键帧.png"
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let output = panel.url else { return }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 4096, height: 4096)
        let time = CMTime(seconds: keyTime, preferredTimescale: 600)
        do {
            let result = try await generator.image(at: time)
            let image = NSImage(cgImage: result.image, size: .zero)
            guard let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else {
                status = "无法编码关键帧"
                return
            }
            try png.write(to: output)
            status = "已导出关键帧：\(output.lastPathComponent)"
            store.showToast("已导出关键帧")
        } catch {
            status = "关键帧导出失败：\(error.localizedDescription)"
        }
    }

    private func exportTrimmedCopy() async {
        guard let asset else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (photo.displayFilename as NSString).deletingPathExtension + "-实况.mov"
        panel.allowedContentTypes = [.quickTimeMovie]
        guard panel.runModal() == .OK, let output = panel.url else { return }

        isExporting = true
        exportProgress = 0
        status = nil
        defer { isExporting = false }

        do {
            let composition = AVMutableComposition()
            let range = CMTimeRange(start: CMTime(seconds: startTime, preferredTimescale: 600),
                                    end: CMTime(seconds: duration, preferredTimescale: 600))
            if let video = asset.tracks(withMediaType: .video).first,
               let track = composition.addMutableTrack(withMediaType: .video,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(range, of: video, at: .zero)
                track.preferredTransform = video.preferredTransform
            }
            if !mute, let audio = asset.tracks(withMediaType: .audio).first,
               let track = composition.addMutableTrack(withMediaType: .audio,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid) {
                try track.insertTimeRange(range, of: audio, at: .zero)
            }

            try? FileManager.default.removeItem(at: output)
            guard let session = AVAssetExportSession(asset: composition,
                                                     presetName: AVAssetExportPresetHighestQuality) else {
                status = "无法创建导出任务"
                return
            }
            session.outputURL = output
            session.outputFileType = .mov

            let progressTask = Task { @MainActor in
                while !Task.isCancelled, session.status == .exporting || session.status == .waiting {
                    exportProgress = Double(session.progress)
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
            }
            await session.export()
            progressTask.cancel()
            exportProgress = 1

            if session.status == .completed {
                status = "已导出：\(output.lastPathComponent)"
                store.showToast("已导出实况副本")
            } else {
                status = "导出失败：\(session.error?.localizedDescription ?? "未知错误")"
            }
        } catch {
            status = "导出失败：\(error.localizedDescription)"
        }
    }

    private func formatted(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00.0" }
        let minutes = Int(seconds) / 60
        let rest = seconds - Double(minutes * 60)
        return String(format: "%d:%04.1f", minutes, rest)
    }
}