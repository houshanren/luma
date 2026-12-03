import Foundation
import PlaybackCore
import TestSupport

func runDanmakuChecks() {

    // MARK: B 站 XML

    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <i>
      <chatserver>chat.bilibili.com</chatserver>
      <d p="12.5,1,25,16777215,1700000000,0,abc123,1001">普通滚动</d>
      <d p="3.2,5,25,255,1700000001,0,def456,1002">顶部固定</d>
      <d p="8.0,4,18,16711680,1700000002,0,ghi789,1003">底部 &amp; 红色</d>
      <d p="5.0,7,25,16777215,1700000003,0,jkl012,1004">高级弹幕应丢弃</d>
      <d p="-1,1,25,16777215,1700000004,0,mno345,1005">负时间应丢弃</d>
      <d p="6.0,1,25,16777215,1700000005,0,pqr678,1006">   </d>
    </i>
    """
    let xmlItems = DanmakuParser.parse(data: Data(xml.utf8), fileExtension: "xml")
    expectEqual(xmlItems.count, 3, "XML 只保留 3 条合法弹幕")
    expectEqual(xmlItems.map(\.time), [3.2, 8.0, 12.5], "XML 按时间排序")
    expectEqual(xmlItems.first?.mode ?? .scroll, .top, "mode 5 映射成顶部")
    expectEqual(xmlItems[1].mode, .bottom, "mode 4 映射成底部")
    expectEqual(xmlItems[1].color, 0xFF0000, "十进制颜色转成 0xRRGGBB")
    expectEqual(xmlItems[1].text, "底部 & 红色", "XML 实体被还原")
    expectEqual(xmlItems[1].fontSize ?? 0, 18, "字号原样保留")
    expectEqual(xmlItems[2].id, "1001", "dmid 作为稳定 id")
    expectEqual(xmlItems[2].source, .sidecarXML, "来源标记为同名 XML")

    // XML 头不合法（未转义的 &）时要能退回按标签抓。
    let brokenXML = "<i><d p=\"1.0,1,25,16777215,1,0,u1,9001\">A & B</d></i>"
    let brokenItems = DanmakuParser.parse(data: Data(brokenXML.utf8), fileExtension: "xml")
    expectEqual(brokenItems.count, 1, "坏 XML 走正则兜底仍能解析")
    expectEqual(brokenItems.first?.text ?? "", "A & B", "兜底路径保留正文")

    // MARK: 通用 JSON

    let json = """
    {"comments": [
      {"time": 2.5, "text": "第二条", "mode": 5, "color": 255},
      {"time": "1.5", "text": "第一条"},
      {"time": 4.0, "text": "   "}
    ]}
    """
    let jsonItems = DanmakuParser.parse(data: Data(json.utf8), fileExtension: "json")
    expectEqual(jsonItems.count, 2, "JSON 丢掉空文本")
    expectEqual(jsonItems.map(\.time), [1.5, 2.5], "JSON 字符串时间也能解析")
    expectEqual(jsonItems[1].mode, .top, "JSON mode 5 映射成顶部")
    expectEqual(jsonItems[1].color, 255, "JSON 颜色直接当 0xRRGGBB")

    // MARK: 弹幕 ASS

    let ass = """
    [Script Info]
    Title: danmaku

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,54,&H0000FF00,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:02.00,0:00:09.00,Default,,0,0,0,,{\\an8}顶部弹幕
    Dialogue: 0,0:00:03.00,0:00:10.00,Default,,0,0,0,,{\\an2}底部弹幕
    Dialogue: 0,0:00:04.00,0:00:11.00,Default,,0,0,0,,滚动弹幕
    """
    let assItems = DanmakuParser.parse(data: Data(ass.utf8), fileExtension: "ass")
    expectEqual(assItems.count, 3, "ASS 三条弹幕")
    expectEqual(assItems.first?.mode ?? .scroll, .top, "\\an8 映射成顶部")
    expectEqual(assItems[1].mode, .bottom, "\\an2 映射成底部")
    expectEqual(assItems[2].mode, .bottom, "样式对齐 2 也映射成底部")
    expectEqual(assItems[2].time, 4, "ASS 起始时间")
    expectEqual(assItems[2].source, .sidecarASS, "来源标记为同名 ASS")

    let bareASS = """
    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,没有样式对齐
    """
    let bareItems = DanmakuParser.parse(data: Data(bareASS.utf8), fileExtension: "ass")
    expectEqual(bareItems.first?.mode ?? .bottom, .scroll, "拿不到对齐信息时按滚动处理")

    // MARK: 多源合并

    let a = [
        DanmakuItem(time: 10.0, text: "哈哈哈哈哈", source: .sidecarXML),
        DanmakuItem(time: 10.4, text: "前方高能", source: .sidecarXML)
    ]
    let b = [
        DanmakuItem(time: 10.2, text: "哈哈哈哈哈！", source: .bilibili),
        DanmakuItem(time: 20.0, text: "哈哈哈哈哈", source: .bilibili)
    ]
    let merged = DanmakuMerge.merge([a, b], window: 1.0)
    expectEqual(merged.count, 3, "同一秒的重复文本只留一条，跨秒保留")
    expectEqual(merged.first?.source ?? .bilibili, .sidecarXML, "去重时保留靠前来源")
    expectEqual(merged.map(\.time), [10.0, 10.4, 20.0], "合并结果按时间排序")
    expectEqual(DanmakuMerge.normalized("前方 高能!!"), "前方高能", "归一化去掉空白与标点")
    expectEqual(DanmakuMerge.merge([[], []]).count, 0, "空输入返回空")

    // MARK: 轨道分配

    let crowded = (0..<40).map { index in
        DanmakuItem(id: "c\(index)", time: 1.0, text: "同一秒的弹幕 \(index)")
    }
    let placed = DanmakuLayout.plan(crowded, screenWidth: 390, screenHeight: 300, fontSize: 25)
    let lanes = DanmakuLayout.laneCount(screenHeight: 300, fontSize: 25)
    expectEqual(lanes, 8, "300pt 高、25pt 字号排 8 轨")
    expect(placed.count <= lanes, "同一秒挤不下的弹幕被丢弃")
    expectEqual(Set(placed.map(\.lane)).count, placed.count, "同一时刻每条弹幕各自占一轨")

    var laneEnd: [Int: Double] = [:]
    for placement in placed.sorted(by: { $0.start < $1.start }) {
        if let last = laneEnd[placement.lane] {
            expect(last <= placement.start, "同轨弹幕不重叠 · 轨 \(placement.lane)")
        }
        laneEnd[placement.lane] = placement.end
    }

    // 间隔足够时全部都能排上，且滚动时长随文本长度变化。
    let spread = (0..<12).map { index in
        DanmakuItem(id: "s\(index)", time: Double(index) * 3, text: index % 2 == 0 ? "短" : "很长的一条弹幕内容在这里")
    }
    let spreadPlaced = DanmakuLayout.plan(spread, screenWidth: 390, screenHeight: 300, fontSize: 25)
    expectEqual(spreadPlaced.count, 12, "间隔够时一条不丢")
    let durations = spreadPlaced.map(\.duration)
    expect((durations.max() ?? 0) > (durations.min() ?? 0), "长文本滚动更久")

    // 顶部与底部各占各的轨道，互不影响。
    let fixed = [
        DanmakuItem(id: "t1", time: 1, mode: .top, text: "顶部一"),
        DanmakuItem(id: "t2", time: 1, mode: .top, text: "顶部二"),
        DanmakuItem(id: "b1", time: 1, mode: .bottom, text: "底部一"),
        DanmakuItem(id: "b2", time: 1, mode: .bottom, text: "底部二")
    ]
    let fixedPlaced = DanmakuLayout.plan(fixed, screenWidth: 390, screenHeight: 300, fontSize: 25)
    expectEqual(fixedPlaced.count, 4, "顶 / 底弹幕各排各的轨")
    expectEqual(Set(fixedPlaced.filter { $0.item.mode == .top }.map(\.lane)), [0, 1], "顶部从 0 轨往下排")
    expectEqual(Set(fixedPlaced.filter { $0.item.mode == .bottom }.map(\.lane)), [0, 1], "底部同样从 0 轨起算")

    expect(DanmakuLayout.estimatedWidth("弹幕", fontSize: 25) > DanmakuLayout.estimatedWidth("ab", fontSize: 25),
           "中日韩字符比 ASCII 宽")
    expectEqual(DanmakuLayout.laneCount(screenHeight: 10, fontSize: 25), 1, "再矮也至少留一轨")

    // MARK: 时间窗

    let many = (0..<5000).map { index in
        DanmakuItem(id: "m\(index)", time: Double(index) * 0.1, text: "第 \(index) 条")
    }
    let timeline = DanmakuTimeline(items: many)
    expectEqual(timeline.count, 5000, "时间线装下全部弹幕")
    let window = timeline.items(in: 100.0..<101.0)
    expectEqual(window.count, 10, "1 秒窗口取到 10 条")
    expectEqual(window.first?.time ?? -1, 100.0, "窗口左边界包含")
    expect(window.allSatisfy { $0.time >= 100 && $0.time < 101 }, "窗口内时间都在范围内")
    expectEqual(timeline.items(in: 100.0..<100.0).count, 0, "空区间返回空")
    expectEqual(timeline.items(in: 99999..<100000).count, 0, "越界区间返回空")
    let around = timeline.items(around: 50.0, lead: 0.5, tail: 10)
    expect(around.count >= 100 && around.count <= 111, "around 取到提前量到尾巴的区间")
    expect(around.allSatisfy { $0.time >= 49.4 && $0.time < 60.6 }, "around 区间外的弹幕不混进来")

    // MARK: 弹弹play 导出

    let dandanplay = """
    {"count": 3, "comments": [
      {"cid": 1, "p": "2.5,1,25,16777215,1600000000,0,abc", "m": "滚动一条"},
      {"cid": 2, "p": "4.0,5,25,255,1600000001,0,def", "m": "顶部一条"},
      {"cid": 3, "p": "5.0,7,25,16777215,1600000002,0,ghi", "m": "高级弹幕丢弃"}
    ]}
    """
    let ddpItems = DanmakuParser.parse(data: Data(dandanplay.utf8), fileExtension: "json")
    expectEqual(ddpItems.count, 2, "弹弹play 的 p+m 格式解析两条")
    expectEqual(ddpItems.first?.time ?? -1, 2.5, "弹弹play 时间取自 p 首段")
    expectEqual(ddpItems.first?.text ?? "", "滚动一条", "弹弹play 正文取自 m")
    expectEqual(ddpItems.last?.mode ?? .scroll, .top, "弹弹play 模式映射正确")
    expectEqual(ddpItems.last?.color, 255, "弹弹play 颜色取自 p 第 4 段")

    // MARK: 旁挂文件

    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-danmaku-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let video = folder.appendingPathComponent("电影.mp4")
    FileManager.default.createFile(atPath: video.path, contents: Data())
    expect(DanmakuSidecar.locate(videoPath: video.path) == nil, "只有视频时找不到弹幕")
    let sidecar = folder.appendingPathComponent("电影.xml")
    try? Data("<i><d p=\"1,1,25,16777215,1,0,u,1\">hi</d></i>".utf8).write(to: sidecar)
    expectEqual(DanmakuSidecar.locate(videoPath: video.path)?.lastPathComponent ?? "", "电影.xml",
                "同名 XML 命中")
    expectEqual(DanmakuSidecar.locate(videoPath: folder.appendingPathComponent("别的.mp4").path) == nil,
                true, "主文件名不同不算旁挂")
    try? FileManager.default.removeItem(at: folder)
}