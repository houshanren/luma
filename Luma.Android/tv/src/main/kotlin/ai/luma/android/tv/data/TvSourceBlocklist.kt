package ai.luma.android.tv.data

/// 内置的「坏源」清单：随版本发布，运行时对播放线路与测速候选统一过滤。
///
/// 只收**实测确认且换网络也不会变好**的三类：
/// 1. 标着 A 台、实际播 B 台（含测试卡）；
/// 2. 整站 404 / 域名在本机解析不到；
/// 3. 显然不存在的占位地址。
///
/// 分片偶尔 404、连接偶尔超时这类「可能只是今天不通」的线路**不收**：
/// 用户自己的高清源要能原样保留，失败时让播放器快速顺延到下一 条即可。
/// 维护方式：在真机上抓 `LumaPlay: 起播 … line=… <url>` 或 `loadError … <url>` 复核后追加，
/// 每一条都写上日期与结论，避免以后误删。
object TvSourceBlocklist {

    /// 硬黑名单：线路本身是错的（错台 / 测试卡），宁可播不出来也不能放。
    private val hardEntries: List<Pair<String, String>> = listOf(
        // 2026-12-06 实测：标 CCTV-1，实际是湖南「快乐垂钓」（台标与节目都对不上）。
        "https://liveplay-srs.voc.com.cn/hls/tv/134_180adf.m3u8" to "错台：快乐垂钓",
        // 2026-12-06 实测：hbtv 的 jishi 流只有 TVU 测试卡（没有 CCTV-13/14 正片）。
        "https://event.pull.hebtv.com/jishi/cp1.m3u8" to "测试卡",
        "https://event.pull.hebtv.com/jishi/cp2.m3u8" to "测试卡",
        // 2026-12-12 起不再整站拉黑「分发器」：63.141.230.178 / 107.150.60.122 / 74.91.26.218
        // 这几台确实有「不看 id」的野源路径，但也有实测正常的线路（按 id 302 到不同边缘，
        // 抓帧核台是正片）。整站拉黑会把清单里已经核验过的 1080 线一起丢掉，表现就是
        // 「高清线路明明在清单里，电视上却一直播低码率那条」。改为逐条核验、逐条收录。
    )

    /// 软黑名单：本机实测连不上，但换网络 / 源站恢复后可能又能播。
    /// 只在**还有别的线路**时跳过；整台只剩这些线路时仍然拿来再试一次，
    /// 否则频道会直接掉进「没有线路」——比多等几秒更难接受。
    private val softEntries: List<Pair<String, String>> = listOf(
        // 2026-12-06 实测：本机 DNS 解析不到 / 跳转后 403（这批 50FPS 线路在这台机器上必然失败）。
        "http://gslbserv.itv.cmvideo.cn" to "DNS / 403",
        // 2026-12-06 实测：整站 404（多台共用这条，永远拿不到分片）。
        "http://69.30.245.50/live/" to "404",
        // 注：`101.35.240.114:88/live.php` 曾经在 2026-12-06 被记成 404，那是没带
        // `User-Agent: AptvPlayer-UA` 造成的误判——咪咕面板不带 UA 一律回 HTML 404，
        // 带上就是正常 HLS（央视 17 套 + 11 个卫视，还能 `playseek` 回看）。已从名单移除。
    )

    fun hardBlocks(url: String): Boolean = hardEntries.any { url.startsWith(it.first) }

    fun softBlocks(url: String): Boolean = softEntries.any { url.startsWith(it.first) }

    fun blocks(url: String): Boolean = hardBlocks(url) || softBlocks(url)

    fun reason(url: String): String? =
        (hardEntries + softEntries).firstOrNull { url.startsWith(it.first) }?.second
}