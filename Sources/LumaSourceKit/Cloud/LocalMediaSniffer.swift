import Foundation
import UniformTypeIdentifiers
import LumaDomain

/// 一次文件头识别结果：只描述「看起来是什么」，不解释内容。
package struct LocalMediaSniff {
    package let mimeType: String
    package let fileExtension: String
}

/// 按文件头识别本机媒体。
///
/// 微信 4.x 的聊天图片 / 视频统一以 `.dat` 落盘，扩展名和 MIME 都不可信：
/// 抽样本机 78,103 个 `.dat`，其中 7.2% 其实是未加密的 JPEG / PNG（微信自己
/// 也存了明文），剩下 92.8% 是 `07 08 56 32 08 07` 开头的加密文件。
/// 这里只认图片 / 视频魔数，识别不到就返回 nil，绝不尝试解密。
package enum LocalMediaSniffer {

    /// 只有扩展名无法判定媒体时才读文件头，避免给普通文件夹增加无谓 IO。
    package static func shouldSniff(name: String, contentType: String?) -> Bool {
        if let contentType {
            let lower = contentType.lowercased()
            if lower.hasPrefix("image/") || lower.hasPrefix("video/") { return false }
        }
        let ext = (name as NSString).pathExtension.lowercased()
        return ext == "dat" || ext.isEmpty
    }

    /// 读取文件前 16 字节做魔数匹配。
    package static func detect(fullPath: String) -> LocalMediaSniff? {
        guard let handle = FileHandle(forReadingAtPath: fullPath) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16), data.count >= 8 else { return nil }
        return detect(data: data)
    }

    package static func detect(data: Data) -> LocalMediaSniff? {
        let bytes = [UInt8](data.prefix(16))
        guard bytes.count >= 8 else { return nil }

        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return LocalMediaSniff(mimeType: "image/jpeg", fileExtension: "jpg")
        }
        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return LocalMediaSniff(mimeType: "image/png", fileExtension: "png")
        }
        if bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
            return LocalMediaSniff(mimeType: "image/gif", fileExtension: "gif")
        }
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return LocalMediaSniff(mimeType: "image/webp", fileExtension: "webp")
        }
        if bytes[0] == 0x42, bytes[1] == 0x4D {
            return LocalMediaSniff(mimeType: "image/bmp", fileExtension: "bmp")
        }
        // ISO BMFF：第 4~8 字节是 "ftyp"，第 8~12 字节是 major brand。
        if bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(decoding: bytes[8..<12], as: UTF8.self)
            switch brand {
            case "heic", "heix", "hevc", "hevx", "heim", "heis", "mif1", "msf1":
                return LocalMediaSniff(mimeType: "image/heic", fileExtension: "heic")
            case "avif", "avis":
                return LocalMediaSniff(mimeType: "image/avif", fileExtension: "avif")
            case "qt  ":
                return LocalMediaSniff(mimeType: "video/quicktime", fileExtension: "mov")
            default:
                return LocalMediaSniff(mimeType: "video/mp4", fileExtension: "mp4")
            }
        }
        return nil
    }
}
