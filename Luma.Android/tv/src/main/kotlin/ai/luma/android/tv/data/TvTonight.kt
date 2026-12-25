package ai.luma.android.tv.data

import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.TVGuideTaxonomy
import ai.luma.android.core.TvGuideGroup
import android.content.Context
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/// 「节目指南」（夜航）的数据层。
///
/// 和旧版的三段池子不同：这里按**天**切，把节目单覆盖的每一天都装进来，
/// 右侧时间轴翻到哪天就看哪天；每档节目只带一个状态（已播完 / 正在播 / 待播）和能否回看。
///
/// 一级分类只留「真分类」，不再有「全部」——全部动辄上千档，列出来也看不完。
enum class TonightCat(val label: String) {
    Live("正在播"),
    Followed("我的关注"),
    Sports("赛事"),
    Drama("电视剧"),
    Movie("电影"),
    Variety("综艺"),
    Doc("纪实"),
    News("新闻"),
    Kids("少儿"),
    Other("其他"),
}

enum class TonightState { Ended, Live, Upcoming }

data class TonightEntry(
    val channel: TVChannelInfo,
    val program: EPGProgram,
    /// 一级分类。
    val cat: TonightCat,
    /// 二级分类（足球 / 都市 / 动作 …）；没有细分时为 null。
    val sub: String?,
    val state: TonightState,
    /// 已播完且这个台能回看。
    val replayable: Boolean,
)

/// 一天的成品：节目按开始时间排好，一级 / 二级都预先分好桶。
class TonightDay(
    val date: LocalDate,
    /// 当天全部节目（按开始时间升序）。
    val all: List<TonightEntry>,
) {
    private val byCat: Map<TonightCat, List<TonightEntry>> = buildMap {
        all.groupBy { it.cat }.forEach { (cat, list) -> put(cat, list) }
        // 「正在播」是跨分类的聚合：此刻真正在播的那些。
        val live = all.filter { it.state == TonightState.Live }
        if (live.isNotEmpty()) put(TonightCat.Live, live)
    }

    private val bySub: Map<String, List<TonightEntry>> = buildMap<String, MutableList<TonightEntry>> {
        all.forEach { entry ->
            val sub = entry.sub ?: return@forEach
            getOrPut(entry.cat.label + '\u0001' + sub) { mutableListOf() } += entry
        }
    }

    /// 某个一级（可再指定二级）下的节目。
    fun entries(cat: TonightCat, sub: String? = null): List<TonightEntry> {
        if (sub != null) return bySub[cat.label + '\u0001' + sub].orEmpty()
        return byCat[cat].orEmpty()
    }

    fun count(cat: TonightCat, sub: String? = null): Int = entries(cat, sub).size

    /// 一级下面有内容的二级（固定顺序，只留 count > 0）。
    fun subs(cat: TonightCat): List<Pair<String, Int>> {
        val ordered = SUBS[cat] ?: return emptyList()
        val prefix = cat.label + '\u0001'
        return ordered.mapNotNull { sub -> bySub[prefix + sub]?.let { sub to it.size } }
    }

    private companion object {
        /// 二级的固定顺序：界面按这个顺序排，不随当天节目多少跳动。
        val SUBS: Map<TonightCat, List<String>> = mapOf(
            TonightCat.Sports to listOf("足球", "篮球", "网球 · 乒羽", "赛车", "田径 · 水上", "搏击", "其他运动"),
            TonightCat.Drama to listOf("都市 · 情感", "古装 · 年代", "悬疑 · 刑侦", "喜剧 · 青春", "其他剧集"),
            TonightCat.Movie to listOf("动作 · 战争", "喜剧 · 爱情", "科幻 · 奇幻", "悬疑 · 惊悚", "动画", "剧情 · 文艺", "其他电影"),
            TonightCat.Variety to listOf("真人秀", "音乐 · 晚会", "喜剧 · 脱口秀", "生活 · 美食", "访谈 · 文化"),
            TonightCat.Doc to listOf("自然 · 地理", "历史 · 军事", "人物 · 社会", "美食 · 生活", "科技 · 探索"),
            TonightCat.News to listOf("综合新闻", "财经", "法治", "国际", "访谈 · 评论"),
            TonightCat.Kids to listOf("动画", "益智 · 亲子"),
        )
    }
}

