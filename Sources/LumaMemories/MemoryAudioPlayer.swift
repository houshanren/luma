import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// 本地配乐：回忆影片与幻灯片共用。
///
/// 只播放用户自己从磁盘挑的音频文件，不联网、不写入图库。
/// 循环播放，音量固定在一个柔和的档位（配乐不该盖过画面节奏）。
@MainActor
package final class MemoryAudioPlayer {
    package static let shared = MemoryAudioPlayer()

    package private(set) var url: URL?
    private var player: AVAudioPlayer?

    package var isPlaying: Bool { player?.isPlaying ?? false }

    /// 当前配乐的文件名（不含扩展名）；没有配乐时为 nil。
    package var title: String? {
        guard let url else { return nil }
        return url.deletingPathExtension().lastPathComponent
    }

    /// 让用户挑一个本地音频文件。
    package func chooseFile() -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.audio, .wav, .aiff, .mp3, .mpeg4Audio]
        panel.message = "选择一首本地音乐作为配乐"
        panel.prompt = "使用"
        return panel.runModal() == .OK ? panel.url : nil
    }

    package func load(_ url: URL) {
        stop()
        self.url = url
        player = try? AVAudioPlayer(contentsOf: url)
        player?.numberOfLoops = -1
        player?.volume = 0.75
        player?.prepareToPlay()
    }

    package func play() {
        guard let player else { return }
        if !player.isPlaying { player.play() }
    }

    package func pause() {
        player?.pause()
    }

    package func stop() {
        player?.stop()
        player?.currentTime = 0
    }

    /// 断开当前配乐（停止播放并清空）。
    package func clear() {
        stop()
        player = nil
        url = nil
    }
}