package ai.luma.android.core

/// 直播频道分类：一条频道可以同时属于「央视」和「新闻」，
/// 这样节目单既能按地区切（央视 / 地方 / 港澳 / 台湾 / 日韩 / 欧美），
/// 也能按类型切（新闻 / 体育 / 电影 / 少儿）。
enum class TvGuideGroup(val label: String) {
    All("全部"),
    CCTV("央视"),
    Satellite("卫视"),
    Local("地方"),
    HongKong("港澳"),
    Taiwan("台湾"),
    Japan("日本"),
    Korea("韩国"),
    Singapore("新加坡"),
    Thailand("泰国"),
    USA("美国"),
    Europe("海外"),
    International("国际"),
    News("新闻"),
    Sports("体育"),
    Movie("电影"),
    Kids("少儿"),
    Documentary("纪实"),
    Music("音乐"),
    Other("其他"),
}

/// 节目单左栏的一项：地方台按省份拆开，900 多个地方台不再堆成一条「地方」。
data class TvGuideSection(val label: String, val channels: List<TVChannelInfo>)

object TVGuideTaxonomy {

    val order: List<TvGuideGroup> = listOf(
        TvGuideGroup.All, TvGuideGroup.CCTV, TvGuideGroup.Satellite,
        TvGuideGroup.HongKong, TvGuideGroup.Taiwan, TvGuideGroup.Japan, TvGuideGroup.Korea,
        TvGuideGroup.Singapore, TvGuideGroup.Thailand,
        TvGuideGroup.USA, TvGuideGroup.Europe, TvGuideGroup.International, TvGuideGroup.News, TvGuideGroup.Sports,
        TvGuideGroup.Movie, TvGuideGroup.Kids, TvGuideGroup.Documentary, TvGuideGroup.Music,
        TvGuideGroup.Other,
    )

    /// 地方台省份顺序：直辖市 → 华北 → 东北 → 华东 → 华中 → 华南 → 西南 → 西北。
    private val provinces = listOf(
        "北京", "上海", "天津", "重庆",
        "河北", "山西", "内蒙古",
        "辽宁", "吉林", "黑龙江",
        "江苏", "浙江", "安徽", "福建", "江西", "山东",
        "河南", "湖北", "湖南",
        "广东", "广西", "海南",
        "四川", "贵州", "云南", "西藏",
        "陕西", "甘肃", "青海", "宁夏", "新疆",
    )

    /// 省份名（合并多源时用来把「吉林四平新闻综合」剥成「四平新闻综合」）。
    val provinceNames: List<String> get() = provinces

    private val provinceKeys = mapOf(
        "北京" to listOf("北京", "京视", "歌华"),
        "上海" to listOf("上海", "沪", "东方", "五星体育", "七彩戏剧"),
        "天津" to listOf("天津", "津视"),
        "重庆" to listOf("重庆", "渝"),
        "河北" to listOf("河北", "石家庄", "唐山"),
        "山西" to listOf("山西", "太原"),
        "内蒙古" to listOf("内蒙古", "内蒙", "呼和浩特"),
        "辽宁" to listOf("辽宁", "沈阳", "大连"),
        "吉林" to listOf("吉林", "长春"),
        "黑龙江" to listOf("黑龙江", "哈尔滨"),
        "江苏" to listOf("江苏", "南京", "苏州", "无锡", "徐州"),
        "浙江" to listOf("浙江", "杭州", "宁波", "温州", "绍兴"),
        "安徽" to listOf("安徽", "合肥"),
        "福建" to listOf("福建", "福州", "厦门", "泉州"),
        "江西" to listOf("江西", "南昌"),
        "山东" to listOf("山东", "济南", "青岛", "烟台"),
        "河南" to listOf("河南", "郑州", "洛阳"),
        "湖北" to listOf("湖北", "武汉", "长江"),
        "湖南" to listOf("湖南", "长沙", "芒果"),
        "广东" to listOf("广东", "广州", "深圳", "珠海", "佛山", "东莞", "珠江", "汕头"),
        "广西" to listOf("广西", "南宁", "桂林"),
        "海南" to listOf("海南", "海口", "三亚"),
        "四川" to listOf("四川", "成都", "天府"),
        "贵州" to listOf("贵州", "贵阳"),
        "云南" to listOf("云南", "昆明"),
        "西藏" to listOf("西藏", "拉萨"),
        "陕西" to listOf("陕西", "西安", "西部"),
        "甘肃" to listOf("甘肃", "兰州"),
        "青海" to listOf("青海", "西宁"),
        "宁夏" to listOf("宁夏", "银川"),
        "新疆" to listOf("新疆", "乌鲁木齐", "兵团"),
    )

