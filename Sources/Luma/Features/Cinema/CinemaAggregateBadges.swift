import SwiftUI

/// 聚合影院的来源徽章：告诉用户这张卡来自哪个网盘。
/// 只在「全部存储」下出现；锁定某个来源或本地影院时不显示，聚合前后的界面差异因此最小。
struct CinemaSourceBadge: View {
    let mountID: UUID?
    var fontSize: CGFloat = 8.5

    @Environment(LibraryStore.self) private var store

    var body: some View {
        if store.cinemaActiveScope.isAggregate,
           let mountID,
           let name = store.cloudMounts.first(where: { $0.id == mountID })?.name {
            HStack(spacing: 3) {
                Image(systemName: "externaldrive.fill")
                    .font(.system(size: fontSize - 1, weight: .semibold))
                Text(name)
                    .font(.system(size: fontSize, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.35), in: Capsule())
            // 不参与卡片尺寸推导：窄卡时自行压缩并省略，避免把网格撑歪。
            .frame(maxWidth: 88, alignment: .leading)
        }
    }
}

extension CinemaSeries {
    /// 这部剧的卡片来源：取第一集的所属网盘。
    var sourceMountID: UUID? {
        episodes.first?.file.cloudMountID
    }
}

extension CinemaLibraryView {
    /// 聚合影院的来源盘名：锁定单盘或本地影院时返回 nil，列表行副标题据此加前缀。
    func aggregateSourceName(_ mountID: UUID?) -> String? {
        guard scope.isAggregate, let mountID else { return nil }
        return store.cloudMounts.first { $0.id == mountID }?.name
    }
}