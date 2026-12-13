import SwiftUI

/// 磁力任务删除 / 清理前的确认卡片。
///
/// 与相册的删除确认共用 `ConfirmationCard` 外观：提示一律走应用内卡片，
/// 不再弹系统 NSAlert，视觉和其余页面保持一致。
struct TorrentConfirmOverlay: View {
    @Environment(AppSettings.self) private var settings
    @State private var tasks = TorrentTaskStore.shared

    let request: TorrentTaskStore.Confirmation

    @State private var expanded = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.24))
                .ignoresSafeArea()
                .onTapGesture { tasks.cancelConfirmation() }

            card
                .scaleEffect(expanded ? 1 : 0.94)
                .opacity(expanded ? 1 : 0)
        }
        .animation(settings.motion.overlay, value: expanded)
        .onAppear { expanded = true }
        .onExitCommand { tasks.cancelConfirmation() }
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        ConfirmationCard(tint: LumaBrand.amber) {
            badge
                .frame(height: 96)
                .padding(.bottom, 14)

            Text(request.title)
                .font(.system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)

            Text(request.message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .padding(.top, 8)

            HStack(spacing: 10) {
                Button("取消") {
                    tasks.cancelConfirmation()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .help("保留任务与文件")

                Button {
                    tasks.performPendingConfirmation()
                } label: {
                    Label("删除", systemImage: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(minWidth: 96)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.red)
                .help("删除任务与已下载文件")
            }
            .padding(.top, 18)
        }
    }

    private var badge: some View {
        ZStack {
            Circle()
                .fill(LumaBrand.amber.opacity(0.16))
                .frame(width: 140, height: 140)
                .blur(radius: 40)

            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.thinMaterial)
                .frame(width: 70, height: 70)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(.white.opacity(0.32), lineWidth: 1)
                }
                .overlay {
                    Image(systemName: "trash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(LumaBrand.amber)
                }
                .scaleEffect(expanded ? 1 : 0.9)
        }
        .frame(width: 200)
        .frame(height: 96)
    }
}