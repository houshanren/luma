import Foundation

/// 源解析层与宿主（macOS App）之间的注入点。
///
/// 解析层只依赖 Foundation / LumaDomain / LumaContentCore：日志出口、站点名词典数据与
/// 图库级键值存储都由宿主在启动时注入。iOS 端不注入时退化为「不写日志 / 空词典 / 不持久化」，
/// 抓取与解析本身不受影响。
package enum SourceBridge {
    /// 日志出口：macOS App 注入 `Diagnostics.record`，保持与抽取前完全一致的日志文件与格式。
    package static var logHandler: ((String) -> Void)?

    /// 内置女优名（来自图库内的 `catalog.sqlite`），宿主注入 `CatalogNameDictionary.payload.actresses`。
    package static var actressNames: () -> [String] = { [] }
    /// 内置厂牌名，宿主注入 `CatalogNameDictionary.payload.studios`。
    package static var studioNames: () -> [String] = { [] }
    /// 番号前缀 → 厂牌，宿主注入 `CatalogNameDictionary.payload.codeMakers`。
    package static var codeMakers: () -> [String: String] = { [:] }
    /// 资料库预热，宿主注入 `CatalogNameDictionary.prewarm`。
    package static var prewarmNames: () -> Void = {}

    /// 站点级键值读取，宿主注入 `CatalogStore.data(forKey:)`。
    package static var readValue: (String) -> Data? = { _ in nil }
    /// 站点级键值写入，宿主注入 `CatalogStore.set(_:forKey:)`。
    package static var writeValue: (String, Data?) -> Void = { _, _ in }

    package static func log(_ message: String) {
        logHandler?(message)
    }
}