using System.Text.Json;
using Luma.Contract;
using Luma.Windows.Core.Host;
using Luma.Windows.Core.Network;

namespace Luma.Windows.App;

/// <summary>主机设置：图库目录、端口、是否随启动开启。</summary>
public sealed class HostSettings
{
    public string? Folder { get; set; }
    public int Port { get; set; } = HostServer.DefaultPort;
    public bool Enabled { get; set; }
}

/// <summary>
/// Windows 主机的进程内装配：文件夹图库 + 设备表 + `/v1` 服务。
///
/// 界面只跟这个类打交道；协议、鉴权、分页都在 `Luma.Windows.Core.Host` 里，
/// 后续补索引 / 转码时只换 `LocalLibrary` 与缩略图实现，路由不用动。
/// </summary>
public sealed class HostRuntime
{
    public static HostRuntime Shared { get; } = new();

    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Luma", "host.json");

    private readonly HostDeviceStore _devices = new();
    private HostServer? _server;
    private HostSettings _settings = new();
    private long _startedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    public LocalLibrary Library { get; } = new();

    public HostSettings Settings => _settings;

    public bool IsRunning => _server?.IsRunning == true;

    public int Port => _server?.Port ?? 0;

    public string? Address => IsRunning ? _server!.Address : null;

    public string? PairingCode => _server?.CurrentPairingCode()?.Code;

    public DateTime? PairingExpiresAt => _server?.CurrentPairingCode()?.ExpiresAt;

    public IReadOnlyList<HostPairedDevice> Devices => _server?.Devices ?? _devices.Devices;

    public string HostID => _devices.HostID;

    /// <summary>启动时调用：读设置、恢复目录，开关打开就把服务拉起来。</summary>
    public void Restore()
    {
        _settings = LoadSettings();
        Library.SetFolder(_settings.Folder);
        if (_settings.Enabled) Start();
    }

    public void SetEnabled(bool enabled)
    {
        _settings.Enabled = enabled;
        SaveSettings();
        if (enabled) Start();
        else Stop();
    }

    public void SetFolder(string? folder)
    {
        Library.SetFolder(folder);
        _settings.Folder = string.IsNullOrWhiteSpace(folder) ? null : folder;
        SaveSettings();
    }

    public void RefreshLibrary() => Library.Rescan();

    public void Start()
    {
        if (IsRunning) return;
        var server = new HostServer(Library,
                                    _devices,
                                    BuildInfo,
                                    ThumbnailRenderer.Render,
                                    () => Environment.MachineName);
        try
        {
            server.Start(_settings.Port > 0 ? _settings.Port : HostServer.DefaultPort);
            _server = server;
            _startedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            if (_settings.Port != server.Port)
            {
                _settings.Port = server.Port;
                SaveSettings();
            }
        }
        catch (Exception error)
        {
            server.Dispose();
            _server = null;
            throw new InvalidOperationException($"端口 {_settings.Port} 启动失败：{error.Message}", error);
        }
    }

    public void Stop()
    {
        _server?.Dispose();
        _server = null;
    }

    public (string Code, DateTime ExpiresAt)? MakePairingCode() => _server?.MakePairingCode();

    public void Revoke(string deviceId) => _server?.Revoke(deviceId);

    // MARK: - 快照

    private HostInfoResponse BuildInfo()
    {
        var folderName = string.IsNullOrWhiteSpace(_settings.Folder)
            ? "未选择图库"
            : new DirectoryInfo(_settings.Folder).Name;
        return new HostInfoResponse
        {
            ProtocolVersion = HostProtocol.SupportedVersion,
            HostName = Environment.MachineName,
            Platform = "windows",
            AppVersion = typeof(HostRuntime).Assembly.GetName().Version?.ToString(3) ?? "0.1.0",
            LibraryName = string.IsNullOrWhiteSpace(folderName) ? "未选择图库" : folderName,
            AssetCount = Library.Count,
            VideoCount = Library.VideoCount,
            CatalogSourceCount = 0,
            TelevisionPlaylistCount = 0,
            Features = new HostFeatureFlags
            {
                Library = true,
                Cinema = false,
                Catalog = false,
                Television = false,
                Cloud = false,
            },
            StartedAtEpoch = (int)Math.Clamp(_startedAt, 0, int.MaxValue),
        };
    }

    // MARK: - 设置落盘

    private static HostSettings LoadSettings()
    {
        try
        {
            if (!File.Exists(SettingsPath)) return new HostSettings();
            return JsonSerializer.Deserialize<HostSettings>(File.ReadAllText(SettingsPath)) ?? new HostSettings();
        }
        catch (Exception error) when (error is IOException or JsonException)
        {
            return new HostSettings();
        }
    }

    private void SaveSettings()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(SettingsPath)!);
            File.WriteAllText(SettingsPath, JsonSerializer.Serialize(_settings, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (IOException)
        {
            // 设置记不住不影响本次运行。
        }
    }
}