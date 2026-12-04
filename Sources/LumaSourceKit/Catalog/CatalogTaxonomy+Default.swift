import Foundation
import LumaDomain

public extension CatalogTaxonomy {
    /// 内置条件表。
    ///
    /// 这是六端唯一的一份「地区 / 类型 / 必看」词表：
    /// - Mac / iOS / iPad 直接读它，不联网；
    /// - Android / Windows 启动时拉主机 `/v1/catalog/taxonomy`，主机内容就是这里；
    /// - 站点分类里出现的同义写法（`港剧` / `中国香港`）在这里归一，界面不需要各自维护一份。
    static let `default` = CatalogTaxonomy(
        regions: [
            term("内地", ["中国大陆", "大陆", "国产片"]),
            term("中国香港", ["香港", "港剧", "港片", "港台"]),
            term("中国台湾", ["台湾", "台剧", "台片"]),
            term("韩国", ["韩剧", "韩片", "韩影"]),
            term("美国", ["美剧", "美片", "好莱坞"]),
            term("日本", ["日剧", "日片", "日影", "日漫"]),
            term("泰国", ["泰剧", "泰片"]),
            term("英国", ["英剧", "英片"]),
            term("法国", ["法剧", "法片"]),
            term("印度", ["印剧", "宝莱坞"]),
            term("俄罗斯", ["俄剧", "俄片"]),
            term("加拿大", ["加剧", "加片"]),
            term("澳大利亚", ["澳剧", "澳片"]),
            term("新加坡", ["新剧", "新片"])
        ],
        genres: [
            term("青春", ["校园", "学生", "青涩"]),
            term("古装", ["古偶", "古代", "宫廷"]),
            term("爱情", ["言情", "恋爱", "甜宠"]),
            term("都市", ["现代", "都市情感"]),
            term("喜剧", ["搞笑", "轻喜剧", "情景喜剧"]),
            term("战争", ["抗战", "军事", "战争片"]),
            term("悬疑", ["推理", "谜案", "疑云"]),
            term("犯罪", ["警匪", "刑侦", "罪案"]),
            term("科幻", ["未来", "太空", "赛博"]),
            term("家庭", ["亲情", "伦理", "家庭剧"]),
            term("动作", ["武打", "枪战", "动作片"]),
            term("历史", ["年代", "史剧", "历史剧"]),
            term("奇幻", ["魔幻", "玄幻", "神话"]),
            term("冒险", ["探险", "夺宝"]),
            term("惊悚", ["悬疑惊悚", "惊悚片"]),
            term("恐怖", ["灵异", "鬼片", "恐怖片"]),
            term("剧情", ["正剧", "文艺", "剧情片"]),
            term("纪录片", ["纪实", "纪录", "人文"]),
            term("动画", ["动漫", "国漫", "日漫", "番剧"]),
            term("武侠", ["功夫", "江湖", "武侠剧"]),
            term("年代", ["民国", "知青", "年代剧"]),
            term("军旅", ["军营", "部队"]),
            term("谍战", ["特工", "间谍", "隐蔽战线"]),
            term("灾难", ["灾变", "末日"]),
            term("音乐", ["歌舞", "音乐剧"]),
            term("运动", ["体育", "竞技"]),
            term("真人秀", ["综艺", "真人秀节目"]),
            term("脱口秀", ["脱口秀大会", "单口喜剧"]),
            term("短剧", ["微短剧", "竖屏短剧", "小程序剧"]),
            term("仙侠", ["修仙", "仙侠剧"]),
            term("甜宠", ["宠妻", "高甜"]),
            term("逆袭", ["打脸", "翻身"]),
            term("重生", ["重来", "回到"]),
            term("穿越", ["跨越时空", "古今穿越"])
        ],
        badges: [
            term("豆瓣高分", ["高分", "豆瓣", "评分高"]),
            term("热度破万", ["热度", "热门", "爆款"]),
            term("新片上线", ["新片", "刚刚上线", "最新"]),
            term("独播", ["独家", "独播剧"]),
            term("自制", ["自制剧", "平台自制"]),
            term("完结", ["已完结", "全剧终", "全集"]),
            term("4K", ["超清", "蓝光", "原画"])
        ],
        aliases: [
            CatalogTaxonomyAlias(from: "港剧", to: "中国香港"),
            CatalogTaxonomyAlias(from: "港片", to: "中国香港"),
            CatalogTaxonomyAlias(from: "台剧", to: "中国台湾"),
            CatalogTaxonomyAlias(from: "美剧", to: "美国"),
            CatalogTaxonomyAlias(from: "日剧", to: "日本"),
            CatalogTaxonomyAlias(from: "韩剧", to: "韩国"),
            CatalogTaxonomyAlias(from: "泰剧", to: "泰国"),
            CatalogTaxonomyAlias(from: "英剧", to: "英国"),
            CatalogTaxonomyAlias(from: "科幻片", to: "科幻"),
            CatalogTaxonomyAlias(from: "悬疑片", to: "悬疑"),
            CatalogTaxonomyAlias(from: "动作片", to: "动作"),
            CatalogTaxonomyAlias(from: "喜剧片", to: "喜剧"),
            CatalogTaxonomyAlias(from: "爱情片", to: "爱情"),
            CatalogTaxonomyAlias(from: "恐怖片", to: "恐怖"),
            CatalogTaxonomyAlias(from: "犯罪片", to: "犯罪"),
            CatalogTaxonomyAlias(from: "战争片", to: "战争"),
            CatalogTaxonomyAlias(from: "剧情片", to: "剧情"),
            CatalogTaxonomyAlias(from: "动漫", to: "动画"),
            CatalogTaxonomyAlias(from: "国漫", to: "动画"),
            CatalogTaxonomyAlias(from: "日漫", to: "动画"),
            CatalogTaxonomyAlias(from: "番剧", to: "动画"),
            CatalogTaxonomyAlias(from: "高分", to: "豆瓣高分"),
            CatalogTaxonomyAlias(from: "豆瓣", to: "豆瓣高分"),
            CatalogTaxonomyAlias(from: "热门", to: "热度破万"),
            CatalogTaxonomyAlias(from: "超清", to: "4K"),
            CatalogTaxonomyAlias(from: "蓝光", to: "4K")
        ],
        generatedAtEpoch: 0
    )

    private static func term(_ title: String, _ keywords: [String]) -> CatalogTaxonomyTerm {
        CatalogTaxonomyTerm(id: title, title: title, keywords: keywords)
    }
}