    // 分类结果按频道列表身份缓存：后台补齐频道时列表会换新，未变时重复打开面板不再重算。
    private var cachedRef: List<TVChannelInfo>? = null
    private var cachedSections: List<TvGuideSection>? = null
    private var cachedPriority: String? = null

    fun groupsOf(channel: TVChannelInfo): Set<TvGuideGroup> {
        val text = "${channel.group} ${channel.name} ${channel.tvgID.orEmpty()}".lowercase()
        val result = linkedSetOf<TvGuideGroup>()
        val key = TVEPGMatching.key(channel.tvgID.orEmpty().ifBlank { channel.name })
        val isCCTV = key.startsWith("cctv") || text.contains("央视") || text.contains("cgtn")
        val isSatellite = text.contains("卫视") || text.contains("satellite")

        if (isCCTV) result += TvGuideGroup.CCTV

        // 港澳：只认真实存在的港台台名/频道名。这里不能直接 contains("tvb")——
        // CCTVBilliards、TVBRICS、EliveTVBrescia、TVBS 都会被误判成香港。
        if (text.matchesAny(
                "香港", "港澳", "凤凰", "鳳凰", "hong kong", "hkstv", "翡翠", "明珠",
                "无线新闻", "無綫新聞", "无线财经", "無綫財經", "viutv", "hktv", "开电视", "開電視",
                "rthk", "港台", "澳视", "澳視", "澳门", "澳門", "莲花", "蓮花",
            ) ||
            text.matchesWord("tvb") || text.matchesWord("j2") || text.matchesWord("hoy") ||
            text.contains("now新闻") || text.contains("now新聞") || text.contains("now财经") || text.contains("now財經")
        ) {
            result += TvGuideGroup.HongKong
        }
        if (text.matchesAny(
                "台湾", "臺灣", "taiwan", "tvbs", "台视", "台視", "中视", "中視", "华视", "華視",
                "民视", "民視", "公视", "公視", "客家", "原住民", "三立", "东森", "東森", "中天",
                "年代", "非凡", "纬来", "緯來", "八大",
            )
        ) {
            result += TvGuideGroup.Taiwan
        }

        // 卫视放在港澳台之后判：凤凰卫视、TVBS 这类名字里带「卫视」，
        // 但它们是港澳/台湾台，不能再跟着大陆卫视排进「卫视」那一栏。
        if (isSatellite &&
            TvGuideGroup.HongKong !in result &&
            TvGuideGroup.Taiwan !in result
        ) {
            result += TvGuideGroup.Satellite
        }
        if (text.matchesAny("日本", "japan", "nhk")) result += TvGuideGroup.Japan
        if (text.matchesAny("韩国", "韓國", "korea", "kbs", "mbc", "sbs", "tvn", "jtbc")) result += TvGuideGroup.Korea
        // 源里已经按国家/地区分好的，直接沿用，别再靠台名猜。
        when (channel.group) {
            "港澳", "香港" -> result += TvGuideGroup.HongKong
            "台湾" -> result += TvGuideGroup.Taiwan
            "日本" -> result += TvGuideGroup.Japan
            "韩国" -> result += TvGuideGroup.Korea
            "新加坡" -> result += TvGuideGroup.Singapore
            "泰国" -> result += TvGuideGroup.Thailand
            "美国" -> result += TvGuideGroup.USA
            "欧美", "海外" -> result += TvGuideGroup.Europe
            "国际" -> result += TvGuideGroup.International
        }
        if (text.matchesAny("美国", "美國", "usa", "cnn", "nbc", "fox", "bloomberg")) result += TvGuideGroup.USA
        if (text.matchesAny("英国", "英國", "bbc", "法国", "法國", "德国", "德國", "意大利", "sky", "france", "deutsche", "rai")) {
            result += TvGuideGroup.Europe
        }

        if (text.matchesAny("新闻", "新聞", "news", "资讯", "資訊", "cctv13", "cctv-13")) result += TvGuideGroup.News
        if (text.matchesAny("体育", "體育", "sports", "足球", "篮球", "籃球", "nba", "英超", "cctv5", "cctv-5")) result += TvGuideGroup.Sports
        if (text.matchesAny("电影", "電影", "movie", "影院", "hbo", "chc", "star movie")) result += TvGuideGroup.Movie
        if (text.matchesAny("少儿", "少兒", "卡通", "动漫", "動漫", "kids", "animation", "cctv14", "cctv-14")) result += TvGuideGroup.Kids
        if (text.matchesAny("纪实", "紀實", "documentary", "discovery", "纪录", "紀錄", "cctv9", "cctv-9")) result += TvGuideGroup.Documentary
        if (text.matchesAny("音乐", "音樂", "music", "mtv", "cctv15", "cctv-15")) result += TvGuideGroup.Music

        // 源里的分类本身就是准的类型台：剧集轮播、付费影视、纪实、音乐、体育。
        // 这些台名往往看不出类型（「七龙珠」「风云音乐」），不按 group 认的话
        // 会全部掉进「地方·其他」。
        when (channel.group) {
            "电影" -> result += TvGuideGroup.Movie
            "音乐" -> result += TvGuideGroup.Music
            "纪实" -> result += TvGuideGroup.Documentary
            "体育" -> result += TvGuideGroup.Sports
        }

        // 地方台最后判：已经归到港澳台 / 日韩新泰 / 海外 / 国际的，不再算「地方」，
        // 否则泰国、新加坡、国际这些台会被塞进「地方·其他」里。
        val overseas = result.any { it in OVERSEAS_GROUPS } || channel.group in TYPE_GROUPS
        if (!isCCTV && !isSatellite && !overseas && channel.region == "mainland" && channel.group.isNotBlank()) {
            result += TvGuideGroup.Local
        }

        if (result.isEmpty()) result += TvGuideGroup.Other
        return result
    }

