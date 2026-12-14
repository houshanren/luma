import CryptoKit
import Foundation
import LumaDomain
import LumaHostCore

// 多端联调用的最小主机：只跑 `/v1` HTTP 与技能码，不做索引与落库。
//
// 用途：
//   - Windows / Android / iOS 客户端在开发期需要一个"真的会封包"的主机；
//   - `swift run LumaHostDev --issue` 会签发一个演示码并打印，
//     客户端拿它走完"兑换 → 解密 → 提交"，验证 Swift 封包与各端解封的互操作。
//
// 生产环境的发码方是自有站点，不是这台机器；这里只是为了本地跑通环。

struct DevSource {
    static let demo: [SkillSourceConfig] = [
        SkillSourceConfig(id: "dev-cinema-1",
                          kind: .cinema,
                          name: "联调影院",
                          region: "cn",
                          provider: "maccms",
                          baseURL: "https://demo.luma.local",
                          apiBase: "https://demo.luma.local/api.php/provide/vod",
                          userAgent: "LumaDev/1.0"),
        SkillSourceConfig(id: "dev-catalog-1",
                          kind: .catalog,
                          name: "联调图集",
                          region: "cn",
                          provider: "jliji",
                          baseURL: "https://demo.luma.local/gallery"),
        SkillSourceConfig(id: "dev-tv-1",
                          kind: .television,
                          name: "联调电视",
                          region: "cn",
                          playlistURL: "https://demo.luma.local/live.m3u",
                          epgURL: "https://demo.luma.local/epg.xml"),
    ]
}

/// 极简参数解析：`--port 8790`、`--issue`、`--ttl 3600`。
func flagValue(_ name: String, in args: [String]) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

let arguments = Array(CommandLine.arguments.dropFirst())
let port = UInt16(flagValue("--port", in: arguments) ?? "8790") ?? 8790
let storageURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("luma-hostdev-skillcodes.json")

let store = SkillCodeStore(storageURL: storageURL)
let server = HostHTTPServer(host: "0.0.0.0", port: port)

// 配对与令牌：联调主机和正式主机用同一套鉴权，客户端才能验证 401 / 配对流程。
let devicesURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("luma-hostdev-devices.json")
let deviceStore = HostDeviceStore(storageURL: devicesURL)
let auth = HostAuthService(store: deviceStore) { "LumaHostDev" }
// 联调 BT 时用 `--no-auth` 跳过令牌，方便 curl 直接打 /v1/torrents。
if !arguments.contains("--no-auth") {
    auth.attach(to: server)
}
auth.register(on: server)
// 联调主机没有 Mac 界面点「允许」：请求一到就直接批准，
// 手机端的免输入配对（验证码 + 轮询）才能整条链路跑通。
auth.onPairRequest = { approval in
    print("[pair] \(approval.deviceName) · 验证码 \(approval.verifyCode) · 自动允许")
    _ = auth.approvePairRequest(id: approval.id)
}

let service = HostSkillService(store: store, allowIssue: true, installerThread: .inline) { config in
    // 联调主机不写库：打印出来就当作"已安装"，让 added* 计数真实反映客户端提交了什么。
    print("[install] \(config.kind.rawValue) · \(config.name) · \(config.baseURL ?? config.playlistURL ?? "-")")
    return true
}
service.register(on: server)

// 图库：扫一个本地目录，让 `/v1/query` / `/v1/thumb` 返回真实内容。
// 默认用仓库里的设计素材，`--library <目录>` 可换成自己的照片目录。
let libraryURL: URL
if let path = flagValue("--library", in: arguments) {
    libraryURL = URL(fileURLWithPath: path)
} else {
    libraryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("docs/design/assets/photos")
}
let library = DevLibrary(directory: libraryURL)
let libraryService = HostLibraryService(page: { offset, limit in
    library.page(offset: offset, limit: limit)
}, thumbnail: { id, pixel in
    library.thumbnail(id: id, pixel: pixel)
}, detail: { id in
    library.detail(id: id)
}, playback: { id in
    library.playbackTicket(id: id)
}, assetFile: { id in
    library.file(id: id)
}, thread: .inline)
libraryService.register(on: server)
print("联调图库：\(library.directory.path) · \(library.count) 项（\(library.videoCount) 段视频）")