/// 全部天的节目源：天数先算好（很快），某一天的分类等真正翻到那天再算，算完缓存。
/// 节目单一份能有三万多档，一次性全分类要好几秒，电视上等于「打开就卡住」。
/// 现在一天也是边扫边推：每扫完一批台就发一版，界面能先把已有的显示出来。
class TonightSource(
    val days: List<LocalDate>,
    val todayIndex: Int,
    val now: Long,
    private val loader: suspend (LocalDate, suspend (TonightDay) -> Unit) -> TonightDay,
) {
    private val cache = HashMap<LocalDate, TonightDay>()

    /// 某一天的成品流：有缓存直接给一版；没有就先给部分、再给完整。
    fun dayStream(date: LocalDate): Flow<TonightDay> = flow {
        synchronized(cache) { cache[date] }?.let {
            emit(it)
            return@flow
        }
        val final = loader(date) { partial -> emit(partial) }
        synchronized(cache) { cache[date] = final }
        emit(final)
    }

    companion object {
        val Empty = TonightSource(emptyList(), 0, 0L) { date, _ -> TonightDay(date, emptyList()) }
        fun empty(now: Long) = TonightSource(emptyList(), 0, now) { date, _ -> TonightDay(date, emptyList()) }
    }
}

object TvTonight {

    /// 一天最多装多少条：一天三百多个台、每台二十来档，正常四五千；
    /// 截断会让晚上黄金档整段消失，所以只防数据异常，不做展示截断。
    private const val LIMIT_PER_DAY = 20000

    /// 流式加载：每批扫几个台（第一批就是当前台 + 关注台）。
    private const val BATCH_CHANNELS = 16

    /// 第一批只扫 4 个台：当前台 + 关注台立刻能看，首屏不必等 16 个台扫完。
    private const val FIRST_BATCH_CHANNELS = 4

    /// 只扫今天前后这几天：EPG 偶尔带几周前的旧档，没必要都装进来。
    private const val DAY_BACK = 7L
    private const val DAY_AHEAD = 7L

    /// 只算「有哪几天」，不分类——遍历 start 日期，几十毫秒。
    fun source(
        channels: List<TVChannelInfo>,
        epg: EPGData?,
        now: Long,
        catchable: (TVChannelInfo) -> Boolean,
        priority: List<String> = emptyList(),
        zone: ZoneId = ZoneId.systemDefault(),
    ): TonightSource {
        if (epg == null || channels.isEmpty()) return TonightSource.empty(now)
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        val from = today.minusDays(DAY_BACK)
        val to = today.plusDays(DAY_AHEAD)
        val dates = HashSet<LocalDate>()
        for (program in epg.programs) {
            val date = Instant.ofEpochMilli(program.startMs).atZone(zone).toLocalDate()
            if (date < from) continue
            if (date > to) continue
            dates += date
        }
        val days = dates.sorted()
        val todayIndex = days.indexOf(today).takeIf { it >= 0 } ?: 0
        return TonightSource(days, todayIndex, now) { date, emitPartial ->
            streamDay(channels, epg, date, now, catchable, priority, zone, emitPartial)
        }
    }

