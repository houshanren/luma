import Foundation
import Observation
import LumaContentCore

/// 组合根：各域 model 与长生命周期 service 在这里构造一次，`LibraryStore` 只做转发。
///
/// 为什么要有它：这些模型以前是 `LibraryStore` 的存储属性，每加一个域就往上帝对象上再挂一个字段，
/// 但它们之间真正的依赖只有少量几个回调（后台任务中心、任务条刷新、任务归档）。
/// 构造与接线集中到这里之后，`LibraryStore` 只剩「图库数据本体 + 转发」。
///
/// 转发都是计算属性（直接取引用），不产生分配，也不参与 Observation 追踪：
/// 网格 / 缩略图这些热路径拿到的还是同一个对象、同一份内存，没有多一层包装。
@MainActor
@Observable
final class AppEnvironment {
    // MARK: - 与具体图库无关的模型

    /// 网盘状态。
    let cloudModel = CloudBrowserModel()
    /// 网络资源（影视源）状态：与网盘并列，但不参与图库索引与扫描。
    let catalogModel = CatalogBrowserModel()
    /// 网络电视：默认开启，内置大陆 / 港 / 台三条公开列表。
    let tvModel = IPTVBrowserModel()
    /// 窗口级瞬时 UI 状态（提示条）：单独成模型，避免 toast 变化带动整棵 Store 观察树重算。
    let chrome = ChromeModel()
    /// 统一后台任务中心：云盘扫描、资源健康 / 日历、影院刮削共用。
    let sourceJobCenter = SourceJobCenter()
    /// 选择状态独立成模型，避免选中项变化导致图库整体刷新。
    let selectionModel = SelectionModel()
    /// 查看器 / 编辑器状态独立成模型。
    let viewerModel = ViewerModel()

    // MARK: - 需要回指图库的模型

    /// 当前图库实例：`LibraryStore.init` 末尾通过 `attach(to:)` 注入。
    /// 只存一次弱引用，模型在图库生命周期内不会被替换。
    @ObservationIgnored private weak var library: LibraryStore?
    @ObservationIgnored private var networkCinemaStorage: NetworkCinemaModel?

    init() {}

    /// 由 `LibraryStore.init` 在末尾调用：把需要回指图库的模型接上。
    func attach(to library: LibraryStore) {
        self.library = library
        if let model = networkCinemaStorage {
            wireNetworkCinema(model)
        }
    }

    /// 网络影院：跨源列表、搜索与 TMDB / 豆瓣资料补全。
    /// 首次访问才构造（与原来的 `lazy var` 一致），构造完接回任务中心与任务条。
    var networkCinemaModel: NetworkCinemaModel {
        if let existing = networkCinemaStorage { return existing }
        let model = NetworkCinemaModel()
        model.jobCenter = sourceJobCenter
        wireNetworkCinema(model)
        networkCinemaStorage = model
        return model
    }

    private func wireNetworkCinema(_ model: NetworkCinemaModel) {
        model.onJobChange = { [weak self] in
            self?.library?.sourceJobRevision &+= 1
        }
        model.onJobFinished = { [weak self] id in
            self?.library?.archiveSourceJob(id)
        }
    }
}