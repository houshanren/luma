import Foundation
import LumaDomain

/// 能力面的工具定义：只有 11 个能力，旧工具名不再进入模型上下文。
/// 具体对象用 ref 指向，具体写动作由 `operate` 的动作注册表发现。
package enum AICapabilityTools {
    package static var all: [AIRequestTool] {
        [search, play, playback, deliver, help]
    }

    /// 联网能力：只有用户在设置里开启后才暴露给模型。
    package static var web: [AIRequestTool] {
        [readURL]
    }

    package static var readURL: AIRequestTool {
        AIRequestTool(
            name: "read_url",
            description: "读取一个 http(s) 网页的正文与元数据（标题、描述、封面），用于回答「这个链接讲了什么」。图片链接不要用它，改用 understand(refs: [\"url:…\"])。不执行脚本、不下载附件、不跟随非 http(s) 协议，也不发送任何图库内容；内网与本机地址会被拒绝。",
            parameters: AILibraryTools.objectSchema([
                "url": AILibraryTools.stringSchema("要读取的 http(s) 地址"),
                "mode": AILibraryTools.enumSchema(["extract", "text", "metadata"],
                                                  "extract 正文加元数据（默认）；text 只要正文；metadata 只要元数据"),
                "max_chars": AILibraryTools.integerSchema("正文最多返回多少字，默认 8000，上限 20000",
                                                          minimum: 200, maximum: 20000)
            ], required: ["url"])
        )
    }

    package static var search: AIRequestTool {
        AIRequestTool(
            name: "search",
            description: "发现对象：按关键词、来源与类型检索照片 / 视频、相簿、文件夹、人物、旅行、影院、网络资源、网络影院、电视频道与节目，也能检索公网网页、图片地址与视频页面（国内网络优先 360 / 百度 / 搜狗，B 站走公开搜索接口，抖音 / 快手 / 小红书等站点页面可通过 site 限定），返回带稳定 ref 的分区结果。列表也走 search（例如 kinds=[album]）。只读。",
            parameters: AILibraryTools.objectSchema([
                "query": AILibraryTools.stringSchema("关键词；留空且给 kinds 时等价于列表"),
                "sources": AILibraryTools.arraySchema(["type": "string"],
                                                      description: "来源：library | cloud | cinema | catalog | network_cinema | tv | metadata | web | web_image | web_video"),
                "scope": AILibraryTools.enumSchema(["all", "module", "window"],
                                                   "检索范围，默认 all"),
                "kinds": AILibraryTools.arraySchema(["type": "string"],
                                                    description: "类型：photo | video | album | folder | person | trip | smart_album | cinema | movie | series | channel | program | catalog_item | network_cinema | candidate | web_page | web_image | web_video"),
                "filters": ["type": "object",
                            "description": "筛选：rating_min / flag / color_label / person / album_id / album_name / folder_id / folder_name / favorite / has_location / genre / year / watch_state / source / group / channel / day_offset；联网检索可加 media = page | image | video | all，site = douyin.com / bilibili.com / 图床域名",
                            "additionalProperties": true],
                "limit": AILibraryTools.integerSchema("每个来源最多返回多少条，默认 20，上限 100",
                                                      minimum: 1, maximum: 100),
                "cursor": AILibraryTools.stringSchema("翻页游标：上一轮返回的 next_cursor；也接受数字偏移"),
                "response_format": AILibraryTools.enumSchema(["brief", "normal", "full"],
                                                             "brief 只给 ref 与总数；normal 默认；full 带原始字段")
            ])
        )
    }

    package static var play: AIRequestTool {
        AIRequestTool(
            name: "play",
            description: "播放任何目标：照片 / 视频、影院条目与剧集、网络资源、网络影院、电视频道、节目回看、旅行回忆，以及联网检索到的公网视频直链（target 传 url:https://…mp4 / .m3u8）。抖音 / B 站等站点页面不能直接播放，只返回页面地址，请让用户在浏览器打开。target 传 ref（如 cinema:local/UUID、channel:cctv1）或照片 UUID。只打开播放器，不修改数据。",
            parameters: AILibraryTools.objectSchema([
                "target": AILibraryTools.stringSchema("要播放的 ref 或照片 UUID"),
                "start_at": ["type": ["string", "number"],
                             "description": "resume、秒数或 00:12:30"],
                "episode": ["type": "object",
                            "description": "剧集：{ season, episode } 或 next",
                            "additionalProperties": true],
                "mode": AILibraryTools.enumSchema(["auto", "direct", "remux", "transcode"],
                                                  "播放方式，默认 auto"),
                "audio_lang": AILibraryTools.stringSchema("首选音轨语言，可省略"),
                "subtitle_lang": AILibraryTools.stringSchema("首选字幕语言，可省略")
            ], required: ["target"])
        )
    }

    package static var playback: AIRequestTool {
        AIRequestTool(
            name: "playback",
            description: "查询或控制当前播放：status 返回标题、进度、时长、音轨、字幕与倍速；pause / resume / seek / seek_by / speed / volume / mute / subtitle / audio / stop 直接作用在播放器。不修改图库。",
            parameters: AILibraryTools.objectSchema([
                "action": AILibraryTools.enumSchema(["status", "pause", "resume", "seek", "seek_by",
                                                     "speed", "volume", "mute", "subtitle",
                                                     "audio", "stop"],
                                                    "要查询或执行的动作"),
                "value": ["type": ["number", "string"],
                          "description": "seek 的秒数 / seek_by 的相对秒数 / speed 的倍速 / volume 的 0–1 / mute 的 true-false / 音轨或字幕的序号或名称"]
            ], required: ["action"])
        )
    }

    package static var deliver: AIRequestTool {
        AIRequestTool(
            name: "deliver",
            description: "交付成果物：share_text 生成分享文案；report 生成体检、今日日报、续看汇总或影院报告；album / smart_album 创建可再次打开的对象。返回结果与可打开的目标；不影响原始数据。",
            parameters: AILibraryTools.objectSchema([
                "type": AILibraryTools.enumSchema(["album", "smart_album", "report", "share_text"],
                                                  "成果物类型"),
                "title": AILibraryTools.stringSchema("成果物标题"),
                "refs": AILibraryTools.arraySchema(["type": "string"],
                                                   description: "参与的照片 / 条目 ref"),
                "spec": ["type": "object",
                         "description": "附加参数：report.topic = health | today | resume | cinema；album 可带 name",
                         "additionalProperties": true],
                "destination": AILibraryTools.enumSchema(["library", "files", "clipboard"],
                                                         "交付位置，默认 library")
            ], required: ["type", "title"])
        )
    }

    package static var help: AIRequestTool {
        AIRequestTool(
            name: "help",
            description: "返回能力索引、operate 动作语法与当前可用动作；不确定某个动作的参数时先调用它。单次返回约 600 token。",
            parameters: AILibraryTools.objectSchema([
                "topic": AILibraryTools.stringSchema("能力 id 或动作 id，例如 operate / photo.rate；省略返回总览"),
                "domain": AILibraryTools.stringSchema("只看某个领域的动作：photo / album / folder / cinema / catalog / tv"),
                "target_type": AILibraryTools.stringSchema("按实体类型过滤，例如 photo / cinema")
            ])
        )
    }

    /// 主动追问：信息不足或存在多种合理解释时先问清楚再动手。
    /// 定义放在 `LumaAI`，对话循环与评测台共用同一份 schema。
    package static var askUser: AIRequestTool {
        AIRequestTool(
            name: "ask_user",
            description: "信息不足、存在多种合理解释或需要用户在几个选项里选择时，先问清楚再执行；无人值守的定时任务不可用。",
            parameters: AILibraryTools.objectSchema([
                "question": AILibraryTools.stringSchema("要问用户的问题，一句话说清楚缺什么"),
                "options": AILibraryTools.arraySchema(["type": "string"],
                                                      description: "可选的候选答案，最多 4 个；用户也可以自己输入")
            ], required: ["question"])
        )
    }
}
