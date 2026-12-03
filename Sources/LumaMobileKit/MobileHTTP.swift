#if os(iOS)
import Foundation
import LumaContentCore
import LumaSourceKit

/// 轻量 HTTP：直播列表、频道台标这类普通外链。
/// 统一走 `HTTPSourceTransport` 的 UA / 超时 / 重试 / 自签策略，不再自带一条会话。
package enum MobileHTTP {
    package static func data(_ url: URL,
                             headers: [String: String] = [:],
                             allowsInsecure: Bool = false,
                             timeout: TimeInterval = 15) async throws -> Data {
        let profile = RequestProfile(userAgent: RequestProfile.browser.userAgent,
                                     trustSelfSigned: allowsInsecure)
        do {
            let response = try await HTTPSourceTransport.shared.send(
                HTTPTransportRequest(url: url, headers: headers, timeout: timeout),
                profile: profile,
                retryPolicy: HTTPRetryPolicy(maxRetries: 1, baseDelay: 0.4)
            )
            return response.data
        } catch let error as SourceError {
            throw SourceError.unavailable(error.localizedDescription)
        }
    }
}
#endif