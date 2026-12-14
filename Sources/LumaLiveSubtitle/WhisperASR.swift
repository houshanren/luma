import Foundation
import CWhisper

/// 找 whisper 的框架二进制：优先环境变量，其次 .app 的 Frameworks，最后仓库 Vendor。
package enum WhisperLoader {
    package static let frameworkPath = "whisper.framework/Versions/A/whisper"

    package static func candidates() -> [String] {
        var paths: [String] = []
        if let override = ProcessInfo.processInfo.environment["LUMA_WHISPER"], !override.isEmpty {
            paths.append(override)
        }
        if let frameworks = Bundle.main.privateFrameworksURL {
            paths.append(frameworks.appendingPathComponent(frameworkPath).path)
        }
        if let resources = Bundle.main.resourceURL {
            // 内置或下载安装的运行时都在 Models/Runtimes 下（build.sh 与 ModelInstaller 同一口径）。
            paths.append(resources.appendingPathComponent("Models/Runtimes/whisper/\(frameworkPath)").path)
        }
        // 运行时按需下载后放在 Application Support/Luma/Models/Runtimes 下
        // （与 ModelRegistry 的目录口径一致）。
        if let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first {
            paths.append(support.appendingPathComponent("Luma/Models/Runtimes/whisper/\(frameworkPath)").path)
        }
        paths.append(FileManager.default.currentDirectoryPath + "/Vendor/whisper/" + frameworkPath)
        return paths
    }

    package static func resolve() -> String? {
        candidates().first { FileManager.default.fileExists(atPath: $0) }
    }
}

package enum WhisperError: LocalizedError {
    case failure(String)

    package var errorDescription: String? {
        if case .failure(let message) = self { return "whisper：\(message)" }
        return nil
    }
}

/// whisper.cpp 的识别封装：加载一次模型，之后反复喂 16kHz 单声道 PCM。
///
/// 模型与框架都不入库：框架由 build.sh 从官方 XCFramework 里取 macOS 那一片（4.3MB），
/// 模型按需下载。加载失败时抛错，调用方把字幕标记为不可用即可。
package final class WhisperASR {
    private let handle: UnsafeMutableRawPointer

    package init(modelPath: String, threads: Int = 4, useGPU: Bool = true) throws {
        guard let library = WhisperLoader.resolve() else {
            throw WhisperError.failure("找不到 whisper 运行时（在功能提示里下载）")
        }
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw WhisperError.failure("模型不存在：\(modelPath)")
        }
        guard let handle = luma_whisper_open(library, modelPath, Int32(threads), useGPU ? 1 : 0) else {
            throw WhisperError.failure(String(cString: luma_whisper_error()))
        }
        self.handle = handle
    }

    deinit {
        luma_whisper_close(handle)
    }

    /// 识别一段音频。`language` 传 nil 让 whisper 自动判断（"en" / "zh" / "ja" / "ko"）。
    package func transcribe(_ pcm: [Float], language: String? = nil) throws -> String {
        guard !pcm.isEmpty else { return "" }
        let text: UnsafeMutablePointer<CChar>? = pcm.withUnsafeBufferPointer { buffer in
            if let language {
                return language.withCString { code in
                    luma_whisper_transcribe(handle, buffer.baseAddress, Int32(buffer.count), code)
                }
            }
            return luma_whisper_transcribe(handle, buffer.baseAddress, Int32(buffer.count), nil)
        }
        guard let text else {
            throw WhisperError.failure(String(cString: luma_whisper_error()))
        }
        defer { luma_whisper_free_text(text) }
        return String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}