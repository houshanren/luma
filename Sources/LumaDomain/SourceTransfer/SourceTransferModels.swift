import Foundation

/// 三类来源的配置分享范围：一个文件只装同一类，导入时也只接受对应类型，
/// 避免把影视源混进网络资源，或把电视源当成影视源。
///
/// mac 与 iOS 交换的是同一个 `luma.sources` 文件，所以枚举、文件外壳与编解码都放在这里：
/// 两端只保留「从哪读、写到哪、提示什么」。
package enum SourceTransferScope: String, Codable, CaseIterable {
    case catalogResource
    case networkCinema
    case television

    package var title: String {
        switch self {
        case .catalogResource: return "网络资源"
        case .networkCinema: return "网络影院"
        case .television: return "网络电视"
        }
    }

    /// 列表 / 侧栏里用的 SF Symbol。
    package var symbol: String {
        switch self {
        case .catalogResource: return "play.rectangle.on.rectangle"
        case .networkCinema: return "film.stack"
        case .television: return "tv"
        }
    }

    /// 导出文件名的前缀，例如「Luma-网络资源-2026-11-25.json」。
    package var fileNamePrefix: String { "Luma-\(title)" }
}

/// 分享文件外壳：格式标记 + 版本 + 所属范围，方便以后兼容旧文件。
package struct SourceTransferFile<Item: Codable>: Codable {
    package var format: String
    package var version: Int
    package var scope: SourceTransferScope
    package var exportedAt: Date
    package var items: [Item]

    package init(scope: SourceTransferScope, items: [Item]) {
        self.format = SourceTransferJSON.format
        self.version = SourceTransferJSON.supportedVersion
        self.scope = scope
        self.exportedAt = Date()
        self.items = items
    }
}

/// 只用来判定范围与版本的外壳，不参与条目解码。
/// iOS 需要先知道 scope，才知道该按 `CatalogSource` 还是 `TVPlaylist` 解 items。
package struct SourceTransferHeader: Decodable {
    package var format: String
    package var version: Int
    package var scope: SourceTransferScope
}

/// 分享文件的编解码：日期用 ISO8601，文件里的小数不参与，方便人工查看。
package enum SourceTransferJSON {
    package static let format = "luma.sources"
    /// 当前能读写的最高版本。读到更高版本一律拒绝并提示升级。
    package static let supportedVersion = 1

    package struct DecodeError: Error {
        package let message: String
    }

    package static func header(of data: Data) -> SourceTransferHeader? {
        try? JSONDecoder().decode(SourceTransferHeader.self, from: data)
    }

    package static func encode<Item: Codable>(_ scope: SourceTransferScope, items: [Item]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(SourceTransferFile(scope: scope, items: items))
    }

    /// 只解条目、不校验 scope：调用方已经读过 header，并按 header 选定了条目类型。
    package static func items<Item: Codable>(_ type: Item.Type, from data: Data) -> [Item]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SourceTransferFile<Item>.self, from: data))?.items
    }

    package static func decode<Item: Codable>(_ type: Item.Type,
                                             from data: Data,
                                             expecting scope: SourceTransferScope) -> Result<[Item], DecodeError> {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(SourceTransferFile<Item>.self, from: data) else {
            return .failure(DecodeError(message: "文件格式不正确，或者不是拾光导出的配置。"))
        }
        guard file.scope == scope else {
            return .failure(DecodeError(
                message: "这是「\(file.scope.title)」的配置，请到「\(file.scope.title)」页面接入。"))
        }
        guard file.version <= supportedVersion else {
            return .failure(DecodeError(message: "配置版本过新，请更新拾光后再导入。"))
        }
        return .success(file.items)
    }
}

extension CatalogDomain {
    /// 网络资源与网络影院共用同一套来源模型，但分享文件要分开。
    package var transferScope: SourceTransferScope {
        switch self {
        case .networkResource: return .catalogResource
        case .networkCinema: return .networkCinema
        }
    }
}