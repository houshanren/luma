using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Luma.Contract;
using Luma.Windows.Core.Host;
using Luma.Windows.Core.Network;

namespace Luma.Windows.Checks;

/// <summary>
/// Windows 主机的命令行断言（与 Swift 的 `Luma*Checks` 同一套做法：跑完非零码即失败）。
///
/// <list type="bullet">
/// <item>`dotnet run -- self`：离线自检（目录扫描 / 分页 / 设备表落盘）。</item>
/// <item>`dotnet run -- serve 图库目录 [端口]`：起真实主机，用 HTTP 走一遍鉴权、配对、查询、缩略图。</item>
/// </list>
/// </summary>
internal static class Program
{
    private static int _passed;
    private static int _failed;

    private static async Task<int> Main(string[] args)
    {
        var command = args.FirstOrDefault() ?? "self";
        try
        {
            switch (command)
            {
                case "self":
                    RunSelfChecks();
                    break;
                case "serve":
                    await RunServeAsync(args.Skip(1).ToArray());
                    break;
                default:
                    Console.WriteLine($"未知命令：{command}（可用：self / serve）");
                    return 2;
            }
        }
        catch (Exception error)
        {
            Console.WriteLine($"未捕获异常：{error}");
            _failed++;
        }

        Console.WriteLine();
        Console.WriteLine(_failed == 0
            ? $"全部检查通过（{_passed} 项）"
            : $"有 {_failed} 项失败，{_passed} 项通过");
        return _failed == 0 ? 0 : 1;
    }

    // MARK: - 离线自检

    private static void RunSelfChecks()
    {
        CheckLibraryScan();
        CheckPaging();
        CheckDeviceStorePersistence();
    }

    private static void CheckLibraryScan()
    {
        Section("目录扫描");
        var folder = CreateTempFolder();
        try
        {
            File.WriteAllBytes(Path.Combine(folder, "a.jpg"), new byte[4]);
            File.WriteAllBytes(Path.Combine(folder, "b.MP4"), new byte[4]);
            File.WriteAllBytes(Path.Combine(folder, "notes.txt"), new byte[4]);
            var nested = Directory.CreateDirectory(Path.Combine(folder, "sub")).FullName;
            File.WriteAllBytes(Path.Combine(nested, "c.png"), new byte[4]);

            var library = new LocalLibrary();
            library.SetFolder(folder);
            Expect(library.Count == 3, $"只收照片与视频（实际 {library.Count}）");
            Expect(library.VideoCount == 1, $"视频计数（实际 {library.VideoCount}）");

            // 同一路径反复扫描 ID 稳定，客户端缓存才不会失效。
            var first = LocalLibrary.IdFor(Path.Combine(folder, "a.jpg"));
            var again = LocalLibrary.IdFor(Path.Combine(folder, "a.jpg"));
            Expect(first == again, "同一路径 ID 稳定");
            Expect(first.Length == 32, "ID 是 32 位十六进制");
            Expect(LocalLibrary.IdFor(Path.Combine(folder, "b.MP4")) != first, "不同文件 ID 不同");

            library.SetFolder(null);
            Expect(library.Count == 0, "清空目录后计数归零");
        }
        finally
        {
            TryDelete(folder);
        }
    }

    private static void CheckPaging()
    {
        Section("分页");
        var folder = CreateTempFolder();
        try
        {
            for (var index = 0; index < 5; index++)
            {
                File.WriteAllBytes(Path.Combine(folder, $"p{index}.jpg"), new byte[4]);
            }

            var library = new LocalLibrary();
            library.SetFolder(folder);

            var (first, total) = library.Page(0, 2);
            Expect(first.Count == 2, "第一页取 2 条");
            Expect(total == 5, "总数是 5");
            var (second, _) = library.Page(2, 2);
            Expect(second.Count == 2 && second[0].Id != first[0].Id, "第二页与第一页不重复");
            var (beyond, beyondTotal) = library.Page(9, 2);
            Expect(beyond.Count == 0 && beyondTotal == 5, "越界返回空页但保留总数");
        }
        finally
        {
            TryDelete(folder);
        }
    }

    private static void CheckDeviceStorePersistence()
    {
        Section("设备表");
        var path = Path.Combine(Path.GetTempPath(), $"luma-host-devices-{Guid.NewGuid():N}.json");
        try
        {
            var store = new HostDeviceStore(path);
            var hostId = store.HostID;
            Expect(hostId.StartsWith("host-", StringComparison.Ordinal), "主机 ID 带 host- 前缀");

            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            store.Register("device-1", "客厅 iPad", HostDeviceKind.Ipad, "hash-1", now);
            Expect(store.Devices.Count == 1, "登记一台设备");

            var reopened = new HostDeviceStore(path);
            Expect(reopened.HostID == hostId, "主机 ID 落盘可复用");
            Expect(reopened.Devices.Count == 1, "设备落盘可复用");
            Expect(reopened.FindByTokenHash("hash-1")?.Id == "device-1", "按令牌哈希找到设备");

            store.Register("device-1", "改名的 iPad", HostDeviceKind.Ipad, "hash-2", now + 10);
            Expect(store.Devices.Count == 1, "同 ID 重复配对只留一条");
            Expect(store.FindByTokenHash("hash-1") is null, "旧令牌哈希被替换");

            Expect(store.Revoke("device-1"), "撤销成功");
            Expect(store.Devices.Count == 0, "撤销后设备表为空");
        }
        finally
        {
            if (File.Exists(path)) File.Delete(path);
        }
    }

