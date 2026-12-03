using System.Security.Cryptography;
using System.Text;
using Luma.Contract;

namespace Luma.Windows.Core.Host;

/// <summary>图库里的一条内容。Id 由完整路径派生，重扫后保持稳定。</summary>
public sealed record HostAssetRecord(string Id, string Name, string FullPath, long CapturedAtEpoch, bool IsVideo)
{
    public HostAssetSummary ToSummary() => new()
    {
        Id = Id,
        Name = Name,
        CapturedAtEpoch = (int)Math.Clamp(CapturedAtEpoch, 0, int.MaxValue),
        Width = 0,
        Height = 0,
        IsVideo = IsVideo,
        DurationMs = 0,
        IsFavorite = false,
    };
}

/// <summary>
/// 文件夹图库：递归扫描一个目录，按扩展名判定照片 / 视频。
///
/// Windows 主机首版只做「看得见、拉得出」：不解析 EXIF、不写元数据、不做去重。
/// 这些是后续索引层的活，接口形状（Id + 摘要 + 分页）已经按最终版留好。
/// </summary>
public sealed class LocalLibrary
{
    private static readonly HashSet<string> ImageExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".jpg", ".jpeg", ".png", ".heic", ".webp", ".gif", ".bmp", ".tif", ".tiff",
    };

    private static readonly HashSet<string> VideoExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mp4", ".mov", ".m4v", ".mkv", ".avi", ".webm",
    };

    private readonly object _lock = new();
    private List<HostAssetRecord> _items = new();

    public string? Folder { get; private set; }

    public int Count
    {
        get { lock (_lock) return _items.Count; }
    }

    /// <summary>视频条数：`/v1/info` 与客户端「照片 / 视频」分组都用它。</summary>
    public int VideoCount
    {
        get { lock (_lock) return _items.Count(item => item.IsVideo); }
    }

    /// <summary>换一个目录并重扫；目录不存在时清空。</summary>
    public void SetFolder(string? folder)
    {
        Folder = string.IsNullOrWhiteSpace(folder) ? null : folder;
        Rescan();
    }

    /// <summary>重扫当前目录。文件按修改时间倒序，新的在前。</summary>
    public void Rescan()
    {
        var items = new List<HostAssetRecord>();
        if (Folder is { Length: > 0 } folder && Directory.Exists(folder))
        {
            var options = new EnumerationOptions
            {
                RecurseSubdirectories = true,
                IgnoreInaccessible = true,
                AttributesToSkip = FileAttributes.Hidden | FileAttributes.System,
            };
            foreach (var path in Directory.EnumerateFiles(folder, "*", options))
            {
                var extension = Path.GetExtension(path);
                var isVideo = VideoExtensions.Contains(extension);
                if (!isVideo && !ImageExtensions.Contains(extension)) continue;

                DateTime modified;
                try { modified = File.GetLastWriteTimeUtc(path); }
                catch (IOException) { continue; }

                items.Add(new HostAssetRecord(IdFor(path),
                                              Path.GetFileName(path),
                                              path,
                                              new DateTimeOffset(modified).ToUnixTimeSeconds(),
                                              isVideo));
            }
        }

        items.Sort((left, right) => right.CapturedAtEpoch.CompareTo(left.CapturedAtEpoch));
        lock (_lock) _items = items;
    }

    /// <summary>分页读取；offset 越界返回空页但保留总数。</summary>
    public (IReadOnlyList<HostAssetSummary> Items, int Total) Page(int offset, int limit)
    {
        List<HostAssetRecord> snapshot;
        lock (_lock) snapshot = _items;

        if (offset >= snapshot.Count) return (Array.Empty<HostAssetSummary>(), snapshot.Count);
        var end = Math.Min(snapshot.Count, offset + limit);
        var page = new List<HostAssetSummary>(end - offset);
        for (var index = offset; index < end; index++)
        {
            page.Add(snapshot[index].ToSummary());
        }
        return (page, snapshot.Count);
    }

    public HostAssetRecord? Find(string id)
    {
        lock (_lock) return _items.FirstOrDefault(item => item.Id == id);
    }

    /// <summary>取前 N 条带完整路径的记录：本机预览（不是 `/v1` 的摘要）用。</summary>
    public IReadOnlyList<HostAssetRecord> Snapshot(int limit)
    {
        lock (_lock) return _items.Take(Math.Max(0, limit)).ToList();
    }

    /// <summary>路径哈希：同一文件反复扫描得到同一个 Id，客户端缓存才不会失效。</summary>
    public static string IdFor(string fullPath)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(fullPath));
        return Convert.ToHexString(hash)[..32].ToLowerInvariant();
    }
}