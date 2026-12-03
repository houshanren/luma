import LumaSourceKit
import TestSupport

/// 标题归一化：mac 的 TMDB 补全与 iOS 的热门聚合共用一份正则。
/// 这里同时锁住「两处必须归一到同一个 key」和「TMDB 查询不能被剪过头」。
func runTitleNormalizerChecks() {
    // 同一部片的不同站点写法，必须归一到同一个 key。
    // 注意：`【片名】副标题` 这种把主标题包在括号里的写法会被整段剪掉——这是原有行为，
    // 两端一直如此；要改需要单独评估，不属于「归一化收口」的范围。
    let variants = [
        "阿凡达：水之道",
        "阿凡达 水之道 (2022)",
        "阿凡达水之道 4K 中字",
        "阿凡达 水之道 第1季 HD",
    ]
    let keys = variants.map { TitleNormalizer.matchKey($0) }
    expectEqual(keys, Array(repeating: "阿凡达水之道", count: variants.count),
                "四种写法归一到同一个 key")

    // 大小写、空格与标点不影响 key。
    expectEqual(TitleNormalizer.matchKey("The Matrix 1999 HD"), "thematrix", "英文片名归一")
    expectEqual(TitleNormalizer.key("  让子弹飞！！ "), "让子弹飞", "标点与空格不进 key")
    expectEqual(TitleNormalizer.key("The.Matrix"), "thematrix", "点号不进 key")

    // TMDB 查询用温和版本：只剪结尾的画质标记，片名中间的不动。
    expectEqual(TitleNormalizer.cleaned("名侦探柯南 第2季 HD"), "名侦探柯南",
                "结尾画质标记被剪掉")
    expect(TitleNormalizer.cleaned("4K中字 流浪地球").contains("4K"),
           "温和版本不剪片名中间的字，避免 TMDB 查不到")
    expectEqual(TitleNormalizer.cleaned("让子弹飞。"), "让子弹飞", "结尾标点被剪掉")

    // 聚合用的激进版本：任意位置的画质 / 语言标记都剪。
    expectEqual(TitleNormalizer.matchKey("4K中字 流浪地球"), "流浪地球",
                "聚合版本剪掉任意位置的画质标记")

    // 与 TMDB 侧入口保持同一实现（避免又分叉两份）。
    expectEqual(TMDBAPI.cleanedTitle("名侦探柯南 第2季 HD"),
                TitleNormalizer.cleaned("名侦探柯南 第2季 HD"),
                "TMDBAPI.cleanedTitle 委托共享实现")
    expectEqual(TMDBAPI.normalizedTitle("The Matrix"),
                TitleNormalizer.key("The Matrix"),
                "TMDBAPI.normalizedTitle 委托共享实现")
}