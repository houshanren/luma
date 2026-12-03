import Foundation
import LumaDomain

/// 把主机上的 AI 助手接到 `POST /v1/assistant` 上。
///
/// 只做问答：不带工具、不改文件、不写对话记录。
/// 模型与 Key 都留在主机，手机端只拿回答文本。
public final class HostAssistantService {

    public static let askPath = HostProtocolRules.assistantPath

    /// 一次问答：问题 + 页面上下文 → 回答正文与引擎描述。
    public typealias Ask = (_ question: String, _ context: String) async throws -> (text: String, engine: String)

    private let ask: Ask
    /// 返回 nil 表示可以问；否则是给用户看的原因（没配置模型 / 模型服务没起）。
    private let unavailableReason: () -> String?

    public init(unavailableReason: @escaping () -> String?,
                ask: @escaping Ask) {
        self.unavailableReason = unavailableReason
        self.ask = ask
    }

    public func register(on server: HostHTTPServer) {
        server.route("POST", Self.askPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handleAsk(request)
        }
    }

    private func handleAsk(_ request: HostHTTPRequest) -> HostHTTPResponse {
        guard let body = request.decodeBody(HostAssistantRequest.self) else {
            return .error(400, "请求体不是合法的 JSON")
        }
        let question = body.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return .error(400, "问题不能为空") }
        if let reason = unavailableReason() {
            return .error(503, reason)
        }
        switch runBlocking(question: question, context: body.context ?? "") {
        case .success(let value):
            return .json(HostAssistantReply(answer: value.text, engine: value.engine))
        case .failure(let error as HostAssistantError):
            return .error(error.status, error.message)
        case .failure(let error):
            return .error(502, error.localizedDescription)
        }
    }

    /// 服务线程是同步的；模型推理走 async，这里等结果，最长 3 分钟。
    private func runBlocking(question: String, context: String) -> Result<(text: String, engine: String), Error> {
        let box = ReplyBox()
        let semaphore = DispatchSemaphore(value: 0)
        let ask = self.ask
        Task {
            do {
                box.result = .success(try await ask(question, context))
            } catch {
                box.result = .failure(error)
            }
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 180) == .timedOut {
            return .failure(HostAssistantError.timeout)
        }
        return box.result ?? .failure(HostAssistantError.timeout)
    }
}

private final class ReplyBox: @unchecked Sendable {
    var result: Result<(text: String, engine: String), Error>?
}

public enum HostAssistantError: Error {
    case timeout

    var status: Int { 504 }
    var message: String { "主机 AI 超时，过一会儿再问" }
}