    /// 某一天的节目：只扫这一天，分类、排序、分桶。扫完一批台就推一版，
    /// 当前正在看的台和关注台排在最前面，所以第一批里就是用户最关心的内容。
    suspend fun streamDay(
        channels: List<TVChannelInfo>,
        epg: EPGData,
        date: LocalDate,
        now: Long,
        catchable: (TVChannelInfo) -> Boolean,
        priority: List<String>,
        zone: ZoneId = ZoneId.systemDefault(),
        emitPartial: suspend (TonightDay) -> Unit,
    ): TonightDay {
        val start = date.atStartOfDay(zone).toInstant().toEpochMilli()
        val end = date.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
        // 优先级：当前台 → 关注台 → 其余，第一批就够用户看一屏。
        val rank = HashMap<String, Int>(priority.size * 2)
        priority.forEachIndexed { index, id -> rank.putIfAbsent(id, index) }
        val ordered = if (rank.isEmpty()) channels else channels.sortedBy { rank[it.id] ?: Int.MAX_VALUE }

        val result = ArrayList<TonightEntry>(1024)
        var lookupNs = 0L
        var classifyNs = 0L
        var partialNs = 0L
        // 只推三次：第一批（当前台 / 关注台）立刻推，之后过半、八成各推一次。
        // 每次都要重排整表，推太勤反而把「打开快」拖慢。
        val marks = floatArrayOf(0.5f, 0.8f)
        var mark = 0
        var index = 0
        var firstBatch = true
        while (index < ordered.size) {
            val until = minOf(index + if (firstBatch) FIRST_BATCH_CHANNELS else BATCH_CHANNELS, ordered.size)
            for (i in index until until) {
                collectChannel(ordered[i], epg, start, end, now, catchable, result) { lookup, classify ->
                    lookupNs += lookup
                    classifyNs += classify
                }
            }
            index = until
            val progress = index.toFloat() / ordered.size
            if (firstBatch || (mark < marks.size && progress >= marks[mark])) {
                firstBatch = false
                if (mark < marks.size && progress >= marks[mark]) mark++
                val at = System.nanoTime()
                emitPartial(TonightDay(date, result.sortedBy { it.program.startMs }))
                partialNs += System.nanoTime() - at
            }
        }
        val sorted = result.sortedBy { it.program.startMs }.take(LIMIT_PER_DAY)
        android.util.Log.i(
            "LumaTonight",
            "streamDay $date rows=${sorted.size} channels=${ordered.size} " +
                "lookup=${lookupNs / 1_000_000}ms classify=${classifyNs / 1_000_000}ms partial=${partialNs / 1_000_000}ms",
        )
        return TonightDay(date, sorted)
    }

    /// 单台：把这一天的节目分类后塞进 result。
    private fun collectChannel(
        channel: TVChannelInfo,
        epg: EPGData,
        start: Long,
        end: Long,
        now: Long,
        catchable: (TVChannelInfo) -> Boolean,
        result: MutableList<TonightEntry>,
        onStats: (Long, Long) -> Unit,
    ) {
        val lookupAt = System.nanoTime()
        val programs = runCatching { epg.programsFor(channel.tvgID, channel.name, now) }
            .getOrDefault(emptyList())
        val lookupNs = System.nanoTime() - lookupAt
        if (programs.isEmpty()) {
            onStats(lookupNs, 0L)
            return
        }
        val groups = runCatching { TVGuideTaxonomy.groupsOf(channel) }.getOrDefault(emptySet())
        val canReplay = catchable(channel)
        var classifyNs = 0L
        for (program in programs) {
            if (program.startMs !in start until end) continue
            if (isPlaceholder(program)) continue
            val state = when {
                program.isLive(now) -> TonightState.Live
                program.startMs > now -> TonightState.Upcoming
                else -> TonightState.Ended
            }
            val classifyAt = System.nanoTime()
            val text = "${program.title} ${program.desc.orEmpty()}".lowercase()
            val (cat, sub) = classify(groups, text, channel.name)
            classifyNs += System.nanoTime() - classifyAt
            result += TonightEntry(
                channel = channel,
                program = program,
                cat = cat,
                sub = sub,
                state = state,
                replayable = state == TonightState.Ended && canReplay,
            )
        }
        onStats(lookupNs, classifyNs)
    }

