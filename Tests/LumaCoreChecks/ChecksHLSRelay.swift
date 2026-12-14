import Foundation
import PlaybackCore
import TestSupport

func runHLSRelayChecks() {
    // base64url 往返：影视站的地址里常有中文与查询参数。
    let upstream = "https://v.example.com/play/a%20b/index.m3u8?token=1+2/3"
    let token = HLSRelay.token(for: upstream)
    expect(!token.contains("=") && !token.contains("+") && !token.contains("/"),
           "token 用 base64url 字符，可直接放进查询串")
    expectEqual(HLSRelay.upstream(forToken: token) ?? "", upstream, "token 还原出原地址")
    expect(HLSRelay.upstream(forToken: "!!!") == nil, "非法 token 返回 nil")

    let base = URL(string: "https://v.example.com/play/nelqq8ja/index.m3u8")!
    let prefix = "http://127.0.0.1:9999/p?u="
    let playlist = """
    #EXTM3U
    #EXT-X-VERSION:3
    #EXT-X-TARGETDURATION:10
    #EXT-X-KEY:METHOD=AES-128,URI="enc.key",IV=0x00
    #EXT-X-MAP:URI="init.mp4"
    #EXTINF:10.0,
    plist0.ts
    #EXTINF:6.0,
    https://gs.other.com:999/hls/plist1.ts
    #EXT-X-ENDLIST
    """
    let rewritten = HLSRelay.rewritePlaylist(playlist, base: base, localPrefix: prefix)
    let lines = rewritten.components(separatedBy: "\n")

    expect(lines.contains { $0.hasPrefix(prefix + HLSRelay.token(for: "https://v.example.com/play/nelqq8ja/plist0.ts")) },
           "相对分片地址按播放列表位置解析后改写成中转地址")
    expect(lines.contains { $0.hasPrefix(prefix + HLSRelay.token(for: "https://gs.other.com:999/hls/plist1.ts")) },
           "绝对分片地址也改写成中转地址")
    expect(rewritten.contains("URI=\"" + prefix + HLSRelay.token(for: "https://v.example.com/play/nelqq8ja/enc.key") + "&e=.key\""),
           "EXT-X-KEY 的密钥地址被改写")
    expect(rewritten.contains("URI=\"" + prefix + HLSRelay.token(for: "https://v.example.com/play/nelqq8ja/init.mp4") + "&e=.mp4\""),
           "EXT-X-MAP 的初始化分片被改写")
    expect(rewritten.contains("#EXTINF:10.0,"), "时长标记原样保留")
    expect(rewritten.contains("#EXT-X-ENDLIST"), "结束标记原样保留")
    expect(!rewritten.contains("plist0.ts"), "改写后不再出现上游分片名")

    // 已经是中转地址的行不重复套一层（多级播放列表会被改写两次）。
    let again = HLSRelay.rewritePlaylist(rewritten, base: base, localPrefix: prefix)
    expectEqual(again, rewritten, "重复改写成幂等")

    // master 列表里的子列表同样要被改写。
    let master = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=800000
    720p/index.m3u8
    """
    let masterRewritten = HLSRelay.rewritePlaylist(master, base: base, localPrefix: prefix)
    expect(masterRewritten.contains(prefix + HLSRelay.token(for: "https://v.example.com/play/nelqq8ja/720p/index.m3u8")),
           "master 列表里的子播放列表被改写")
}