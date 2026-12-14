import Foundation
import COnnxRuntime

/// 找 onnxruntime 的 dylib：优先环境变量，其次 .app 里的 Resources/lib，最后仓库 Vendor。
///
/// dylib 不入库（build.sh 按需下载），所以找不到时必须能优雅失败——字幕不可用，
/// 而不是让整个 App 起不来。
package enum ONNXRuntimeLoader {
    package static let fileName = "libonnxruntime.1.20.1.dylib"

    package static func candidates() -> [String] {
        var paths: [String] = []
        if let override = ProcessInfo.processInfo.environment["LUMA_ONNXRUNTIME"], !override.isEmpty {
            paths.append(override)
        }
        if let resources = Bundle.main.resourceURL {
            paths.append(resources.appendingPathComponent("lib/\(fileName)").path)
            // 内置或下载安装的运行时都在 Models/Runtimes 下（build.sh 与 ModelInstaller 同一口径）。
            paths.append(resources.appendingPathComponent("Models/Runtimes/onnxruntime/lib/\(fileName)").path)
        }
        // 运行时按需下载后放在 Application Support/Luma/Models/Runtimes 下
        // （与 ModelRegistry 的目录口径一致）。
        if let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first {
            paths.append(support.appendingPathComponent("Luma/Models/Runtimes/onnxruntime/lib/\(fileName)").path)
        }
        paths.append(FileManager.default.currentDirectoryPath + "/Vendor/onnxruntime/lib/\(fileName)")
        return paths
    }

    package static func resolve() -> String? {
        candidates().first { FileManager.default.fileExists(atPath: $0) }
    }

    package static var installHint: String {
        "缺 ONNX 运行时，在功能提示里下载即可"
    }
}