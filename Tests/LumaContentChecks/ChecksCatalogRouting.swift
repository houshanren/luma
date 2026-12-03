import Foundation
import LumaDomain
import LumaSourceKit
import TestSupport

/// 源接入路由：`CatalogProviders.importSources(from:)` 是各端唯一的接入入口，
/// 路由判错就等于「这个站点在所有端都加不进来」。这里只做纯逻辑断言，不发网络请求。
func runCatalogRoutingChecks() {
    expectEqual(CatalogProviders.kind(matching: "https://rou.video/"),
                .rouVideo, "rou.video 路由到肉视频")
    expectEqual(CatalogProviders.kind(matching: "https://www.missav.example/cn"),
                .missav, "missav 域名路由")
    expectEqual(CatalogProviders.kind(matching: "https://javgg.example/"),
                .javgg, "javgg 域名路由")
    expectEqual(CatalogProviders.kind(matching: "https://kubb.tv/"),
                .iyf, "iyf 迁移后的域名仍走爱壹帆")
    expectEqual(CatalogProviders.kind(matching: "https://site.example/api.php/provide/vod/"),
                .maccms, "苹果CMS 接口地址优先于域名特征")
    expectEqual(CatalogProviders.kind(matching: "https://unknown.example/"),
                .ninetyOne, "未识别的地址回落到 91 站")
    expectEqual(CatalogProviders.kind(matching: "https://huangguo.example/"),
                .huangguo, "黄果有自己的路由")

    expect(CatalogProviders.isConfigAddress("https://example.com/fongmi.json"), "JSON 配置走配置解析")
    expect(CatalogProviders.isConfigAddress("https://example.com/sub/config"), "config 路径走配置解析")
    expect(!CatalogProviders.isConfigAddress("https://javgg.example/"), "普通站点不当作配置")
}