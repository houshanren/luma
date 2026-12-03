#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 我的 › 缓存与清理：一眼看到几类缓存各占多少，能单独清、也能一键清空。
/// 缓存目录在 `Caches/LumaMobile`，清理不影响主机原片与已接入的源。
struct PhoneCachePage: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileCacheStore.shared

    @AppStorage(SettingsKeys.mobileCacheAutoTrim) private var autoTrim = true
    @AppStorage(SettingsKeys.mobileWiFiOnly) private var wifiOnly = true

    @State private var confirmClearAll = false
    @State private var clearing: MobileCacheKind?
    @State private var clearingAll = false

    private var kinds: [MobileCacheKind] { MobileCacheKind.allCases }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("缩略图、影视封面与目录都会在本机留一份；清理只删缓存，不动主机原片。")
                    .font(PhoneFont.caption)
                    .foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 10)
                hero
                sectionLabel("分类清理")
                VStack(spacing: 0) {
                    ForEach(kinds) { kind in
                        cacheRow(kind)
                    }
                }
                .padding(.horizontal, 12)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5))
                .padding(.top, 2)

                sectionLabel("自动化")
                PhoneToggleRow(title: "自动清理久未使用的缓存",
                               subtitle: "超过 30 天未使用的缩略图与目录会自动清掉",
                               isOn: $autoTrim)
                PhoneToggleRow(title: "仅 Wi-Fi 下载",
                               subtitle: "避免移动网络下拉封面与缩略图",
                               isOn: $wifiOnly)

                clearAllBlock
                footnote
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(theme.bg)
        .navigationTitle("缓存与清理")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
    }

    // MARK: - 顶部总览

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("已用缓存")
                        .font(.system(size: 10.5, weight: .semibold))
                        .kerning(0.8)
                        .foregroundStyle(theme.text3)
                    Text(store.isRefreshing && store.totalBytes == 0 ? "计算中…" : store.totalText)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text("\(store.totalFiles) 个文件 · 重开 App 仍可直接用")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                }
                Spacer()
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [theme.accent,
                                                      Color(red: 0.55, green: 0.42, blue: 1.0)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 40, height: 40)
                        .opacity(0.16)
                    Image(systemName: "internaldrive")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(theme.accent)
                }
            }

            bar

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)],
                      alignment: .leading, spacing: 5) {
                ForEach(kinds) { kind in
                    HStack(spacing: 4) {
                        Circle().fill(kind.tint).frame(width: 5, height: 5)
                        Text(kind.title)
                            .font(.system(size: 9))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(15)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [theme.accent.opacity(theme.isDark ? 0.16 : 0.08),
                                              Color(red: 0.55, green: 0.42, blue: 1.0).opacity(theme.isDark ? 0.10 : 0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.line, lineWidth: 0.5))
        }
    }

    private var bar: some View {
        GeometryReader { proxy in
            let total = max(store.totalBytes, 1)
            let spacing: CGFloat = 2
            let usable = max(proxy.size.width - spacing * CGFloat(max(kinds.count - 1, 0)), 1)
            HStack(spacing: spacing) {
                ForEach(kinds) { kind in
                    let share = CGFloat(store.snapshot(kind).bytes) / CGFloat(total)
                    Capsule()
                        .fill(kind.tint)
                        .frame(width: max(share * usable, store.snapshot(kind).bytes > 0 ? 3 : 0))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 7)
        .background(theme.surface2, in: Capsule())
    }

    // MARK: - 分类行

    private func cacheRow(_ kind: MobileCacheKind) -> some View {
        let snap = store.snapshot(kind)
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 9)
                .fill(kind.tint.opacity(0.12))
                .frame(width: 32, height: 32)
                .overlay(Image(systemName: kind.symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(kind.tint))
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.text)
                Text(snap.isEmpty ? kind.subtitle : "\(snap.files) 个文件 · \(kind.subtitle)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(MobileCacheFormat.bytes(snap.bytes))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.text3)
            Button {
                clear(kind)
            } label: {
                if clearing == kind {
                    ProgressView().controlSize(.mini)
                        .frame(width: 34, height: 24)
                } else {
                    Text(snap.isEmpty ? "空" : "清理")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(snap.isEmpty ? theme.text4 : theme.accent)
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .background((snap.isEmpty ? theme.surface2 : theme.accentSoft),
                                    in: RoundedRectangle(cornerRadius: 7))
                }
            }
            .buttonStyle(.plain)
            .disabled(snap.isEmpty || clearing != nil)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 42)
        }
    }

    // MARK: - 一键清空

    private var clearAllBlock: some View {
        VStack(spacing: 8) {
            if confirmClearAll {
                HStack(spacing: 8) {
                    Button {
                        confirmClearAll = false
                    } label: {
                        Text("取消")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.text2)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    Button {
                        clearAll()
                    } label: {
                        HStack(spacing: 5) {
                            if clearingAll {
                                ProgressView().controlSize(.mini).tint(.white)
                            }
                            Text(clearingAll ? "正在清理…" : "确认清空全部缓存")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(theme.danger, in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    .disabled(clearingAll)
                }
            } else {
                Button {
                    confirmClearAll = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash").font(.system(size: 12, weight: .medium))
                        Text("清理全部缓存").font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(theme.danger)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(theme.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(store.totalBytes == 0)
            }
        }
        .padding(.top, 14)
    }

    private var footnote: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
                .padding(.top, 1)
            Text("视频与直播按需串流，不落盘缓存，避免占满空间；已接入的源与播放进度不受清理影响。")
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
                .lineSpacing(2)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .bold))
            .kerning(0.9)
            .foregroundStyle(theme.text4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 6)
    }

    // MARK: - 动作

    private func clear(_ kind: MobileCacheKind) {
        guard clearing == nil else { return }
        clearing = kind
        Task {
            let freed = await store.clear(kind)
            clearing = nil
            toast.show(freed > 0
                       ? "已清理 \(kind.title) · 释放 \(MobileCacheFormat.bytes(freed))"
                       : "\(kind.title) 已经是空的")
        }
    }

    private func clearAll() {
        guard !clearingAll else { return }
        clearingAll = true
        Task {
            let freed = await store.clearAll()
            clearingAll = false
            confirmClearAll = false
            toast.show(freed > 0
                       ? "全部缓存已清理 · 释放 \(MobileCacheFormat.bytes(freed))"
                       : "缓存已经是空的")
        }
    }
}

// MARK: - 分类配色

/// 缓存分类的点色只给界面用，因此留在 UI 层，不进 LumaMobileKit。
private extension MobileCacheKind {
    var tint: Color {
        switch self {
        case .thumbnails: return MobileBrand.glow
        case .artworks: return MobileBrand.gold
        case .catalog: return MobileBrand.amber
        case .epg: return MobileBrand.ember
        case .galleryIndex: return Color(red: 0.498, green: 0.820, blue: 0.725)
        case .cloudImages: return Color(red: 0.655, green: 0.706, blue: 0.851)
        }
    }
}
#endif