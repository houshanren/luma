using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;

namespace Luma.Windows.App;

/// <summary>
/// 缩略图渲染：用系统的 WIC 解码（JPEG / PNG / HEIC / WebP 都走同一套编解码器），
/// 按请求边长缩放后编码成 JPEG 返回给客户端。
///
/// 主机层只认「路径 → JPEG 字节」这一个委托，换 libvips / ffmpeg 也不用动路由。
/// 服务跑在后台线程，这里同步等待 WinRT 异步调用是安全的（不在 UI 线程上）。
/// </summary>
public static class ThumbnailRenderer
{
    public static byte[]? Render(string path, int pixel)
    {
        try
        {
            var file = StorageFile.GetFileFromPathAsync(path).AsTask().GetAwaiter().GetResult();
            using var source = file.OpenReadAsync().AsTask().GetAwaiter().GetResult();
            var decoder = BitmapDecoder.CreateAsync(source).AsTask().GetAwaiter().GetResult();

            var width = (uint)Math.Max(1, pixel);
            var height = (uint)Math.Max(1, Math.Round(pixel * (double)decoder.PixelHeight / Math.Max(1u, decoder.PixelWidth)));
            var transform = new BitmapTransform
            {
                ScaledWidth = width,
                ScaledHeight = height,
                InterpolationMode = BitmapInterpolationMode.Linear,
            };
            var bitmap = decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8,
                                                       BitmapAlphaMode.Premultiplied,
                                                       transform,
                                                       ExifOrientationMode.RespectExifOrientation,
                                                       ColorManagementMode.DoNotColorManage)
                                 .AsTask().GetAwaiter().GetResult();

            using var output = new InMemoryRandomAccessStream();
            var encoder = BitmapEncoder.CreateAsync(BitmapEncoder.JpegEncoderId, output)
                                      .AsTask().GetAwaiter().GetResult();
            encoder.SetSoftwareBitmap(bitmap);
            encoder.FlushAsync().AsTask().GetAwaiter().GetResult();

            var bytes = new byte[output.Size];
            using var reader = new DataReader(output.GetInputStreamAt(0));
            reader.LoadAsync((uint)output.Size).AsTask().GetAwaiter().GetResult();
            reader.ReadBytes(bytes);
            return bytes;
        }
        catch (Exception)
        {
            // 解不开（损坏、格式不支持）就当作没有缩略图，客户端显示占位块。
            return null;
        }
    }
}