#if os(iOS)
import Foundation
import AVFoundation
import PlaybackCore
import LumaDomain
import LumaRemoteClient

/// 弹幕状态：一次播放会话一份。来源三路——本机旁挂文件、主机同目录旁挂文件、主机代拉 B 站。
@MainActor
@Observable
package final class MobileDanmakuStore {
    package init() {}

    package private(set) var timeline = DanmakuTimeline(items: [])
    package private(set) var source: DanmakuSource?
    package private(set) var note: String?
    package private(set) var isLoading = false
    /// 已经加载过的 key：换集才重新拉，同一个片源来回进出播放器不重复请求。
    package private(set) var loadedKey = ""
    private var cache: [String: HostDanmakuResponse] = [:]

    package var count: Int { timeline.count }
    package var isEmpty: Bool { timeline.count == 0 }

    /// 进播放器时自动取：本机文件先看同目录，其次主机条目。
    package func load(assetID: String?, localURL: URL?, client: HostClient?) async {
        if let localURL, localURL.isFileURL {
            let key = "file:\(localURL.path)"
            if loadedKey == key { return }
            if let sidecar = DanmakuSidecar.locate(videoPath: localURL.path),
               let data = try? Data(contentsOf: sidecar) {
                let items = DanmakuParser.parse(data: data, fileExtension: sidecar.pathExtension)
                if !items.isEmpty {
                    loadedKey = key
                    timeline = DanmakuTimeline(items: items)
                    source = source(for: sidecar.pathExtension)
                    note = nil
                    return
                }
            }
        }

        guard let assetID, !assetID.isEmpty else {
            note = "这个片源没有主机条目，取不到弹幕。"
            return
        }
        let key = "id:\(assetID)"
        if loadedKey == key { return }
        if let cached = cache[key] {
            loadedKey = key
            apply(cached)
            return
        }
        guard let client else {
            note = "还没连上主机，取不到弹幕。"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let reply = try await client.danmaku(id: assetID)
            remember(reply, key: key)
        } catch {
            note = "取弹幕失败：\(error.localizedDescription)"
        }
    }

    package func clear() {
        timeline = DanmakuTimeline(items: [])
        source = nil
        note = nil
        loadedKey = ""
    }

    private func remember(_ reply: HostDanmakuResponse, key: String) {
        if cache.count > 8 { cache.removeAll() }
        cache[key] = reply
        loadedKey = key
        apply(reply)
    }

    private func apply(_ reply: HostDanmakuResponse) {
        timeline = DanmakuTimeline(items: reply.items)
        source = reply.source
        note = reply.note
    }

    private func source(for pathExtension: String) -> DanmakuSource {
        switch pathExtension.lowercased() {
        case "ass", "ssa": return .sidecarASS
        case "json": return .sidecarJSON
        default: return .sidecarXML
        }
    }

    #if DEBUG
    /// 截图 / 真机验证用：不依赖网络与片源，直接铺一屏像样的弹幕。
    package func seedDemo() {
        let lines = ["前方高能", "这也太帅了吧", "考古打卡 2026", "笑死我了哈哈哈", "名场面来了",
                     "第三次重温了", "背景音乐是什么", "awsl", "这个镜头值一个亿", "弹幕护体",
                     "终于等到这一段", "细节拉满", "暂停截图当壁纸", "爷青回", "这一段百看不厌",
                     "有没有人和我一样", "刀死我了", "收下我的膝盖", "全程高能预警", "画质真顶",
                     "耳机党狂喜", "这里必须刷一波", "眼泪不争气", "二刷依然好哭"]
        var items: [DanmakuItem] = []
        for index in 0..<200 {
            let text = lines[index % lines.count]
            let mode: DanmakuMode = index % 23 == 0 ? .top : (index % 29 == 0 ? .bottom : .scroll)
            let color = index % 11 == 0 ? 0xFFD24A : (index % 17 == 0 ? 0x7AD7FF : 0xFFFFFF)
            items.append(DanmakuItem(id: "demo\(index)",
                                     time: Double(index) * 0.42,
                                     mode: mode,
                                     color: color,
                                     text: text,
                                     source: .manual))
        }
        timeline = DanmakuTimeline(items: items)
        source = .manual
        note = nil
        loadedKey = "demo"
    }
    #endif
}
#endif
