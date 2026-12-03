using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Luma.Contract;
using Luma.Windows.Core.Network;

namespace Luma.Windows.Core.Host;

/// <summary>`/v1` 的统一错误体，与 Swift 的 `HostErrorBody` 对应：`{ "error": "说明" }`。</summary>
public sealed record HostErrorBody([property: JsonPropertyName("error")] string? Error);

/// <summary>一台已配对设备的落盘记录。只存令牌哈希，主机被翻也换不回令牌。</summary>
public sealed record HostPairedDevice(
    string Id,
    string Name,
    HostDeviceKind Kind,
    string TokenHash,
    long PairedAtEpoch,
    long LastSeenEpoch)
{
    public HostDeviceInfo ToInfo() => new()
    {
        Id = Id,
        Name = Name,
        Kind = Kind,
        PairedAtEpoch = (int)Math.Clamp(PairedAtEpoch, 0, int.MaxValue),
        LastSeenEpoch = (int)Math.Clamp(LastSeenEpoch, 0, int.MaxValue),
    };
}

/// <summary>`%LOCALAPPDATA%\Luma\host-devices.json`：主机身份与设备表。</summary>
public sealed class HostDeviceStore
{
    private sealed class Snapshot
    {
        public string? HostID { get; set; }
        public List<HostPairedDevice> Devices { get; set; } = new();
    }

    private readonly string _path;
    private readonly object _lock = new();
    private Snapshot _snapshot;

    public HostDeviceStore(string? path = null)
    {
        _path = path ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "Luma", "host-devices.json");
        _snapshot = Load();
    }

    public string HostID
    {
        get
        {
            lock (_lock)
            {
                if (_snapshot.HostID is { Length: > 0 } existing) return existing;
                var generated = "host-" + Guid.NewGuid().ToString("N");
                _snapshot.HostID = generated;
                Save();
                return generated;
            }
        }
    }

    public IReadOnlyList<HostPairedDevice> Devices
    {
        get { lock (_lock) return _snapshot.Devices.OrderByDescending(d => d.PairedAtEpoch).ToList(); }
    }

    public HostPairedDevice? FindByTokenHash(string hash)
    {
        lock (_lock) return _snapshot.Devices.FirstOrDefault(device => device.TokenHash == hash);
    }

    public HostPairedDevice Register(string id, string name, HostDeviceKind kind, string tokenHash, long now)
    {
        lock (_lock)
        {
            _snapshot.Devices.RemoveAll(device => device.Id == id);
            var record = new HostPairedDevice(id, name, kind, tokenHash, now, now);
            _snapshot.Devices.Add(record);
            Save();
            return record;
        }
    }

    /// <summary>刷新最近活跃时间；每分钟才落一次盘。</summary>
    public void Touch(string id, long now)
    {
        lock (_lock)
        {
            var index = _snapshot.Devices.FindIndex(device => device.Id == id);
            if (index < 0) return;
            var device = _snapshot.Devices[index];
            if (now - device.LastSeenEpoch < 60) return;
            _snapshot.Devices[index] = device with { LastSeenEpoch = now };
            Save();
        }
    }

    public bool Revoke(string id)
    {
        lock (_lock)
        {
            var removed = _snapshot.Devices.RemoveAll(device => device.Id == id) > 0;
            if (removed) Save();
            return removed;
        }
    }

    private Snapshot Load()
    {
        try
        {
            if (!File.Exists(_path)) return new Snapshot();
            return JsonSerializer.Deserialize<Snapshot>(File.ReadAllText(_path)) ?? new Snapshot();
        }
        catch (Exception error) when (error is IOException or JsonException)
        {
            return new Snapshot();
        }
    }

    private void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
            File.WriteAllText(_path, JsonSerializer.Serialize(_snapshot, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (IOException)
        {
            // 记不住不影响本次运行。
        }
    }
}