    /// 名字认不出、但源里已经分好类的类型台，不算「地方」。
    private val TYPE_GROUPS: Set<String> = setOf("电影", "音乐", "纪实", "体育", "其他", "少儿")

    private val OVERSEAS_GROUPS: Set<TvGuideGroup> = setOf(
        TvGuideGroup.HongKong, TvGuideGroup.Taiwan, TvGuideGroup.Japan, TvGuideGroup.Korea,
        TvGuideGroup.Singapore, TvGuideGroup.Thailand, TvGuideGroup.USA, TvGuideGroup.Europe,
        TvGuideGroup.International,
    )

    /// 地方台归到哪个省份；不是地方台或认不出来时返回 null。
    /// 台名与分组一起匹配省份名和常见简称（`provinceKeys`），取第一个命中的省份。
    fun provinceOf(channel: TVChannelInfo): String? {
        if (TvGuideGroup.Local !in groupsOf(channel)) return null
        return provinceByText(channel)
    }

    private fun provinceByText(channel: TVChannelInfo): String? {
        // 台名 + 分组：有的源把省份写在 group（「地方·吉林」），有的只写在台名（「吉林市台」）。
        val text = "${channel.name} ${channel.group}".lowercase()
        return provinces.firstOrNull { province ->
            provinceKeys[province].orEmpty().any { text.contains(it.lowercase()) }
        }
    }

