import Foundation

/// 频道画质档位：同名频道跨源并线时用来决定哪条线路当「正片」。
///
/// Mac 与移动端以前各写一套：Mac 返回 2160 / 1080 / 1000 / 720…，
/// 移动端返回 4 / 3 / 2 / 1 / 0。同一个频道在两端被判成不同档位，
/// 顶层线路于是可能挑了不同的那一条；现在只保留这一份。
package enum TVChannelQuality {
    /// 优先用解析出的画质数字（1080p / 4K），没有就按台名里的高清标记估一档。
    /// 只用于同名频道之间挑源，不参与播放参数判断。
    package static func rank(_ channel: TVChannel) -> Int {
        if let label = channel.qualityLabel,
           let value = Int(label.lowercased().replacingOccurrences(of: "p", with: "")),
           value > 0 {
            return value
        }
        let name = channel.name.lowercased()
        if name.contains("4k") || name.contains("uhd") { return 2160 }
        if name.contains("1080") || name.contains("fhd") { return 1080 }
        if name.contains("高清") || name.contains("hd") { return 1000 }
        if name.contains("720") { return 720 }
        if name.contains("576") { return 576 }
        if name.contains("sd") { return 480 }
        return 0
    }
}