    // ---- 分类 ----

    private val sportsWords = listOf(
        "体育", "赛事", "联赛", "杯赛", "锦标赛", "大奖赛", "季后赛", "常规赛", "公开赛",
        "足球", "篮球", "排球", "乒乓", "羽毛球", "网球", "台球", "斯诺克", "拳击", "格斗",
        "nba", "cba", "wnba", "英超", "西甲", "意甲", "德甲", "法甲", "欧冠", "亚冠",
        "中超", "中甲", "国足", "世界杯", "欧洲杯", "亚洲杯", "美洲杯", "足总杯",
        "f1", "motogp", "赛车", "拉力", "田径", "游泳", "跳水", "举重", "体操",
        "ufc", "奥运", "全运", "亚运", "电竞", "lpl", "kpl",
    )

    private fun footballWords() = listOf(
        "足球", "英超", "西甲", "意甲", "德甲", "法甲", "欧冠", "亚冠", "中超", "中甲",
        "国足", "世界杯", "欧洲杯", "亚洲杯", "美洲杯", "足总杯", "联赛杯",
    )

    private val basketballWords = listOf("篮球", "nba", "cba", "wnba", "男篮", "女篮", "季后赛")
    private val racingWords = listOf("f1", "motogp", "赛车", "拉力", "摩托", "方程式")
    private val racketWords = listOf("网球", "温网", "法网", "美网", "澳网", "乒乓", "羽毛球", "斯诺克", "台球")
    private val trackWords = listOf("田径", "游泳", "跳水", "举重", "体操", "滑冰", "滑雪", "短道", "水上", "马拉松")
    private val fightWords = listOf("拳击", "格斗", "ufc", "搏击", "散打", "摔跤", "柔道")

    private val dramaSubs = listOf(
        "都市 · 情感" to listOf("都市", "情感", "家庭", "生活", "幸福", "婚姻", "婆媳", "邻居"),
        "古装 · 年代" to listOf("古装", "年代", "民国", "传奇", "宫", "王朝", "大宅", "闯关东", "山河"),
        "悬疑 · 刑侦" to listOf("悬疑", "刑侦", "罪案", "谍战", "警", "案", "破冰", "暗", "追凶", "迷"),
        "喜剧 · 青春" to listOf("喜剧", "青春", "校园", "爱情", "欢乐", "少年", "同窗", "致我们"),
        "其他剧集" to emptyList(),
    )
    private val dramaWords = listOf("电视剧", "剧场", "连续剧", "剧集", "微短剧")

    private val movieSubs = listOf(
        "动作 · 战争" to listOf("动作", "战争", "枪战", "武打", "军事", "抗战", "血战", "突击"),
        "喜剧 · 爱情" to listOf("喜剧", "爱情", "浪漫", "搞笑", "囧", "喜事"),
        "科幻 · 奇幻" to listOf("科幻", "奇幻", "魔幻", "未来", "星球", "宇宙", "异能"),
        "悬疑 · 惊悚" to listOf("悬疑", "惊悚", "恐怖", "犯罪", "追捕", "谜"),
        "动画" to listOf("动画", "动漫", "卡通"),
        "剧情 · 文艺" to listOf("剧情", "文艺", "传记", "人生", "岁月", "故事"),
        "其他电影" to emptyList(),
    )
    private val movieWords = listOf("电影", "佳片", "影院", "大片", "影片", "首映")

    private val varietySubs = listOf(
        "真人秀" to listOf("真人秀", "挑战", "闯关", "户外", "露营", "奔跑", "极限"),
        "音乐 · 晚会" to listOf("歌手", "音乐", "演唱会", "晚会", "春晚", "歌会", "盛典"),
        "喜剧 · 脱口秀" to listOf("喜剧", "脱口秀", "小品", "相声", "欢乐喜剧"),
        "生活 · 美食" to listOf("美食", "生活", "旅行", "亲子", "味道", "向往", "厨房"),
        "访谈 · 文化" to listOf("访谈", "文化", "读书", "演说", "开讲", "对话"),
    )
    private val varietyWords = listOf("综艺", "晚会", "真人秀", "脱口秀", "歌手", "喜剧", "达人", "春晚", "选秀")

