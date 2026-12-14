import SwiftUI
import LumaCore
import LumaContentCore

/// 五种形态共用的页面状态：加载 / 空态 / 失败。
/// 图库、网络云盘、网络影院、网络资源、网络电视都走这一套版式与按钮，不再各写一遍。

// MARK: - 空态

/// 空态上的一个动作：主行动用 `filled`，次要行动保持玻璃胶囊。
struct LumaEmptyAction: Identifiable {
    let id = UUID()
    var title: String
    var symbol: String?
    var tint: Color = .accentColor
    var filled: Bool = false
    /// 回车键触发的默认动作（例如「开始体检」）。
    var isDefaultAction: Bool = false
    var handler: () -> Void
}

/// 统一空态：图标 + 标题 + 说明 + 动作。
/// - `.plain`：直接铺在页面里（影院 / 电视 / 资源）。
/// - `.card`：包一层玻璃卡（云盘总览 / 影院聚合页）。
struct LumaEmptyState: View {
    enum Style {
        case plain
        case card
    }

    @Environment(\.colorScheme) private var scheme

    let symbol: String
    let title: String
    var message: String = ""
    var style: Style = .plain
    var actions: [LumaEmptyAction] = []

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 74, height: 74)
                Image(systemName: symbol)
                    .font(.system(size: 29, weight: .light))
                    .foregroundStyle(Color.accentColor)
            }
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(actions) { action in
                        Button(action: action.handler) {
                            HStack(spacing: 6) {
                                if let symbol = action.symbol {
                                    Image(systemName: symbol)
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                Text(action.title)
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(action.filled ? LumaInk.onTint(action.tint) : action.tint)
                            .lumaPill(
                                fill: action.filled
                                    ? AnyShapeStyle(action.tint)
                                    : AnyShapeStyle(.ultraThinMaterial),
                                stroke: action.filled
                                    ? AnyShapeStyle(Color.clear)
                                    : AnyShapeStyle(LumaInk.tintHairline(action.tint, scheme: scheme)),
                                lineWidth: LumaControlMetrics.border,
                                horizontalPadding: 16,
                                verticalPadding: 8
                            )
                        }
                        .buttonStyle(.plain)
                        .modifier(LumaEmptyActionShortcut(isDefault: action.isDefaultAction))
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(LumaEmptyStateContainer(style: style))
    }
}

private struct LumaEmptyStateContainer: ViewModifier {
    let style: LumaEmptyState.Style

    func body(content: Content) -> some View {
        switch style {
        case .plain:
            content.padding(.vertical, 40)
        case .card:
            content
                .padding(.vertical, 52)
                .padding(.horizontal, 24)
                .lumaGlassCard(cornerRadius: 22)
        }
    }
}

/// 给空态的主动作挂回车快捷键（`keyboardShortcut` 只能挂在按钮上，无法带进 `LumaEmptyAction`）。
private struct LumaEmptyActionShortcut: ViewModifier {
    let isDefault: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isDefault {
            content.keyboardShortcut(.defaultAction)
        } else {
            content
        }
    }
}

// MARK: - 加载

/// 统一加载态：转环 + 一句进度说明。
struct LumaLoadingState: View {
    var message: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 列表加载阶段

/// 列表页统一的加载阶段：请求中 / 空页自动重试中 / 真空 / 失败。
///
/// 以前站点限流回一个「正常但空」的页面时，会直接落成空态，看起来像真的没内容。
/// 现在空结果先进 `retrying`，界面上一直是「正在加载 / 正在重试」，
/// 两次重试仍空才显示空态。
enum LumaListPhase: Equatable {
    case loading
    case retrying(attempt: Int, total: Int)
    case empty
    case failed(String)

    var isLoading: Bool {
        switch self {
        case .loading, .retrying: return true
        case .empty, .failed: return false
        }
    }

    var note: String? {
        switch self {
        case .loading:
            return "正在加载…"
        case .retrying(let attempt, let total):
            return "站点响应慢，正在重试（\(attempt)/\(total)）…"
        case .empty, .failed:
            return nil
        }
    }
}

/// 统一「加载中 / 重试中」：骨架 + 一行进度说明。
/// 骨架由各页传入（海报墙、列表行都行），文案与节奏统一在这里，不再各页各写一句。
struct LumaListLoadingState<Skeleton: View>: View {
    let phase: LumaListPhase
    @ViewBuilder var skeleton: () -> Skeleton

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = phase.note {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 2)
            }
            skeleton()
        }
    }
}

// MARK: - 骨架

/// 占位流光：加载中不显示一块死灰，而是缓慢扫过一道高光。
struct LumaShimmer: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Color(nsColor: .quaternaryLabelColor).opacity(0.18),
                                        Color(nsColor: .quaternaryLabelColor).opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(colors: [.clear, .white.opacity(0.16), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: max(40, proxy.size.width * 0.5))
                    .offset(x: phase * proxy.size.width)
            }
            .clipped()
        }
        .onAppear {
            withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) {
                phase = 1.6
            }
        }
    }
}

/// 统一骨架网格：影院海报墙、资源海报墙、云盘聚合网格共用。
/// `aspectRatio` 有值时按封面比例铺卡，否则用固定卡高。
struct LumaSkeletonGrid: View {
    var columns: [GridItem]
    var count: Int = 12
    var cardHeight: CGFloat = 210
    var aspectRatio: CGFloat?
    var footerLines: Int = 2
    var spacing: CGFloat = 16

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    card
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    if footerLines > 0 {
                        LumaShimmer()
                            .frame(height: 10)
                            .clipShape(Capsule())
                    }
                    if footerLines > 1 {
                        LumaShimmer()
                            .frame(width: 64, height: 8)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .opacity(0.7)
    }

    @ViewBuilder
    private var card: some View {
        if let aspectRatio {
            LumaShimmer()
                .aspectRatio(aspectRatio, contentMode: .fit)
        } else {
            LumaShimmer()
                .frame(height: cardHeight)
        }
    }
}

// MARK: - 失败

/// 统一失败态：把 `SourceErrorView` 放进页面居中的位置，保持与空态同一套节奏。
struct LumaFailureState: View {
    let error: SourceError
    var onAction: (RecoveryAction) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.orange)
            SourceErrorView(error: error, onAction: onAction)
                .frame(maxWidth: 520)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