    // MARK: - 真实主机

    private static async Task RunServeAsync(string[] args)
    {
        if (args.Length < 1)
        {
            throw new ArgumentException("用法：serve 图库目录 [端口]");
        }
        var folder = args[0];
        if (!Directory.Exists(folder))
        {
            throw new ArgumentException($"目录不存在：{folder}");
        }
        var port = args.Length > 1 && int.TryParse(args[1], out var parsed) ? parsed : 0;

        var library = new LocalLibrary();
        library.SetFolder(folder);

        var devices = new HostDeviceStore(Path.Combine(Path.GetTempPath(), $"luma-host-devices-{Guid.NewGuid():N}.json"));
        var startedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        // 缩略图用固定 JPEG 头：这条路只验证传输与状态码，解码由 App 侧的 WinRT 负责。
        var thumbnail = new byte[] { 0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46 };

        using var server = new HostServer(library,
                                          devices,
                                          () => new HostInfoResponse
                                          {
                                              ProtocolVersion = HostProtocol.SupportedVersion,
                                              HostName = Environment.MachineName,
                                              Platform = "windows",
                                              AppVersion = "check",
                                              LibraryName = new DirectoryInfo(folder).Name,
                                              AssetCount = library.Count,
                                              VideoCount = library.VideoCount,
                                              CatalogSourceCount = 0,
                                              TelevisionPlaylistCount = 0,
                                              Features = new HostFeatureFlags { Library = true },
                                              StartedAtEpoch = (int)Math.Min(startedAt, int.MaxValue),
                                          },
                                          (_, _) => thumbnail,
                                          () => "检查主机");
        server.Start(port);

        Section($"主机 {server.Address} · 图库 {library.Count} 项");
        var baseAddress = $"http://127.0.0.1:{server.Port}";
        using var http = new HttpClient { BaseAddress = new Uri(baseAddress), Timeout = TimeSpan.FromSeconds(10) };

        // 1. info 免鉴权
        var info = await http.GetAsync("/v1/info");
        Expect(info.StatusCode == HttpStatusCode.OK, "info 免鉴权返回 200");
        var infoBody = JsonSerializer.Deserialize<HostInfoResponse>(await info.Content.ReadAsStringAsync());
        Expect(infoBody?.Platform == "windows", "平台标识 windows");
        Expect(infoBody?.AssetCount == library.Count, "info 体量与图库一致");

        // 2. 受保护路由无令牌 401
        var anonymous = await http.GetAsync("/v1/query");
        Expect(anonymous.StatusCode == HttpStatusCode.Unauthorized, "查询无令牌返回 401");

        // 3. 配对：错码 401，正确码换令牌
        var wrong = await PostAsync(http, "/v1/pair", new HostPairRequest
        {
            Code = "000000",
            DeviceID = "check-device",
            DeviceName = "检查设备",
            DeviceKind = HostDeviceKind.Windows,
        });
        Expect(wrong == HttpStatusCode.Unauthorized, "错码返回 401");

        var pairing = server.MakePairingCode();
        Console.WriteLine($"  配对码 {pairing.Code}（5 分钟内有效）");
        var paired = await PostAsync(http, "/v1/pair", new HostPairRequest
        {
            Code = pairing.Code,
            DeviceID = "check-device",
            DeviceName = "检查设备",
            DeviceKind = HostDeviceKind.Windows,
        });
        Expect(paired == HttpStatusCode.OK, "正确配对码返回 200");

        var reuse = await PostAsync(http, "/v1/pair", new HostPairRequest
        {
            Code = pairing.Code,
            DeviceID = "check-device",
            DeviceName = "重复使用",
            DeviceKind = HostDeviceKind.Windows,
        });
        Expect(reuse == HttpStatusCode.Unauthorized, "一次性：同一配对码第二次返回 401");

        // 4. 令牌放行：查询 + 缩略图
        var (tokenStatus, tokenBody, token) = await PairForTokenAsync(http, server);
        Expect(tokenStatus == HttpStatusCode.OK && !string.IsNullOrEmpty(token), "配对拿到令牌");

        using var authorized = new HttpClient { BaseAddress = new Uri(baseAddress), Timeout = TimeSpan.FromSeconds(10) };
        authorized.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        var query = await authorized.GetAsync("/v1/query?offset=0&limit=10");
        Expect(query.StatusCode == HttpStatusCode.OK, "带令牌查询返回 200");
        var page = JsonSerializer.Deserialize<HostQueryResponse>(await query.Content.ReadAsStringAsync());
        Expect(page is not null && page.Total == library.Count, "查询总数与图库一致");
        Expect(page is not null && page.Items.Count <= 10, "limit 生效");

        var assetId = page?.Items.FirstOrDefault()?.Id;
        var thumb = await authorized.GetAsync($"/v1/thumb?id={assetId}&size=256");
        Expect(thumb.StatusCode == HttpStatusCode.OK, "缩略图返回 200");
        var bytes = await thumb.Content.ReadAsByteArrayAsync();
        Expect(bytes.Length > 0 && bytes[0] == 0xFF && bytes[1] == 0xD8, "缩略图是 JPEG");

        var missing = await authorized.GetAsync("/v1/thumb?id=not-exist");
        Expect(missing.StatusCode == HttpStatusCode.NotFound, "不存在的 id 返回 404");

        // 5. 详情 / 播放票据 / 原片
        var detail = await authorized.GetAsync($"/v1/asset/detail?id={assetId}");
        Expect(detail.StatusCode == HttpStatusCode.OK, "详情返回 200");
        var detailBody = JsonSerializer.Deserialize<HostAssetDetail>(await detail.Content.ReadAsStringAsync());
        Expect(detailBody?.FileSize > 0, "详情带文件大小");

        var playback = await authorized.GetAsync($"/v1/playback?id={assetId}");
        Expect(playback.StatusCode == HttpStatusCode.OK, "播放票据返回 200");
        var ticket = JsonSerializer.Deserialize<HostPlaybackTicket>(await playback.Content.ReadAsStringAsync());
        Expect(ticket?.Url.StartsWith("/v1/", StringComparison.Ordinal) == true, "票据里是相对地址");
        Expect(ticket?.SupportsRange == true, "票据声明支持 Range");

        var media = await authorized.GetAsync(ticket!.Url);
        Expect(media.StatusCode == HttpStatusCode.OK, "原片返回 200");
        var mediaBytes = await media.Content.ReadAsByteArrayAsync();
        Expect(mediaBytes.Length == detailBody!.FileSize, "原片长度与详情一致");

        using var ranged = new HttpRequestMessage(HttpMethod.Get, ticket.Url);
        ranged.Headers.Range = new RangeHeaderValue(0, 1);
        var rangeResponse = await authorized.SendAsync(ranged);
        Expect((int)rangeResponse.StatusCode == 206, "带 Range 返回 206");
        var rangeBytes = await rangeResponse.Content.ReadAsByteArrayAsync();
        Expect(rangeBytes.Length == 2, "Range 只回请求的两字节");

        var detailMissing = await authorized.GetAsync("/v1/asset/detail?id=not-exist");
        Expect(detailMissing.StatusCode == HttpStatusCode.NotFound, "不存在的详情返回 404");

        // 6. 撤销后旧令牌立刻失效
        var revoked = await PostAsync(authorized, "/v1/pair/revoke",
                                      new HostUnpairRequest { DeviceID = "check-device" });
        Expect(revoked == HttpStatusCode.OK, "撤销返回 200");
        var afterRevoke = await authorized.GetAsync("/v1/query");
        Expect(afterRevoke.StatusCode == HttpStatusCode.Unauthorized, "撤销后旧令牌 401");

        _ = tokenBody;
    }

