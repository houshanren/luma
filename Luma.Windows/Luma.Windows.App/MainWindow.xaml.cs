using System.ComponentModel;
using Luma.Windows.Core.Diagnostics;
using Luma.Windows.Core.Host;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.Storage.Streams;
using Windows.System;
using WinRT.Interop;

namespace Luma.Windows.App;

/// <summary>本机图库预览的一格：缩略图异步补齐，点击看大图或交给系统播放器。</summary>
public sealed class LocalTile : INotifyPropertyChanged
{
    private ImageSource? _thumbnail;

    public LocalTile(HostAssetRecord record)
    {
        Id = record.Id;
        Path = record.FullPath;
        IsVideo = record.IsVideo;
        Caption = record.Name;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public string Id { get; }
    public string Path { get; }
    public bool IsVideo { get; }
    public string Caption { get; }

    public ImageSource? Thumbnail
    {
        get => _thumbnail;
        set
        {
            _thumbnail = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Thumbnail)));
        }
    }

    /// <summary>把 JPEG 字节变成可绑定的图；失败返回 null，格子留底色。</summary>
    public static async Task<ImageSource?> DecodeAsync(byte[] bytes)
    {
        if (bytes.Length == 0) return null;
        try
        {
            using var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream))
            {
                writer.WriteBytes(bytes);
                await writer.StoreAsync();
                await writer.FlushAsync();
                writer.DetachStream();
            }
            stream.Seek(0);
            var bitmap = new BitmapImage();
            await bitmap.SetSourceAsync(stream);
            return bitmap;
        }
        catch (Exception)
        {
            return null;
        }
    }
}

/// <summary>设备列表的一行：只放展示需要的字段，撤销按钮用 Id 回传。</summary>
public sealed class DeviceRow
{
    public DeviceRow(HostPairedDevice device)
    {
        Id = device.Id;
        Name = device.Name;
        var kind = device.Kind switch
        {
            Luma.Contract.HostDeviceKind.Mac => "Mac",
            Luma.Contract.HostDeviceKind.Iphone => "iPhone",
            Luma.Contract.HostDeviceKind.Ipad => "iPad",
            Luma.Contract.HostDeviceKind.AndroidPhone => "Android 手机",
            Luma.Contract.HostDeviceKind.AndroidTV => "Android TV",
            _ => "Windows",
        };
        Detail = $"{kind} · 最近在线 {Relative(device.LastSeenEpoch)}";
    }

    public string Id { get; }
    public string Name { get; }
    public string Detail { get; }

    private static string Relative(long epoch)
    {
        var seconds = Math.Max(0, DateTimeOffset.UtcNow.ToUnixTimeSeconds() - epoch);
        if (seconds < 60) return "刚刚";
        if (seconds < 3600) return $"{seconds / 60} 分钟前";
        if (seconds < 86_400) return $"{seconds / 3600} 小时前";
        return $"{seconds / 86_400} 天前";
    }
}