    private val docSubs = listOf(
        "自然 · 地理" to listOf("自然", "地理", "动物", "海洋", "野性", "地球", "山河"),
        "历史 · 军事" to listOf("历史", "军事", "战争", "档案", "长征", "故宫", "国宝"),
        "人物 · 社会" to listOf("人物", "社会", "百姓", "故事", "人间", "时代"),
        "美食 · 生活" to listOf("美食", "味道", "生活", "舌尖", "早餐", "风味"),
        "科技 · 探索" to listOf("科技", "探索", "宇宙", "未来", "创新", "发现"),
    )
    private val docWords = listOf("纪实", "纪录", "人物", "档案", "探索", "自然", "历史", "地理", "科技")

    private val newsSubs = listOf(
        "综合新闻" to listOf("新闻", "报道", "联播", "朝闻", "午间", "晚间", "第一时间"),
        "财经" to listOf("财经", "经济", "股市", "金融", "市场"),
        "法治" to listOf("法治", "案件", "庭审", "检察", "普法"),
        "国际" to listOf("国际", "环球", "世界", "全球", "海外"),
        "访谈 · 评论" to listOf("访谈", "观察", "评论", "周刊", "面对面", "对话"),
    )
    private val newsWords = listOf("新闻", "报道", "财经", "法治", "观察", "周刊", "时政")

    private val kidsSubs = listOf(
        "动画" to listOf("动画", "卡通", "动漫", "动画片", "熊出没", "汪汪队", "奥特曼"),
        "益智 · 亲子" to listOf("益智", "亲子", "儿童", "启蒙", "智慧树", "巧虎", "少儿"),
    )
    private val kidsWords = listOf("少儿", "动画", "卡通", "动漫", "儿童", "亲子")

    /// 一级 + 二级一次算完，避免重复匹配词表。
    /// 顺序有讲究：新闻 / 纪实排在「第 X 集」之前——CNN、纪录片也常带集数，
    /// 先按集数算会把它们全塞进电视剧。
    private fun classify(groups: Set<TvGuideGroup>, text: String, channelName: String): Pair<TonightCat, String?> {
        val sports = TvGuideGroup.Sports in groups || sportsWords.any { text.contains(it) }
        if (sports) return TonightCat.Sports to sportSub(text)

        if (TvGuideGroup.Kids in groups || kidsWords.any { text.contains(it) }) {
            return TonightCat.Kids to (subOf(text, kidsSubs) ?: "动画")
        }
        if (TvGuideGroup.Movie in groups || movieWords.any { text.contains(it) }) {
            return TonightCat.Movie to (subOf(text, movieSubs) ?: "其他电影")
        }
        if (TvGuideGroup.News in groups || newsWords.any { text.contains(it) }) {
            return TonightCat.News to (subOf(text, newsSubs) ?: "综合新闻")
        }
        if (TvGuideGroup.Documentary in groups || docWords.any { text.contains(it) }) {
            return TonightCat.Doc to (subOf(text, docSubs) ?: "人物 · 社会")
        }
        if (dramaWords.any { text.contains(it) } || DRAMA_EPISODE.containsMatchIn(text)) {
            return TonightCat.Drama to (subOf(text, dramaSubs) ?: "其他剧集")
        }
        if (varietyWords.any { text.contains(it) }) {
            return TonightCat.Variety to (subOf(text, varietySubs) ?: "真人秀")
        }
        // 标题里完全看不出类型（「中华缘」「Faces of Africa」这类）时，用频道定位兜底：
        // 电影频道放的多半是电影，体育频道放的多半是赛事，总比全塞「其他」有用。
        return channelHint(channelName) ?: (TonightCat.Other to null)
    }

