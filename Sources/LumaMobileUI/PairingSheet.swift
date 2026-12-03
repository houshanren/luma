#if os(iOS)
import SwiftUI
import LumaMobileKit
import UIKit
import LumaRemoteClient

/// 配对弹层：手机与平板共用。
///
/// 主路径是「附近的主机」：同一 Wi-Fi 下的 Mac 会自己出现在列表里，
/// 点一下就进入等待确认 —— 手机上显示与 Mac 相同的验证码，用户在 Mac 上点「允许」即可。
/// 自动发现不可用（路由器隔离广播等）时，再展开底部的手动地址 + 6 位配对码。
struct PairingSheet: View {
    let model: MobileHostModel

    @Environment(\.dismiss) private var dismiss
    @State private var discovery = HostDiscovery.shared
    @State private var address = ""
    @State private var code = ""
    @State private var showManual = false
    @State private var now = Date()

    var body: some View {
        NavigationStack {
            List {
                if let prompt = model.pairingPrompt {
                    waitingSection(prompt)
                } else if model.stage == .pairing {
                    Section("连接中") {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("请求发出去了，稍等 Mac 上出现确认框。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    nearbySection
                    if let hint = discovery.lastError {
                        Section {
                            Text("查找主机失败：\(hint)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if case .failed(let message) = model.stage {
                        Section {
                            Label(message, systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                if let host = model.host {
                    Section("已连接") {
                        HStack {
                            Label(host.hostName, systemImage: "desktopcomputer")
                            Spacer()
                            Text(host.endpoint.displayAddress)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Button("断开这台主机", role: .destructive) { model.unpair() }
                    }
                }

                manualSection
            }
            .navigationTitle("连接主机")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        model.cancelPairing()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            discovery.start()
            #if DEBUG
            // 验收用：SIMCTL_CHILD_LUMA_DEV_AUTOPAIR=1 直接对第一台主机会发起配对。
            if ProcessInfo.processInfo.environment["LUMA_DEV_AUTOPAIR"] == "1" {
                for _ in 0..<20 {
                    if let host = discovery.hosts.first {
                        model.startPairing(host: host, deviceName: deviceName)
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            #endif
            // 每次打开配对页都重新扫一遍：主机可能刚开机或刚切换网络。
            try? await Task.sleep(for: .seconds(3))
            if discovery.hosts.isEmpty { discovery.stop(); discovery.start() }
        }
        .task(id: model.pairingPrompt?.verifyCode) {
            guard model.pairingPrompt != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                now = Date()
            }
        }
        .onDisappear {
            model.cancelPairing()
            discovery.stop()
        }
        .onChange(of: model.host?.hostID) { _, _ in
            if model.host != nil { dismiss() }
        }
    }

    // MARK: - 附近的主机

    @ViewBuilder
    private var nearbySection: some View {
        Section {
            if discovery.hosts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(discovery.isSearching ? "正在寻找同一 Wi-Fi 下的 Mac…" : "还没有发现主机")
                            .font(.subheadline)
                    }
                    Text("在 Mac 上打开菜单栏的「拾光 · 主机模式」，两端连同一个 Wi-Fi，首次连接允许「本地网络」权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                ForEach(discovery.hosts) { host in
                    Button {
                        model.startPairing(host: host, deviceName: deviceName)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.tint)
                                .frame(width: 30, height: 30)
                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text(host.address)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if model.host?.hostID == host.id {
                                Text("已配对")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("连接")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            HStack {
                Text("附近的主机")
                Spacer()
                if !discovery.hosts.isEmpty {
                    Button("刷新") {
                        discovery.stop()
                        discovery.start()
                    }
                    .font(.caption)
                }
            }
        } footer: {
            Text("点一下就会让 Mac 弹出确认框，两边数字一致时在 Mac 上点「允许」即可，手机不用输入任何东西。")
                .font(.caption)
        }
    }

    // MARK: - 等待确认

    private func waitingSection(_ prompt: MobileHostModel.PairingPrompt) -> some View {
        Section {
            VStack(spacing: 12) {
                Text("在「\(prompt.hostName)」上确认")
                    .font(.system(size: 14, weight: .medium))
                Text(prompt.verifyCode)
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                    .tracking(8)
                Text("核对 Mac 上显示的数字与此处一致，然后点「允许」。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("等待确认 · 还剩 \(prompt.remainingSeconds(now: now)) 秒")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Button("取消等待", role: .cancel) { model.cancelPairing() }
                    .font(.footnote)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    // MARK: - 手动配对

    private var manualSection: some View {
        Section {
            DisclosureGroup("手动填写地址", isExpanded: $showManual) {
                TextField("192.168.1.20:8790", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("6 位配对码", text: $code)
                    .keyboardType(.numberPad)
                    .font(.body.monospaced())
                Button("连接") {
                    Task {
                        await model.pair(address: address, code: code, deviceName: deviceName)
                    }
                }
                .disabled(address.isEmpty || code.count != 6)
            }
        } footer: {
            Text("地址与配对码都在 Mac 菜单栏的「主机模式」面板里；配对码 5 分钟内有效，用过一次作废。")
                .font(.caption)
        }
    }

    private var deviceName: String {
        MobileDeviceName.current
    }
}
#endif