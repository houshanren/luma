import SwiftUI

/// 星图的工具栏分页：与网络电视 / 网络资源共用同一套 HubTabBar，
/// 不再在内容区顶部放第二排胶囊。
struct AtlasHubTabs: View {
    @Environment(AtlasStore.self) private var atlas

    var body: some View {
        HubTabBar(items: AtlasHubTab.allCases,
                  active: atlas.hubTab,
                  title: \.title) { tab in
            withAnimation(.easeOut(duration: 0.18)) {
                atlas.setHubTab(tab)
            }
        }
    }
}