/// <summary>
/// Windows 主机：对局域网提供与 Mac 完全相同的 `/v1`。
///
/// 首版只覆盖「连得上、看得见」：info / pair / devices / query / thumb 五个路由。
/// 索引、导入、HLS 转码是后续工作，路由表里预留了位置。
/// </summary>
public sealed class HostServer : IDisposable
{
    public const int DefaultPort = 8790;
    private const int PairingTtlSeconds = 300;
    private const int MaxPairFailures = 5;
    private static readonly TimeSpan FailureWindow = TimeSpan.FromMinutes(1);

    private readonly LocalLibrary _library;
    private readonly HostDeviceStore _devices;
    private readonly Func<string, int, byte[]?> _thumbnail;
    private readonly Func<HostInfoResponse> _info;
    private readonly Func<string> _hostName;
    private readonly object _lock = new();
    private readonly List<DateTime> _failures = new();

    private TcpListener? _listener;
    private CancellationTokenSource? _cts;
    private (string Code, DateTime ExpiresAt)? _pairing;

    /// <param name="info">主机状态快照：由 App 侧注入，主机层不读图库之外的东西。</param>
    /// <param name="thumbnail">(完整路径, 边长) → JPEG 字节；取不到返回 null。解码在 App 侧（WinRT）。</param>
    public HostServer(LocalLibrary library,
                      HostDeviceStore devices,
                      Func<HostInfoResponse> info,
                      Func<string, int, byte[]?> thumbnail,
                      Func<string>? hostName = null)
    {
        _library = library;
        _devices = devices;
        _info = info;
        _thumbnail = thumbnail;
        _hostName = hostName ?? (() => Environment.MachineName);
    }

    public int Port { get; private set; }

    public bool IsRunning => _listener is not null;

    public string Address => $"http://{LocalAddress()}:{Port}";

    public string HostID => _devices.HostID;

    public IReadOnlyList<HostPairedDevice> Devices => _devices.Devices;

    // MARK: - 生命周期

    public void Start(int port)
    {
        if (_listener is not null) return;
        var listener = new TcpListener(IPAddress.Any, port);
        listener.Start();
        _listener = listener;
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        _cts = new CancellationTokenSource();
        _ = AcceptLoopAsync(listener, _cts.Token);
    }

    public void Stop()
    {
        _cts?.Cancel();
        _listener?.Stop();
        _listener = null;
        _cts = null;
        Port = 0;
        lock (_lock) _pairing = null;
    }

    public void Dispose() => Stop();

    // MARK: - 配对码

    /// <summary>生成 6 位配对码（5 分钟、一次性）。</summary>
    public (string Code, DateTime ExpiresAt) MakePairingCode()
    {
        var code = RandomNumberGenerator.GetInt32(100_000, 1_000_000).ToString();
        var pairing = (code, DateTime.UtcNow.AddSeconds(PairingTtlSeconds));
        lock (_lock) _pairing = pairing;
        return pairing;
    }

    public (string Code, DateTime ExpiresAt)? CurrentPairingCode()
    {
        lock (_lock)
        {
            if (_pairing is { } pairing && pairing.ExpiresAt > DateTime.UtcNow) return pairing;
            _pairing = null;
            return null;
        }
    }

    public bool Revoke(string deviceId) => _devices.Revoke(deviceId);

    // MARK: - 接收

