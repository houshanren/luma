import Foundation
import LumaContentCore
import LumaDomain
import LumaSourceKit

/// 一次 M3U 拉取的结果：频道 + 列表头部声明的 EPG 地址。
struct TVSourceSnapshot {
    var channels: [TVChannel]
    var epgURLString: String?
}

/// 网络电视的 App 侧入口：真正的拉取、解析与频道模型推导都在
/// `LumaSourceKit/TVPlaylistService`，macOS 与 iPhone / iPad 共用那一份。
/// 这里只保留 App 内部既有的调用形状（`TVSourceSnapshot`）。
enum IPTVService {
    static func channels(for playlist: TVPlaylist) async throws -> [TVChannel] {
        try await load(for: playlist).channels
    }

    static func load(for playlist: TVPlaylist) async throws -> TVSourceSnapshot {
        let snapshot = try await TVPlaylistService.load(for: playlist)
        return TVSourceSnapshot(channels: snapshot.channels, epgURLString: snapshot.epgURLString)
    }
}