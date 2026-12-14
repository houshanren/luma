import Foundation

/// 直播字幕的一条字幕：时间轴相对「开始拉流」的时刻（秒）。
package struct LiveSubtitleCue: Equatable, Sendable {
    package let start: Double
    package let end: Double
    /// 识别出的原文。
    package let source: String
    /// 译文；中文频道与翻译失败时为空。
    package let translated: String

    package init(start: Double, end: Double, source: String, translated: String) {
        self.start = start
        self.end = end
        self.source = source
        self.translated = translated
    }

    /// 界面上要显示的字幕：优先译文，没有就显示原文。
    package var display: String {
        translated.isEmpty ? source : translated
    }
}

package enum LiveSubtitleError: LocalizedError {
    case unavailable(String)
    case audio(String)

    package var errorDescription: String? {
        switch self {
        case .unavailable(let message): return "直播字幕不可用：\(message)"
        case .audio(let message): return "抽取音轨失败：\(message)"
        }
    }
}

/// 直播字幕流水线：ffmpeg 抽 16kHz 单声道 PCM → whisper 识别 → OPUS-MT 翻译。
///
/// 按 5 秒一块处理：电视台新闻的语速下，5 秒大约两三句，识别与翻译加起来 1 秒左右，
/// 字幕滞后 1.5～2 秒。块更大延迟就明显了，更小块则识别会缺上下文。
package final class LiveSubtitleEngine: @unchecked Sendable {
    /// 一块音频的时长（秒）与对应字节数（16kHz × 16bit × 单声道）。
    package static let chunkSeconds: Double = 5
    private static let bytesPerSample = 2
    private static let sampleRate = 16_000
    private static var chunkBytes: Int { sampleRate * bytesPerSample * Int(chunkSeconds) }
    private static let systemCertificate = "/etc/ssl/cert.pem"

    private let ffmpeg: String
    private let streamURL: String
    private let asr: WhisperASR
    private let translator: OpusMT?
    private let language: String
    /// 读 stdout 的队列（会一直阻塞），与干活的队列分开，否则处理块永远排不上。
    private let readQueue = DispatchQueue(label: "luma.live.subtitle.read")
    private let workQueue = DispatchQueue(label: "luma.live.subtitle.work")
    private var inFlight = 0

    private let lock = NSLock()
    private var process: Process?

    /// - Parameters:
    ///   - language: 识别语言（"en" / "zh" / "ja" / "ko"）。中文台不需要翻译。
    ///   - translator: 传 nil 表示只出原文（中文台）。
    package init(ffmpeg: String, streamURL: String, language: String,
                 asr: WhisperASR, translator: OpusMT?) {
        self.ffmpeg = ffmpeg
        self.streamURL = streamURL
        self.language = language
        self.asr = asr
        self.translator = translator
    }

    /// 开始拉流并按块产出字幕；调用方取消 Task 即停止并杀掉 ffmpeg。
    package func cues() -> AsyncStream<LiveSubtitleCue> {
        AsyncStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffmpeg)
            process.arguments = [
                "-hide_banner", "-loglevel", "error", "-nostdin",
                // 本机中转把分片地址写成 /p?u=<token>，扩展名不在 ffmpeg 的 HLS 白名单里，
                // 不放开就会被逐片拒掉（"not in allowed_segment_extensions"）。
                "-allowed_extensions", "ALL",
                // 中转要先把分片整段下载完再回；跨境慢源单段可能十几秒，
                // 默认读超时会直接判失败，放宽到 20 秒。
                "-rw_timeout", "20000000",
                "-i", streamURL,
                "-vn", "-ac", "1", "-ar", String(Self.sampleRate),
                "-f", "s16le", "pipe:1"
            ]
            let output = Pipe()
            process.standardOutput = output
            // 排查抽流问题时设 LUMA_SUBTITLE_DEBUG=1，把 ffmpeg 的日志原样打出来。
            if ProcessInfo.processInfo.environment["LUMA_SUBTITLE_DEBUG"] != nil {
                let errors = Pipe()
                process.standardError = errors
                errors.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if !data.isEmpty { FileHandle.standardError.write(data) }
                }
            } else {
                process.standardError = FileHandle.nullDevice
            }
            // 内置 ffmpeg 的 CA 包是空的，https 线路一律 certificate verify failed；
            // 指到系统证书链即可（-tls_verify 0 对 https 的 HLS 不生效）。
            var environment = ProcessInfo.processInfo.environment
            if FileManager.default.fileExists(atPath: Self.systemCertificate) {
                environment["SSL_CERT_FILE"] = Self.systemCertificate
            }
            process.environment = environment

            lock.lock()
            self.process = process
            lock.unlock()

            do {
                try process.run()
            } catch {
                continuation.finish()
                return
            }

            // 读线程只负责攒够一块就交给处理队列，处理串行执行避免积压。
            var buffer = Data()
            let handle = output.fileHandleForReading
            /// 按音频在流里的位置编号：字幕时间用「块序号 × 块长」，
            /// 不用处理完成的墙钟，否则识别慢一点就会把整句标到错误的时间上。
            var readIndex = 0

            func flush(_ chunk: Data, index: Int) {
                lock.lock()
                let busy = inFlight
                if busy < 2 { inFlight += 1 }
                lock.unlock()
                // 识别跟不上实时（积压两块）时丢掉这一块：字幕宁可少一句，也不要越拖越旧。
                guard busy < 2 else { return }

                let start = Double(index) * Self.chunkSeconds
                let end = start + Self.chunkSeconds
                workQueue.async { [weak self] in
                    defer {
                        self?.lock.lock()
                        self?.inFlight -= 1
                        self?.lock.unlock()
                    }
                    guard let self, let samples = Self.floatSamples(from: chunk) else { return }
                    guard let text = try? self.asr.transcribe(samples, language: self.language),
                          !text.isEmpty, !Self.isNoise(text) else { return }
                    var translated = ""
                    if let translator = self.translator, !self.language.hasPrefix("zh") {
                        translated = (try? translator.translate(text)) ?? ""
                    }
                    continuation.yield(LiveSubtitleCue(start: start, end: end,
                                                       source: text, translated: translated))
                }
            }

            readQueue.async {
                while true {
                    let data = handle.availableData
                    if data.isEmpty { break }
                    buffer.append(data)
                    while buffer.count >= Self.chunkBytes {
                        let chunk = buffer.prefix(Self.chunkBytes)
                        buffer.removeFirst(Self.chunkBytes)
                        let index = readIndex
                        readIndex += 1
                        flush(Data(chunk), index: index)
                    }
                }
                continuation.finish()
            }

            continuation.onTermination = { [weak self] _ in
                self?.stop()
            }
        }
    }

    package func stop() {
        lock.lock()
        let running = process
        process = nil
        lock.unlock()
        if let running, running.isRunning {
            running.terminate()
        }
    }

    /// master 列表里挑码率最低的一档：识别只要音轨，高清分片只会拖慢实时性。
    package static func lowestBitrateVariant(of master: URL,
                                             headers: [String: String]) async -> URL {
        var request = URLRequest(url: master)
        request.timeoutInterval = 8
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let text = String(data: data, encoding: .utf8),
              text.contains("#EXT-X-STREAM-INF") else { return master }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var best: (bandwidth: Int, url: URL)?
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF") {
            guard index + 1 < lines.count,
                  !lines[index + 1].hasPrefix("#"),
                  let url = URL(string: lines[index + 1], relativeTo: master)?.absoluteURL else {
                continue
            }
            var bandwidth = Int.max
            if let range = line.range(of: "BANDWIDTH=") {
                let digits = line[range.upperBound...].prefix { $0.isNumber }
                bandwidth = Int(digits) ?? Int.max
            }
            if best == nil || bandwidth < best!.bandwidth {
                best = (bandwidth, url)
            }
        }
        return best?.url ?? master
    }

    /// s16le → 归一化 float32，whisper 只吃 [-1, 1]。
    private static func floatSamples(from data: Data) -> [Float]? {
        guard data.count >= bytesPerSample else { return nil }
        return data.withUnsafeBytes { raw -> [Float] in
            let int16 = raw.bindMemory(to: Int16.self)
            return int16.map { Float($0) / 32768 }
        }
    }

    /// whisper 对静音/音乐会给这些标记，不该上屏。
    private static func isNoise(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let markers = ["[BLANK_AUDIO]", "(silence)", "[ Silence ]", "[Music]", "(音乐)", "♪"]
        return markers.contains { trimmed.caseInsensitiveCompare($0) == .orderedSame || trimmed == $0 }
    }
}