/// <summary>
/// Windows 主机控制台：开关服务、选图库目录、生成配对码、看已配对设备。
///
/// 这里没有任何「连接别的 Mac」的入口——Windows 只做主机，客户端是 iPhone / iPad /
/// Android / Mac。界面数据全部来自 <see cref="HostRuntime"/>。
/// </summary>
public sealed partial class MainWindow : Window
{
    private readonly HostRuntime _runtime = HostRuntime.Shared;
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(1) };
    private int _ticks;

    public MainWindow()
    {
        InitializeComponent();
        _runtime.Restore();

        HostToggle.IsOn = _runtime.IsRunning;
        RenderState();
        RefreshDevices();
        _ = RefreshLocalGridAsync();

        _timer.Tick += OnTick;
        _timer.Start();
        AppLog.Write("窗口已创建 · 主机模式");
    }

    // MARK: - 主机服务

    private void OnHostToggled(object sender, RoutedEventArgs e)
    {
        try
        {
            _runtime.SetEnabled(HostToggle.IsOn);
            RenderState();
            AppLog.Write($"主机服务 · {(_runtime.IsRunning ? "已开启" : "已关闭")}");
        }
        catch (Exception error)
        {
            HostToggle.IsOn = _runtime.IsRunning;
            RenderState();
            ShowStatus(InfoBarSeverity.Error, "启动失败", error.Message);
            AppLog.Write("主机启动失败", error);
        }
    }

    private void RenderState()
    {
        if (_runtime.IsRunning)
        {
            HostStatusText.Text = $"已开启 · 端口 {_runtime.Port} · 图库 {_runtime.Library.Count} 项";
            HostAddressText.Text = _runtime.Address ?? string.Empty;
        }
        else
        {
            HostStatusText.Text = "未开启。开启后本机在局域网内提供 /v1 服务。";
            HostAddressText.Text = string.Empty;
        }

        LibraryPathText.Text = string.IsNullOrWhiteSpace(_runtime.Library.Folder)
            ? "还没有选择图库目录。"
            : $"{_runtime.Library.Folder}\n{_runtime.Library.Count} 项 · 视频 {_runtime.Library.VideoCount} 个";
        MakeCodeButton.IsEnabled = _runtime.IsRunning;
    }

    // MARK: - 图库

    private async void OnPickFolderClick(object sender, RoutedEventArgs e)
    {
        var picker = new FolderPicker();
        picker.FileTypeFilter.Add("*");
        InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));

        var folder = await picker.PickSingleFolderAsync();
        if (folder is null) return;

        _runtime.SetFolder(folder.Path);
        RenderState();
        _ = RefreshLocalGridAsync();
        AppLog.Write($"图库目录 · {folder.Path} · {_runtime.Library.Count} 项");
    }

    private void OnRescanClick(object sender, RoutedEventArgs e)
    {
        _runtime.RefreshLibrary();
        RenderState();
        _ = RefreshLocalGridAsync();
        AppLog.Write($"重新扫描 · {_runtime.Library.Count} 项");
    }

    // MARK: - 本机预览

    /// <summary>本机网格：默认只铺前 120 条，避免大目录一次解码太多。</summary>
    private async Task RefreshLocalGridAsync()
    {
        var tiles = _runtime.Library.Snapshot(120).Select(record => new LocalTile(record)).ToList();
        LocalGrid.ItemsSource = tiles;

        foreach (var tile in tiles)
        {
            var bytes = await Task.Run(() => ThumbnailRenderer.Render(tile.Path, 240));
            if (bytes is null) continue;
            tile.Thumbnail = await LocalTile.DecodeAsync(bytes).ConfigureAwait(true);
        }
    }

    private async void OnLocalItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not LocalTile tile) return;
        try
        {
            var file = await StorageFile.GetFileFromPathAsync(tile.Path);
            if (tile.IsVideo)
            {
                // 视频交给系统播放器：首版不做内嵌播放，避免自己维护解码器。
                await Launcher.LaunchFileAsync(file);
                return;
            }

            var bytes = await Task.Run(() => ThumbnailRenderer.Render(tile.Path, 1600));
            var image = bytes is null ? null : await LocalTile.DecodeAsync(bytes);
            var dialog = new ContentDialog
            {
                Title = tile.Caption,
                CloseButtonText = "关闭",
                XamlRoot = Content.XamlRoot,
                Content = image is null
                    ? new TextBlock { Text = "这张图暂时无法预览。" }
                    : new Image { Source = image, Stretch = Stretch.Uniform, MaxHeight = 640 },
            };
            await dialog.ShowAsync();
        }
        catch (Exception error)
        {
            ShowStatus(InfoBarSeverity.Error, "打开失败", error.Message);
            AppLog.Write("本机预览失败", error);
        }
    }

    // MARK: - 配对

    private void OnMakeCodeClick(object sender, RoutedEventArgs e)
    {
        if (_runtime.MakePairingCode() is not { } pairing)
        {
            ShowStatus(InfoBarSeverity.Warning, "服务未开启", "先打开「开启多端访问」，再生成配对码。");
            return;
        }
        PairingCodeText.Text = $"配对码 {pairing.Code}";
        MakeCodeButton.Content = "换一个配对码";
        AppLog.Write("生成配对码");
    }

    private void OnRevokeClick(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string id } || string.IsNullOrEmpty(id)) return;
        _runtime.Revoke(id);
        RefreshDevices();
    }

    private void RefreshDevices()
    {
        var rows = _runtime.Devices.Select(device => new DeviceRow(device)).ToList();
        DeviceList.ItemsSource = rows;
        EmptyDevicesText.Visibility = rows.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    // MARK: - 定时刷新

    private void OnTick(object? sender, object e)
    {
        // 每秒更新配对码倒计时；每 5 秒对账一次设备表（客户端配对后无需手动刷新）。
        if (_runtime.PairingExpiresAt is { } expiresAt)
        {
            var remaining = (int)Math.Max(0, (expiresAt - DateTime.UtcNow).TotalSeconds);
            PairingCodeText.Text = remaining > 0
                ? $"配对码 {_runtime.PairingCode} · 还剩 {remaining} 秒"
                : "配对码已过期，请重新生成";
        }
        else
        {
            PairingCodeText.Text = string.Empty;
            MakeCodeButton.Content = "生成配对码";
        }

        if (++_ticks % 5 == 0) RefreshDevices();
    }

    // MARK: - 状态

    private void ShowStatus(InfoBarSeverity severity, string title, string message)
    {
        StatusBar.Severity = severity;
        StatusBar.Title = title;
        StatusBar.Message = message;
        StatusBar.IsOpen = true;
    }
}