    private fun channelHint(name: String): Pair<TonightCat, String?>? {
        val n = name.lowercase()
        return when {
            listOf("体育", "足球", "篮球", "网球", "台球", "赛车", "高尔夫", "搏击").any { n.contains(it) } ->
                TonightCat.Sports to sportSub(n)

            listOf("电影", "影院", "影视", "佳片").any { n.contains(it) } ->
                TonightCat.Movie to "其他电影"

            listOf("电视剧", "剧场", "影视剧").any { n.contains(it) } ->
                TonightCat.Drama to "其他剧集"

            listOf("少儿", "卡通", "动画", "动漫").any { n.contains(it) } ->
                TonightCat.Kids to "动画"

            listOf("新闻", "资讯", "财经", "法治", "综合").any { n.contains(it) } ->
                TonightCat.News to "综合新闻"

            listOf("纪录", "纪实", "探索", "地理", "人文").any { n.contains(it) } ->
                TonightCat.Doc to "人物 · 社会"

            listOf("音乐", "戏曲", "综艺", "娱乐").any { n.contains(it) } ->
                TonightCat.Variety to "音乐 · 晚会"

            else -> null
        }
    }

    private fun sportSub(text: String): String = when {
        footballWords().any { text.contains(it) } -> "足球"
        basketballWords.any { text.contains(it) } -> "篮球"
        racingWords.any { text.contains(it) } -> "赛车"
        racketWords.any { text.contains(it) } -> "网球 · 乒羽"
        trackWords.any { text.contains(it) } -> "田径 · 水上"
        fightWords.any { text.contains(it) } -> "搏击"
        else -> "其他运动"
    }

    private fun subOf(text: String, table: List<Pair<String, List<String>>>): String? =
        table.firstOrNull { (_, words) -> words.any { text.contains(it) } }?.first

    /// 聚合 EPG 对没排期的台会塞一档「暂无导播信息」占满整天：既不能看也不知道内容，直接丢掉。
    private val PLACEHOLDER_TITLES = setOf(
        "暂无导播信息", "暂无节目", "暂无节目信息", "暂无排期", "节目未定", "敬请期待",
        "此頻道未能提供節目表敬請原諒!", "此頻道未能提供節目表敬請原諒！",
    )

    private fun isPlaceholder(program: EPGProgram): Boolean {
        if (program.title.trim() in PLACEHOLDER_TITLES) return true
        return program.endMs - program.startMs >= 20L * 3_600_000L
    }

    /// 剧集标记：除了「第 12 集」，很多源写成「(28)」或「31/32」。
    /// 四位数的括号是年份（电影），所以只认 1~3 位。
    private val DRAMA_EPISODE = Regex(
        "第\\s*[0-9一二三四五六七八九十百零]+\\s*集" +
            "|[(（]\\s*\\d{1,3}\\s*[)）]\\s*$" +
            "|\\d{1,3}\\s*/\\s*\\d{1,3}\\s*$",
    )
}

/// 「我的关注」= 收藏的频道（直播场景里节目会换，收藏频道比收藏单档节目更有用）。
object TonightFavorites {

    private const val STORE = "luma.tv.tonight"
    private const val KEY = "followed"

    fun load(context: Context): Set<String> =
        runCatching {
            context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
                .getStringSet(KEY, emptySet()).orEmpty().toSet()
        }.getOrDefault(emptySet())

    fun toggle(context: Context, channelId: String): Boolean {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val current = prefs.getStringSet(KEY, emptySet()).orEmpty().toMutableSet()
        val added = if (channelId in current) {
            current.remove(channelId)
            false
        } else {
            current.add(channelId)
            true
        }
        prefs.edit().putStringSet(KEY, current).apply()
        return added
    }
}