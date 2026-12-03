#if os(iOS)
import SwiftUI

/// 加载占位：和正式内容同样的尺寸与圆角，避免「先空、后跳」。
/// 一道很淡的高光从左扫到右，安静地表示正在拾取。
struct PhoneSkeleton: View {
    var corner: CGFloat = 10
    @Environment(\.phoneTheme) private var theme
    @State private var sweep: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(theme.surface3)
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(colors: [.clear,
                                            theme.isDark ? .white.opacity(0.10) : .white.opacity(0.85),
                                            .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: proxy.size.width * 0.55)
                        .offset(x: sweep * proxy.size.width * 1.7)
                }
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            }
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                    sweep = 1
                }
            }
    }
}

/// 大块区域的加载提示：拾光的光圈 + 一句安稳的话。
/// 用它代替转圈，加载时也像在「拾光」，而不是报错。
struct PhoneLoadingHint: View {
    var title = "正在拾光…"
    var subtitle: String?
    @Environment(\.phoneTheme) private var theme
    @State private var breathe = false

    var body: some View {
        VStack(spacing: 12) {
            LumaMark(size: 34)
                .scaleEffect(breathe ? 1.06 : 0.94)
                .opacity(breathe ? 1 : 0.72)
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                        breathe = true
                    }
                }
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text2)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }
}

/// 海报墙骨架：3 列，和正式卡片一样是 2:3 竖版 + 两行标题。
struct PhonePosterSkeletonGrid: View {
    var rows = 3
    var columns = 3
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns),
                  spacing: 14) {
            ForEach(0..<(rows * columns), id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    PhoneSkeleton(corner: 10)
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    PhoneSkeleton(corner: 4)
                        .frame(height: 10)
                        .padding(.trailing, 14)
                    PhoneSkeleton(corner: 4)
                        .frame(height: 8)
                        .frame(width: 46, alignment: .leading)
                }
            }
        }
    }
}

/// 横向导轨骨架：标题 + 一排竖版卡片。
struct PhoneRailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhoneSkeleton(corner: 4)
                .frame(width: 96, height: 12)
                .padding(.horizontal, PhoneSpacing.page)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { _ in
                        PhoneSkeleton(corner: 11)
                            .frame(width: 112, height: 168)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .disabled(true)
        }
    }
}

/// 详情页骨架：头图 + 简介 + 选集，尺寸和真实内容对齐，
/// 刷新时不会出现「上半有、下半没有」的断裂感。
struct PhoneDetailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                PhoneSkeleton(corner: 9)
                    .frame(width: 108, height: 162)
                VStack(alignment: .leading, spacing: 9) {
                    PhoneSkeleton(corner: 4).frame(height: 16).padding(.trailing, 60)
                    PhoneSkeleton(corner: 4).frame(width: 120, height: 10)
                    PhoneSkeleton(corner: 4).frame(height: 10)
                    PhoneSkeleton(corner: 4).frame(height: 10).padding(.trailing, 30)
                    PhoneSkeleton(corner: 4).frame(width: 150, height: 10)
                    Spacer(minLength: 0)
                    PhoneSkeleton(corner: 17).frame(width: 108, height: 34)
                }
                .frame(height: 162)
            }
            PhoneDetailSectionsSkeleton()
        }
    }
}

/// 头图先按列表里的数据渲染，详情正文还没回来时只占位下半部分。
struct PhoneDetailSectionsSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            PhoneSkeleton(corner: 4).frame(width: 80, height: 12)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                      spacing: 8) {
                ForEach(0..<10, id: \.self) { _ in
                    PhoneSkeleton(corner: 8).frame(height: 32)
                }
            }
        }
    }
}
#endif