    /// 左栏完整分组：全部 → 央视 / 卫视 → 地方按省份拆 → 港澳台与海外 → 类型。
    /// `priorityProvince` = 用户所在地：地方台里这个省排第一（IP 探测或手动设置）。
    fun sections(channels: List<TVChannelInfo>, priorityProvince: String? = null): List<TvGuideSection> {
        if (channels === cachedRef && priorityProvince == cachedPriority) cachedSections?.let { return it }
        val groups = HashMap<TVChannelInfo, Set<TvGuideGroup>>(channels.size)
        channels.forEach { groups[it] = groupsOf(it) }

        val buckets = HashMap<TvGuideGroup, MutableList<TVChannelInfo>>()
        val provinceBuckets = HashMap<String, MutableList<TVChannelInfo>>()
        channels.forEach { channel ->
            groups.getValue(channel).forEach { group ->
                if (group == TvGuideGroup.Local) {
                    val province = provinceByText(channel) ?: "其他"
                    provinceBuckets.getOrPut(province) { mutableListOf() } += channel
                } else {
                    buckets.getOrPut(group) { mutableListOf() } += channel
                }
            }
        }

        val result = buildList {
            add(TvGuideSection(TvGuideGroup.All.label, channels))
            listOf(TvGuideGroup.CCTV, TvGuideGroup.Satellite).forEach { group ->
                buckets[group]?.takeIf { it.isNotEmpty() }?.let { add(TvGuideSection(group.label, it)) }
            }
            val orderedProvinces = priorityProvince
                ?.let { priority -> listOf(priority) + provinces.filter { it != priority } }
                ?: provinces
            orderedProvinces.forEach { province ->
                provinceBuckets[province]?.takeIf { it.isNotEmpty() }
                    ?.let { add(TvGuideSection("地方·$province", it)) }
            }
            provinceBuckets["其他"]?.takeIf { it.isNotEmpty() }
                ?.let { add(TvGuideSection("地方·其他", it)) }
            listOf(
                TvGuideGroup.HongKong, TvGuideGroup.Taiwan, TvGuideGroup.Japan, TvGuideGroup.Korea,
                TvGuideGroup.Singapore, TvGuideGroup.Thailand,
                TvGuideGroup.USA, TvGuideGroup.Europe, TvGuideGroup.International,
                TvGuideGroup.News, TvGuideGroup.Sports,
                TvGuideGroup.Movie, TvGuideGroup.Kids, TvGuideGroup.Documentary, TvGuideGroup.Music,
                TvGuideGroup.Other,
            ).forEach { group ->
                buckets[group]?.takeIf { it.isNotEmpty() }?.let { add(TvGuideSection(group.label, it)) }
            }
        }
        cachedRef = channels
        cachedPriority = priorityProvince
        cachedSections = result
        return result
    }

    private fun String.matchesAny(vararg keywords: String): Boolean =
        keywords.any { contains(it) }

    /// 英文缩写按「词」匹配：tvb 只认 `tvb翡翠台` / `tvb plus`，
    /// 不会误伤 cctvbilliards、tvbrics、elivetvbrescia、tvbs。
    /// 正则按词缓存：900 多个地方台 × 每次编译一条正则，面板打开会白掉几百毫秒。
    private val wordRegexes = java.util.concurrent.ConcurrentHashMap<String, Regex>()

    private fun String.matchesWord(word: String): Boolean =
        wordRegexes.getOrPut(word) {
            Regex("(?<![a-z])" + Regex.escape(word) + "(?![a-z])")
        }.containsMatchIn(this)
}