    private async Task AcceptLoopAsync(TcpListener listener, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            TcpClient client;
            try
            {
                client = await listener.AcceptTcpClientAsync(token).ConfigureAwait(false);
            }
            catch (Exception)
            {
                return;
            }

            _ = Task.Run(() => ServeAsync(client), CancellationToken.None);
        }
    }

    private async Task ServeAsync(TcpClient client)
    {
        using (client)
        {
            try
            {
                client.ReceiveTimeout = 10_000;
                using var stream = client.GetStream();
                var request = await ReadRequestAsync(stream).ConfigureAwait(false);
                var response = request is null ? Respond(400, "{\"error\":\"malformed request\"}") : Handle(request);

                var length = response.FileSlice?.Length ?? response.Body?.Length ?? 0;
                var head = new StringBuilder()
                    .Append($"HTTP/1.1 {response.Status} {Reason(response.Status)}\r\n")
                    .Append($"Content-Type: {response.ContentType}\r\n")
                    .Append($"Content-Length: {length}\r\n");
                if (response.Headers is { } headers)
                {
                    foreach (var (name, value) in headers)
                    {
                        head.Append($"{name}: {value}\r\n");
                    }
                }
                head.Append("Connection: close\r\n\r\n");
                await stream.WriteAsync(Encoding.ASCII.GetBytes(head.ToString())).ConfigureAwait(false);

                if (response.FileSlice is { } slice)
                {
                    await WriteFileSliceAsync(stream, slice).ConfigureAwait(false);
                }
                else if (response.Body is { Length: > 0 } body)
                {
                    await stream.WriteAsync(body).ConfigureAwait(false);
                }
            }
            catch (Exception)
            {
                // 客户端提前断开：这次连接作废，不影响其它请求。
            }
        }
    }

    /// <summary>按块把文件片段发给客户端：视频动辄上 GB，不能整个读进内存。</summary>
    private static async Task WriteFileSliceAsync(NetworkStream stream, (string Path, long Offset, long Length) slice)
    {
        using var file = new FileStream(slice.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite,
                                        bufferSize: 64 * 1024, useAsync: true);
        file.Seek(slice.Offset, SeekOrigin.Begin);
        var buffer = new byte[64 * 1024];
        var remaining = slice.Length;
        while (remaining > 0)
        {
            var want = (int)Math.Min(buffer.Length, remaining);
            var read = await file.ReadAsync(buffer.AsMemory(0, want)).ConfigureAwait(false);
            if (read <= 0) break;
            await stream.WriteAsync(buffer.AsMemory(0, read)).ConfigureAwait(false);
            remaining -= read;
        }
    }

    private sealed record Request(string Method, string Path, Dictionary<string, string> Query,
                                  Dictionary<string, string> Headers, byte[] Body);

    private static async Task<Request?> ReadRequestAsync(NetworkStream stream)
    {
        var buffer = new byte[8192];
        using var raw = new MemoryStream();
        while (true)
        {
            var read = await stream.ReadAsync(buffer).ConfigureAwait(false);
            if (read <= 0) return null;
            raw.Write(buffer, 0, read);
            var text = Encoding.ASCII.GetString(raw.GetBuffer(), 0, (int)raw.Length);
            var headerEnd = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
            if (headerEnd >= 0)
            {
                var head = text[..headerEnd];
                var lines = head.Split("\r\n");
                var parts = lines[0].Split(' ');
                if (parts.Length < 2) return null;

                var target = parts[1];
                var query = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                var mark = target.IndexOf('?');
                if (mark >= 0)
                {
                    foreach (var pair in target[(mark + 1)..].Split('&', StringSplitOptions.RemoveEmptyEntries))
                    {
                        var kv = pair.Split('=', 2);
                        query[Uri.UnescapeDataString(kv[0])] = kv.Length > 1 ? Uri.UnescapeDataString(kv[1]) : string.Empty;
                    }
                    target = target[..mark];
                }

                var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (var line in lines.Skip(1))
                {
                    var colon = line.IndexOf(':');
                    if (colon <= 0) continue;
                    headers[line[..colon].Trim()] = line[(colon + 1)..].Trim();
                }

                var length = headers.TryGetValue("Content-Length", out var lengthText) && int.TryParse(lengthText, out var parsed)
                    ? parsed : 0;
                var bodyOffset = headerEnd + 4;
                while (raw.Length - bodyOffset < length)
                {
                    var more = await stream.ReadAsync(buffer).ConfigureAwait(false);
                    if (more <= 0) break;
                    raw.Write(buffer, 0, more);
                }

                var body = new byte[Math.Min(length, (int)raw.Length - bodyOffset)];
                Array.Copy(raw.GetBuffer(), bodyOffset, body, 0, body.Length);
                return new Request(parts[0].ToUpperInvariant(), target, query, headers, body);
            }
            if (raw.Length > 256 * 1024) return null;
        }
    }

    // MARK: - 路由

    private sealed record Response(int Status,
                                   string ContentType,
                                   byte[]? Body,
                                   Dictionary<string, string>? Headers = null,
                                   (string Path, long Offset, long Length)? FileSlice = null);

    private Response Handle(Request request)
    {
        // 鉴权先于路由：没令牌连「这个路由存不存在」都不告诉对方。
        if (request.Path is not (HostProtocol.InfoPath or HostProtocol.PairPath) && !IsAuthorized(request))
        {
            return Fail(401, "unauthorized");
        }

        return (request.Method, request.Path) switch
        {
            ("GET", HostProtocol.InfoPath) => Json(200, _info()),
            ("POST", HostProtocol.PairPath) => Pair(request),
            ("GET", HostProtocol.DevicesPath) => Json(200, new HostDeviceListResponse
            {
                Items = _devices.Devices.Select(device => device.ToInfo()).ToList(),
            }),
            ("POST", HostProtocol.UnpairPath) => Unpair(request),
            ("GET", HostProtocol.QueryPath) => Query(request),
            ("GET", HostProtocol.ThumbPath) => Thumb(request),
            ("GET", HostProtocol.DetailPath) => Detail(request),
            ("GET", HostProtocol.PlaybackPath) => Playback(request),
            ("GET", HostProtocol.AssetPath) => Media(request),
            ("GET", HostProtocol.VideoPath) => Media(request),
            _ => Fail(404, $"no route for {request.Method} {request.Path}"),
        };
    }

    private Response Pair(Request request)
    {
        HostPairRequest? body;
        try
        {
            body = JsonSerializer.Deserialize<HostPairRequest>(request.Body);
        }
        catch (JsonException)
        {
            body = null;
        }
        if (body is null || string.IsNullOrWhiteSpace(body.DeviceID))
        {
            return Fail(400, "请求体不是合法的 HostPairRequest");
        }

        var now = DateTime.UtcNow;
        lock (_lock)
        {
            _failures.RemoveAll(time => now - time >= FailureWindow);
            if (_failures.Count >= MaxPairFailures)
            {
                return Fail(429, "配对尝试过多，请稍后再试");
            }
        }

        var code = body.Code.Trim();
        var active = CurrentPairingCode();
        if (active is null || active.Value.Code != code)
        {
            lock (_lock) _failures.Add(now);
            return Fail(401, "配对码不正确或已过期");
        }

        lock (_lock) _pairing = null;

        var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
                           .Replace('+', '-').Replace('/', '_').TrimEnd('=');
        var name = string.IsNullOrWhiteSpace(body.DeviceName) ? body.DeviceKind.ToString() : body.DeviceName;
        var record = _devices.Register(body.DeviceID, name, body.DeviceKind, Hash(token),
                                       new DateTimeOffset(now).ToUnixTimeSeconds());
        return Json(200, new HostPairResponse
        {
            Token = token,
            HostID = _devices.HostID,
            HostName = _hostName(),
            ProtocolVersion = HostProtocol.SupportedVersion,
            PairedAtEpoch = (int)Math.Clamp(record.PairedAtEpoch, 0, int.MaxValue),
        });
    }

    private Response Unpair(Request request)
    {
        HostUnpairRequest? body;
        try
        {
            body = JsonSerializer.Deserialize<HostUnpairRequest>(request.Body);
        }
        catch (JsonException)
        {
            body = null;
        }
        if (body is null || string.IsNullOrWhiteSpace(body.DeviceID))
        {
            return Fail(400, "请求体不是合法的 HostUnpairRequest");
        }
        return _devices.Revoke(body.DeviceID)
            ? Fail(200, "revoked")
            : Fail(404, "设备不存在");
    }

    private Response Query(Request request)
    {
        var offset = request.Query.TryGetValue("offset", out var offsetText) && int.TryParse(offsetText, out var parsedOffset)
            ? Math.Max(0, parsedOffset) : 0;
        var limit = request.Query.TryGetValue("limit", out var limitText) && int.TryParse(limitText, out var parsedLimit)
            ? Math.Clamp(parsedLimit, 1, HostProtocol.MaxQueryLimit) : HostProtocol.DefaultQueryLimit;

        var (items, total) = _library.Page(offset, limit);
        return Json(200, new HostQueryResponse
        {
            Items = items.ToList(),
            Offset = offset,
            Limit = limit,
            Total = total,
        });
    }

    private Response Thumb(Request request)
    {
        if (!request.Query.TryGetValue("id", out var id) || string.IsNullOrEmpty(id))
        {
            return Fail(400, "缺少 id");
        }
        var pixel = request.Query.TryGetValue("size", out var sizeText) && int.TryParse(sizeText, out var parsed)
            ? Math.Clamp(parsed, HostProtocol.MinThumbPixel, HostProtocol.MaxThumbPixel)
            : HostProtocol.DefaultThumbPixel;

        var asset = _library.Find(id);
        if (asset is null) return Fail(404, "缩略图不可用");

        var bytes = _thumbnail(asset.FullPath, pixel);
        if (bytes is null || bytes.Length == 0) return Fail(404, "缩略图不可用");
        return new Response(200, "image/jpeg", bytes);
    }

    // MARK: - 详情与播放

    private Response Detail(Request request)
    {
        if (!TryFind(request, out var asset)) return Fail(400, "缺少 id");
        if (asset is null) return Fail(404, "内容不存在");

        var file = new FileInfo(asset.FullPath);
        return Json(200, new HostAssetDetail
        {
            Id = asset.Id,
            Name = asset.Name,
            CapturedAtEpoch = (int)Math.Clamp(asset.CapturedAtEpoch, 0, int.MaxValue),
            AddedAtEpoch = (int)Math.Clamp(asset.CapturedAtEpoch, 0, int.MaxValue),
            Width = 0,
            Height = 0,
            FileSize = file.Exists ? file.Length : 0,
            IsVideo = asset.IsVideo,
            DurationMs = 0,
            IsFavorite = false,
            Rating = 0,
            Keywords = new List<string>(),
        });
    }

    private Response Playback(Request request)
    {
        if (!TryFind(request, out var asset)) return Fail(400, "缺少 id");
        if (asset is null) return Fail(404, "内容不存在");

        var path = asset.IsVideo ? HostProtocol.VideoPath : HostProtocol.AssetPath;
        return Json(200, new HostPlaybackTicket
        {
            AssetID = asset.Id,
            Url = $"{path}?id={Uri.EscapeDataString(asset.Id)}",
            ContentType = ContentTypeFor(asset.FullPath),
            ExpiresAtEpoch = (int)DateTimeOffset.UtcNow.AddSeconds(300).ToUnixTimeSeconds(),
            SupportsRange = true,
            IsTranscoded = false,
        });
    }

    /// <summary>`/v1/asset` 与 `/v1/video` 共用：按 Range 发文件片段，播放器可以边下边播。</summary>
    private Response Media(Request request)
    {
        if (!TryFind(request, out var asset)) return Fail(400, "缺少 id");
        if (asset is null) return Fail(404, "内容不存在");

        FileInfo file = new(asset.FullPath);
        if (!file.Exists) return Fail(404, "文件不存在");

        var total = file.Length;
        var headers = new Dictionary<string, string> { ["Accept-Ranges"] = "bytes" };
        var (offset, length) = (0L, total);
        var status = 200;
        if (request.Headers.TryGetValue("Range", out var range) && TryParseRange(range, total, out var start, out var end))
        {
            offset = start;
            length = end - start + 1;
            status = 206;
            headers["Content-Range"] = $"bytes {start}-{end}/{total}";
        }

        return new Response(status, ContentTypeFor(asset.FullPath), null, headers,
                            (asset.FullPath, offset, length));
    }

    /// <summary>`bytes=start-end`；只支持单段，格式不对就退回整文件。</summary>
    private static bool TryParseRange(string header, long total, out long start, out long end)
    {
        start = 0;
        end = Math.Max(0, total - 1);
        if (!header.StartsWith("bytes=", StringComparison.OrdinalIgnoreCase)) return false;

        var spec = header["bytes=".Length..].Split(',')[0].Trim();
        var parts = spec.Split('-');
        if (parts.Length != 2) return false;

        if (string.IsNullOrEmpty(parts[0]))
        {
            if (!long.TryParse(parts[1], out var suffix) || suffix <= 0) return false;
            start = Math.Max(0, total - suffix);
            return true;
        }
        if (!long.TryParse(parts[0], out start)) return false;
        if (start >= total) return false;
        if (!string.IsNullOrEmpty(parts[1]) && long.TryParse(parts[1], out var explicitEnd))
        {
            end = Math.Min(explicitEnd, total - 1);
        }
        return end >= start;
    }

    private static string ContentTypeFor(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".jpg" or ".jpeg" => "image/jpeg",
        ".png" => "image/png",
        ".heic" => "image/heic",
        ".webp" => "image/webp",
        ".gif" => "image/gif",
        ".bmp" => "image/bmp",
        ".tif" or ".tiff" => "image/tiff",
        ".mp4" or ".m4v" => "video/mp4",
        ".mov" => "video/quicktime",
        ".mkv" => "video/x-matroska",
        ".webm" => "video/webm",
        ".avi" => "video/x-msvideo",
        _ => "application/octet-stream",
    };

    private bool TryFind(Request request, out HostAssetRecord? asset)
    {
        asset = null;
        if (!request.Query.TryGetValue("id", out var id) || string.IsNullOrEmpty(id)) return false;
        asset = _library.Find(id);
        return true;
    }

    // MARK: - 辅助

    private bool IsAuthorized(Request request)
    {
        if (!request.Headers.TryGetValue("Authorization", out var header)) return false;
        var parts = header.Split(' ', 2);
        if (parts.Length != 2 || !parts[0].Equals("Bearer", StringComparison.OrdinalIgnoreCase)) return false;
        var hash = Hash(parts[1].Trim());
        var device = _devices.FindByTokenHash(hash);
        if (device is null) return false;
        _devices.Touch(device.Id, DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        return true;
    }

    private static string Hash(string token)
        => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(token))).ToLowerInvariant();

    private static Response Json<T>(int status, T value)
        => new(status, "application/json; charset=utf-8", JsonSerializer.SerializeToUtf8Bytes(value));

    private static Response Fail(int status, string message)
        => Json(status, new HostErrorBody(message));

    private static Response Respond(int status, string json)
        => new(status, "application/json; charset=utf-8", Encoding.UTF8.GetBytes(json));

    private static string Reason(int status) => status switch
    {
        200 => "OK",
        206 => "Partial Content",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        429 => "Too Many Requests",
        _ => "Status",
    };

    /// <summary>给客户端抄的地址：取第一块非回环 IPv4，没有就退到 127.0.0.1。</summary>
    public static string LocalAddress()
    {
        foreach (var address in Dns.GetHostAddresses(Dns.GetHostName()))
        {
            if (address.AddressFamily == AddressFamily.InterNetwork && !IPAddress.IsLoopback(address))
            {
                return address.ToString();
            }
        }
        return "127.0.0.1";
    }
}