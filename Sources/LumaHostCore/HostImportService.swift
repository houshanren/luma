import Foundation
import LumaDomain

/// 把「相册回传」接到 `/v1/imports` 上。
///
/// 主机层不认识图库：文件落盘后交给 App 注入的闭包去走同一条导入管线，
/// 由它按内容哈希判断是否已存在，返回资产 id 供手机端把本地资产标记为已回传。
public final class HostImportService {

    /// `(临时文件, 原始文件名, 拍摄时间戳) -> 导入结果`；返回 nil 表示导入失败。
    public typealias Ingest = (URL, String?, Int?) -> HostImportResult?

    public static let importsPath = HostProtocolRules.importsPath

    private let ingest: Ingest

    public init(ingest: @escaping Ingest) {
        self.ingest = ingest
    }

    public func register(on server: HostHTTPServer) {
        // 原片动辄几十 MB：请求体直接落盘，处理完由接收线程删除。
        server.enableStreaming(for: Self.importsPath)
        server.route("POST", Self.importsPath) { [weak self] request in
            guard let self else { return .error(500, "service released") }
            return self.handle(request)
        }
    }

    private func handle(_ request: HostHTTPRequest) -> HostHTTPResponse {
        let name = request.query["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let takenAt = Int(request.query["takenAt"] ?? "")
        var file = request.bodyFile
        var ephemeral: URL?

        // 兼容小体积请求（或测试里直接带 body）：没有走流式落盘时自己写一份。
        if file == nil, !request.body.isEmpty {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("luma-import-\(UUID().uuidString).bin")
            do {
                try request.body.write(to: url)
                file = url
                ephemeral = url
            } catch {
                return .error(500, "写入临时文件失败")
            }
        }
        defer {
            if let ephemeral { try? FileManager.default.removeItem(at: ephemeral) }
        }
        guard let file else { return .error(400, "缺少文件内容") }

        guard let result = ingest(file, name, takenAt) else {
            return .error(500, "导入失败")
        }
        return .json(result)
    }
}