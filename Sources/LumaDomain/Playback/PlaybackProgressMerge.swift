import Foundation

/// 续播进度的合并规则（纯函数，Mac 与客户端共用）。
///
/// 同一部片可能在两端各自留下一条进度（Mac 存 SQLite，客户端存 `progress.json`）。
/// 两边合到一起时只保留一份，规则是「`updatedAt` 更新的那一份胜出」；
/// 时间戳相同时保留位置更靠前的一份，免得两台设备时钟相同的情况下把进度回退。
///
/// 「这条进度算不算数」（续播阈值 / 看完 / 换集）不在这里，见 `PlaybackProgressPolicy`。
public enum PlaybackProgressMerge {
    public enum Preference: Equatable {
        case first
        case second
    }

    /// 两份进度该留哪一份。时间戳相同时按位置取更靠前的；位置也相同就留第一份，保证结果稳定。
    public static func preferred(firstUpdatedAt: Date,
                                 firstPosition: Double,
                                 secondUpdatedAt: Date,
                                 secondPosition: Double) -> Preference {
        if firstUpdatedAt != secondUpdatedAt {
            return firstUpdatedAt > secondUpdatedAt ? .first : .second
        }
        return secondPosition > firstPosition ? .second : .first
    }
}

extension CinemaProgressRecord {
    /// 合并同一部片的影院进度。
    package func merged(with other: CinemaProgressRecord) -> CinemaProgressRecord {
        switch PlaybackProgressMerge.preferred(firstUpdatedAt: updatedAt,
                                               firstPosition: position,
                                               secondUpdatedAt: other.updatedAt,
                                               secondPosition: other.position) {
        case .first: return self
        case .second: return other
        }
    }
}

extension CatalogProgress {
    /// 合并同一部片的网络资源进度。
    package func merged(with other: CatalogProgress) -> CatalogProgress {
        switch PlaybackProgressMerge.preferred(firstUpdatedAt: updatedAt,
                                               firstPosition: seconds,
                                               secondUpdatedAt: other.updatedAt,
                                               secondPosition: other.seconds) {
        case .first: return self
        case .second: return other
        }
    }
}