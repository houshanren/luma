import SwiftUI
import AppKit

extension AIAssistantView {
    var cases: [CaseCard] {
        if isTVContext { return tvCases }
        if isCinemaContext { return cinemaCases }
        if isNetworkCinemaContext { return networkCinemaCases }
        if isCatalogContext { return catalogCases }
        return libraryCases
    }


    /// 某一批 domain 在动作注册表里的动作数。
    func actionCount(_ domains: [String]) -> Int {
        AICommandRegistry.actions.filter { domains.contains($0.domain) }.count
    }

    /// 当前可执行的动作数：关闭模块的动作既不下发也不计数。
    var enabledActionCount: Int {
        AICommandRegistry.actions.filter { AppModules.isAIDomainEnabled($0.domain) }.count
    }

    var libraryDomain: CapabilityDomain {
        CapabilityDomain(
            id: "library", icon: "photo.stack",
            title: "图库与照片",
            tagline: "检索 · 相簿 · 标记 · 压缩与美化",
            actionCount: actionCount(["photo", "album", "folder"]),
            abilities: ["多条件检索", "统一搜索", "相簿与文件夹", "星级 / 旗标 / 色标",
                        "关键词与标题", "压缩与美化", "图库画像与体检", "旅行与回忆"],
            examples: ["把去年在上海的照片按月份整理成相簿",
                       "把选中的照片设为 4 星并加绿色色标"])
    }

    var cinemaDomain: CapabilityDomain {
        CapabilityDomain(
            id: "cinema", icon: "film.stack",
            title: "本地影院",
            tagline: "目录树 · 刮削匹配 · 片单 · 续看",
            actionCount: actionCount(["cinema"]),
            abilities: ["目录树盘点", "批量刮削匹配", "季集对齐", "多版本合并",
                        "片单与范围", "续看与进度", "跳过片头", "影院体检"],
            examples: ["整理当前影院里未识别的影片，先按季集分组再匹配",
                       "继续播放上次没看完的"])
    }

    var networkCinemaDomain: CapabilityDomain {
        CapabilityDomain(
            id: "networkCinema", icon: "play.rectangle.on.rectangle",
            title: "网络影院",
            tagline: "聚合各影视源 · 跨源搜索 · 续看",
            actionCount: nil,
            abilities: ["影视源清单", "聚合片库", "跨源搜索", "同名多源聚合",
                        "续看记录", "直接播放"],
            examples: ["播放网络影院里上次没看完的那部",
                       "在各影视源里搜《流浪地球 2》并播放"])
    }

    var catalogDomain: CapabilityDomain {
        CapabilityDomain(
            id: "catalog", icon: "sparkles.tv",
            title: "网络资源",
            tagline: "站点分类 · 今日更新 · 稍后看 · 追更",
            actionCount: actionCount(["catalog"]),
            abilities: ["已接入站点", "分类浏览", "跨源搜索", "今日更新",
                        "稍后看", "人物追更", "图集与图文"],
            examples: ["今天网络资源有什么更新？把前三个加入稍后看",
                       "在所有已启用的源里搜一下「沙丘」"])
    }

    var tvDomain: CapabilityDomain {
        CapabilityDomain(
            id: "tv", icon: "tv",
            title: "网络电视",
            tagline: "频道 · 节目单 · 直播 · 收藏",
            actionCount: actionCount(["tv"]),
            abilities: ["直播源", "频道清单", "节目单查询", "今晚节目", "直播播放",
                        "频道收藏", "页面导航"],
            examples: ["今晚有什么好看的？帮我挑几个频道",
                       "播放 CCTV-1，并看看今晚的节目单"])
    }

    /// 当前页面所属领域：决定排序与「当前」标记。
    var currentDomainID: String {
        if isTVContext { return "tv" }
        if isCatalogContext { return "catalog" }
        if isNetworkCinemaContext { return "networkCinema" }
        if isCinemaContext { return "cinema" }
        return "library"
    }

    /// 能力全景：当前领域排第一，其余保持固定顺序，避免面板里跳动。
    /// 关闭的模块不再出现，也不再进入提示词，避免模型去做看不见的操作。
    var domains: [CapabilityDomain] {
        let all = [libraryDomain, cinemaDomain, networkCinemaDomain, catalogDomain, tvDomain]
            .filter { domain in
                switch domain.id {
                case "networkCinema": return AppModules.isEnabled(AppModule.cinema)
                case "catalog": return AppModules.isEnabled(AppModule.catalog)
                case "tv": return AppModules.isEnabled(AppModule.television)
                default: return true
                }
            }
        guard let index = all.firstIndex(where: { $0.id == currentDomainID }) else { return all }
        let rest = all.enumerated().filter { $0.offset != index }.map { $0.element }
        return [all[index]] + rest
    }

    var quickExamples: [String] {
        if isTVContext {
            return ["收藏的频道今晚播什么", "今晚有什么好看的", "播放 CCTV-1", "查一下湖南卫视节目单"]
        }
        if isCinemaContext {
            return ["看看影院整理得怎么样", "继续播放上次没看完的",
                    "整理未识别的影片", "把这部剧设为跳过片头 90 秒"]
        }
        if isNetworkCinemaContext {
            return ["我还有哪些没看完", "播放上次没看完的", "搜一下《沙丘》"]
        }
        if isCatalogContext {
            return ["给我今天的日报", "今天网络资源有什么更新", "播放第一条结果", "把今天新片加入稍后看"]
        }
        return ["做一次图库体检", "给我今天的日报", "我去过哪些旅行", "把 4 星以上照片建成相簿"]
    }

    var isCinemaContext: Bool {
        switch store.sidebarItem {
        case .cinema, .cloudCinema: return true
        default: return false
        }
    }

    var isCatalogContext: Bool {
        switch store.sidebarItem {
        case .catalogSources, .catalogSource: return true
        default: return false
        }
    }

    var isNetworkCinemaContext: Bool {
        store.sidebarItem == .networkCinema
    }

    var isTVContext: Bool {
        store.sidebarItem == .iptv
    }

    var isInspector: Bool { presentation == .inspector }
    /// 副标题里的页面名：工作台整页时保留进入前的页面，避免写「助手 · N 项」。
    var contextAreaTitle: String {
        store.aiSurfaceMode == .workspace ? store.aiWorkspaceOriginTitle : store.sidebarTitle
    }
    /// 窄栏（并排侧栏、叠放卡、小窗口浮窗）：只保留图标与核心操作。
    var isCompact: Bool { effectiveWidth < 660 }
    var effectiveWidth: CGFloat {
        if (fillContainer || isInspector), containerWidth > 0 { return containerWidth }
        return CGFloat(panelWidth)
    }
}