    private static async Task<(HttpStatusCode Status, string Body, string Token)> PairForTokenAsync(
        HttpClient http, HostServer server)
    {
        var pairing = server.MakePairingCode();
        var request = new HttpRequestMessage(HttpMethod.Post, "/v1/pair")
        {
            Content = new StringContent(JsonSerializer.Serialize(new HostPairRequest
            {
                Code = pairing.Code,
                DeviceID = "check-device",
                DeviceName = "检查设备",
                DeviceKind = HostDeviceKind.Windows,
            }), Encoding.UTF8, "application/json"),
        };
        var response = await http.SendAsync(request);
        var body = await response.Content.ReadAsStringAsync();
        var parsed = JsonSerializer.Deserialize<HostPairResponse>(body);
        return (response.StatusCode, body, parsed?.Token ?? string.Empty);
    }

    private static async Task<HttpStatusCode> PostAsync<T>(HttpClient http, string path, T payload)
        => (await PostAsyncRaw(http, path, payload)).StatusCode;

    private static async Task<HttpResponseMessage> PostAsyncRaw<T>(HttpClient http, string path, T payload)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = new StringContent(JsonSerializer.Serialize(payload), Encoding.UTF8, "application/json"),
        };
        return await http.SendAsync(request);
    }

    // MARK: - 辅助

    private static string CreateTempFolder()
    {
        var folder = Path.Combine(Path.GetTempPath(), $"luma-library-{Guid.NewGuid():N}");
        Directory.CreateDirectory(folder);
        return folder;
    }

    private static void TryDelete(string folder)
    {
        try { Directory.Delete(folder, recursive: true); }
        catch (IOException) { }
    }

    private static void Section(string title) => Console.WriteLine($"\n[{title}]");

    private static void Expect(bool condition, string description)
    {
        if (condition)
        {
            _passed++;
            Console.WriteLine($"  PASS  {description}");
        }
        else
        {
            _failed++;
            Console.WriteLine($"  FAIL  {description}");
        }
    }
}