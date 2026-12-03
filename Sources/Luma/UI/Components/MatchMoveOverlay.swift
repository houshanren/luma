import SwiftUI
import AppKit

/// 一次 match-move 的具体参数：在两个窗口矩形之间做补间。
///
/// 打开：格子 → 查看器画面；关闭：查看器画面 → 格子。
/// 两个矩形都用窗口坐标（左下原点），由 overlay 按容器高度翻转成左上原点。
struct MatchMoveRequest: Identifiable {
    let id = UUID()
    let photoID: UUID
    /// 格子在窗口坐标系里的矩形（左下原点）。
    let fromWindowRect: CGRect
    /// 目标矩形（打开时是查看器画面，关闭时是格子）。
    let toWindowRect: CGRect
    let image: NSImage?
    let fromCornerRadius: CGFloat
    let toCornerRadius: CGFloat
    /// true = 打开（格子长成画面），false = 关闭（画面缩回格子）。
    let opening: Bool

    /// 打开要「一按就到位」：0.16s 和查看器的淡入同一档；
    /// 关闭稍慢一点（0.20s）——回格子是次要收尾，太快会显得跳。
    var duration: TimeInterval { opening ? 0.16 : 0.20 }

    /// 窗口坐标（左下原点）→ 容器坐标（左上原点）。
    func containerRect(_ windowRect: CGRect, in container: CGSize) -> CGRect {
        CGRect(x: windowRect.minX,
               y: container.height - windowRect.maxY,
               width: windowRect.width,
               height: windowRect.height)
    }

    /// 按照片宽高比在一个窗口矩形里 aspect-fit 居中：打开方向没有拿到查看器实测画面时用它兜底。
    static func aspectFitWindowRect(in stage: CGRect, aspect ratio: CGFloat) -> CGRect {
        let aspect = ratio > 0.01 ? ratio : 1
        let fitted: CGSize
        if stage.width / max(stage.height, 1) > aspect {
            fitted = CGSize(width: stage.height * aspect, height: stage.height)
        } else {
            fitted = CGSize(width: stage.width, height: stage.width / aspect)
        }
        return CGRect(x: stage.midX - fitted.width / 2,
                      y: stage.midY - fitted.height / 2,
                      width: fitted.width,
                      height: fitted.height)
    }
}

/// 打开 / 关闭照片时的补间：同一张缩略图在格子与画面之间移动。
///
/// 查看器本身同时在淡入（打开）/ 淡出（关闭），补间结束后由调用方移除，
/// 衔接处看不到跳变。
struct MatchMoveOverlay: View {
    let request: MatchMoveRequest
    let container: CGSize
    /// false = 停在起点，true = 走到终点。
    @State private var expanded = false

    var body: some View {
        let from = request.containerRect(request.fromWindowRect, in: container)
        let to = request.containerRect(request.toWindowRect, in: container)
        let rect = expanded ? to : from
        let radius = expanded ? request.toCornerRadius : request.fromCornerRadius
        Group {
            if let image = request.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.black.opacity(0.25)
            }
        }
        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
        .clipShape(RoundedRectangle(cornerRadius: max(0, radius), style: .continuous))
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
        .onAppear {
            WallDiagnostics.note("matchmove \(request.opening ? "open" : "close")"
                + " from=\(from) to=\(to) container=\(container)")
            withAnimation(.easeOut(duration: request.duration)) { expanded = true }
        }
    }
}