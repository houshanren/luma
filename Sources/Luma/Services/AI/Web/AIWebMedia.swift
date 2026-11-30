import AppKit
import Foundation
import LumaAI
import LumaDomain

enum AIWebMediaError: LocalizedError {
    case rejected(String)
    case notImage(String)
    case tooLarge
    case visionDisabled
    case network(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .rejected(let message): return message
        case .notImage(let mime): return "这不是可直接理解的图片：\(mime)"
        case .tooLarge: return "图片超过 8 MB，未下载"
        case .visionDisabled: return "图片理解未开启；请在「助手设置 › 模型」里打开「发送压缩图片」并选择支持视觉的模型"
        case .network(let message): return "下载失败：\(message)"
        case .empty: return "图片内容为空"
        }
    }
}

/// 外部媒体：只抓公网 http(s) 图片，交给已配置的视觉模型做一次一次性理解。
/// 不写图库、不落盘（只在本机内存里转成 JPEG data URL）。
enum AIWebMedia {
    static func isImageURL(_ raw: String) -> Bool {
        AIWebSearch.classify(raw) == .image
    }

    /// 下载图片字节；`Content-Type` 必须是 image/*，大小上限 8 MB。
    static func fetchImage(_ url: URL) async throws -> (data: Data, mime: String) {
        switch AIURLGuard.validateResolved(url) {
        case .rejected(let message):
            throw AIWebMediaError.rejected(message)
        case .allowed:
            break
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let guardDelegate = AIURLRedirectGuard()
        let session = URLSession(configuration: configuration,
                                 delegate: guardDelegate,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Luma/2.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8,*/*;q=0.5",
                         forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AIWebMediaError.network("响应不是 HTTP")
            }
            guard (200...299).contains(http.statusCode) else {
                throw AIWebMediaError.network("站点返回 \(http.statusCode)")
            }
            let mime = (http.mimeType ?? "").lowercased()
            guard mime.isEmpty || mime.hasPrefix("image/") else {
                throw AIWebMediaError.notImage(mime)
            }
            var data = Data()
            data.reserveCapacity(256 * 1024)
            let limit = 8 * 1024 * 1024
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit { throw AIWebMediaError.tooLarge }
            }
            guard !data.isEmpty else { throw AIWebMediaError.empty }
            return (data, mime.isEmpty ? "image/unknown" : mime)
        } catch let error as AIWebMediaError {
            throw error
        } catch {
            throw AIWebMediaError.network(error.localizedDescription)
        }
    }

    /// 把外部图片交给视觉模型做一次描述；返回模型原文。
    static func describe(imageURL rawURL: String,
                         prompt: String?,
                         config: AIConfig,
                         apiKey: String) async throws -> String {
        guard let url = URL(string: rawURL) else {
            throw AIWebMediaError.network("不是合法的 URL")
        }
        guard config.requestCapabilities.contains(.vision) else {
            throw AIWebMediaError.visionDisabled
        }
        let (data, _) = try await fetchImage(url)
        guard let image = NSImage(data: data),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let dataURL = AIImageEncoder.jpegDataURL(cgImage: cgImage,
                                                       maxPixel: 1024,
                                                       quality: 0.75) else {
            throw AIWebMediaError.notImage("无法解码为图片")
        }
        var tuned = config
        tuned.maxTokens = min(900, max(256, config.maxTokens))
        tuned.streaming = false
        let question = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = (question?.isEmpty == false ? question! : "请描述这张图片")
            + "\n\n用简体中文回答：主体、场景、画面中的文字（如有）、风格，以及可能的内容类别。"
            + "不要编造看不见的细节；不确定的地方直接说。"
        let request = AIChatRequest(
            config: tuned,
            apiKey: apiKey,
            messages: [
                AIRequestMessage(role: "system",
                                 text: "你是一个严谨的图片理解助手，只描述图片里能确认的内容。"),
                AIRequestMessage(role: "user", text: instruction, images: [dataURL])
            ]
        )
        let provider = AIChatProviderFactory.make(config: tuned)
        let completion = try await provider.complete(request)
        let text = completion.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIWebMediaError.empty }
        return text
    }
}
