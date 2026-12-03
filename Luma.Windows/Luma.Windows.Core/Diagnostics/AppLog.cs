namespace Luma.Windows.Core.Diagnostics;

/// <summary>
/// 客户端最小日志：只写「用户点了什么 / 请求成败 / 异常」这类排障必需的信息。
/// 不记录技能码、源地址、信封与密钥——这些不能落盘。
/// </summary>
public static class AppLog
{
    public static string FilePath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Luma",
        "app.log");

    public static void Write(string message)
    {
        try
        {
            var directory = Path.GetDirectoryName(FilePath)!;
            Directory.CreateDirectory(directory);
            File.AppendAllText(FilePath, $"{DateTimeOffset.Now:yyyy-MM-dd HH:mm:ss.fff} {message}{Environment.NewLine}");
        }
        catch (IOException)
        {
            // 日志写不进去不能影响主流程。
        }
    }

    public static void Write(string message, Exception error)
        => Write($"{message} · {error.GetType().Name}: {error.Message}");
}