// 相册回传：`/v1/imports` 把上传的原片收进临时收件箱，按内容哈希去重。
// 联调主机不建索引：入库只让客户端的「已回传」计数真实前进。
let inboxURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("luma-hostdev-inbox", isDirectory: true)
try? FileManager.default.createDirectory(at: inboxURL, withIntermediateDirectories: true)
let importService = HostImportService { fileURL, name, _ in
    let data = (try? Data(contentsOf: fileURL)) ?? Data()
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let title = name ?? fileURL.lastPathComponent
    let suffix = (title as NSString).pathExtension
    let target = inboxURL.appendingPathComponent(digest + (suffix.isEmpty ? "" : "." + suffix))
    let duplicate = FileManager.default.fileExists(atPath: target.path)
    if !duplicate {
        try? FileManager.default.copyItem(at: fileURL, to: target)
    }
    let total = (try? FileManager.default.contentsOfDirectory(atPath: inboxURL.path).count) ?? 0
    print("[import] \(title) · \(duplicate ? "已存在" : "新增") · 共 \(total) 项")
    return HostImportResult(assetID: "import-\(digest.prefix(12))",
                            duplicate: duplicate,
                            title: title,
                            total: total)
}
importService.register(on: server)

// BT：传入 rqbit 可执行文件即启用 /v1/torrents 与 /v1/torrent/stream。
// 不传则完全不碰进程与端口，普通联调不受影响。
// 引擎与服务都要活到进程结束：路由闭包是 weak self，放局部变量会被立刻释放。
var torrentEngineHolder: HostTorrentEngine?
var torrentServiceHolder: HostTorrentService?
if let enginePath = flagValue("--torrent-engine", in: arguments) {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("luma-hostdev-torrents")
    let engine = HostTorrentEngine(binary: URL(fileURLWithPath: enginePath),
                                   downloadDirectory: base.appendingPathComponent("downloads"),
                                   sessionDirectory: base.appendingPathComponent("session"),
                                   log: { print("[torrent] \($0)") })
    do {
        try engine.start()
        torrentEngineHolder = engine
        torrentServiceHolder = HostTorrentService(engine: engine, search: TorrentSearchService())
        torrentServiceHolder?.register(on: server)
        print("BT 引擎：\(enginePath) · 127.0.0.1:\(engine.port)")
    } catch {
        print("BT 引擎启动失败：\(error.localizedDescription)")
    }
}

// `/v1/info`：读数直接来自目录图库，客户端看到的数字与实际分页一致。
let startedAt = Int(Date().timeIntervalSince1970)
let infoService = HostInfoService(snapshot: {
    HostInfoSnapshot(hostName: "LumaHostDev",
                     platform: "macOS",
                     appVersion: "dev",
                     libraryName: library.directory.lastPathComponent,
                     assetCount: library.count,
                     videoCount: library.videoCount,
                     catalogSourceCount: DevSource.demo.filter { $0.kind != .television }.count,
                     televisionPlaylistCount: DevSource.demo.filter { $0.kind == .television }.count,
                     features: HostFeatureFlags(library: true,
                                                cinema: true,
                                                catalog: true,
                                                television: true,
                                                cloud: false),
                     startedAtEpoch: startedAt)
}, thread: .inline)
infoService.register(on: server)

let boundPort = try server.start()
print("LumaHostDev 已启动 0.0.0.0:\(boundPort)")
// 每次启动给一枚新码：客户端 `pair` 用它换令牌，之后 `redeem` 才不会被 401。
let pairing = auth.makePairingCode()
print("LUMA_PAIR_CODE=\(pairing.code)")

if arguments.contains("--issue") {
    let ttl = Int(flagValue("--ttl", in: arguments) ?? "3600") ?? 3600
    let issued = try store.issue(sources: DevSource.demo, ttlSeconds: ttl, oneTime: true)
    print("LUMA_SKILL_CODE=\(issued.code)")
    print("LUMA_SKILL_CODE_ID=\(issued.codeID)")
    for preview in issued.previews {
        print("LUMA_SKILL_PREVIEW=\(preview.kind.rawValue)|\(preview.name)|\(preview.region ?? "-")")
    }
}

print("按 Ctrl-C 结束。")
// stdout 重定向到日志文件时是块缓冲：不主动 flush，签发结果会迟迟看不到。
fflush(stdout)
RunLoop.current.run()