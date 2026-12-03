#if os(iOS)
import SwiftUI
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// 技能码：发码方签发的 5 位一次性码，只用来**接入资源服务**（影院 / 资源 / 电视源）。
///
/// 和「连接主机」是两件事：连接主机是让这台 iPhone 看到 Mac 的图库与主机内容，
/// 技能码则是把第三方站点的配置装进当前设备。两者可以各自单独使用。
///
/// 页面形态：从「我的」推进来的整页，不再弹窗口——上面输码兑换，下面就是兑换历史。
struct MobileSkillCodePage: View {
    var hostModel: MobileHostModel
    /// iPad 作为侧栏内容直接展示时不抢键盘；从「我的」push 进来仍自动聚焦。
    var autoFocus = true

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast

    @State private var code = ""
    @State private var serviceAddress = UserDefaults.standard.string(forKey: MobileSkillCode.serviceAddressKey) ?? ""
    @State private var showAddress = false
    @State private var isRedeeming = false
    @State private var errorText: String?
    @State private var history = MobileSkillCode.history()
    @FocusState private var focused: Bool

    private var store: MobileSourceStore { MobileSourceStore.shared }
    private var pairedHostName: String? { hostModel.host?.hostName }

    var body: some View {
        List {
            Section {
                codeInput
                redeemButton
                serviceRow
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.danger)
                }
            } header: {
                Text("输入技能码")
            } footer: {
                Text("码面不含地址与账号；配置文件只对本机私钥可解，换设备需要重新发码。")
            }

            Section("兑换历史") {
                if history.isEmpty {
                    Text("还没有兑换过技能码")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text4)
                } else {
                    ForEach(history) { entry in
                        historyRow(entry)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .listRowBackground(theme.surface)
        .background(theme.bg)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("技能码")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if autoFocus { focused = true } }
        .onChange(of: code) { _, value in
            let digits = value.filter(\.isNumber).prefix(5)
            if String(digits) != value { code = String(digits) }
            errorText = nil
        }
    }

    // MARK: - 输入

    private var codeInput: some View {
        HStack(spacing: 8) {
            ForEach(0..<5, id: \.self) { index in
                let characters = Array(code)
                let filled = index < characters.count
                Text(filled ? String(characters[index]) : "")
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(filled ? MobileBrand.gold.opacity(0.65) : theme.line, lineWidth: filled ? 1 : 0.5)
                    )
            }
        }
        .background(
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focused)
                .opacity(0.001)
        )
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .padding(.vertical, 4)
    }

    private var redeemButton: some View {
        Button {
            Task { await redeem() }
        } label: {
            Text(isRedeeming ? "正在兑换…" : "兑换")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(code.count == 5 && !isRedeeming ? Color.white : theme.text4)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(code.count == 5 && !isRedeeming ? MobileBrand.gold : theme.surface3,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(code.count < 5 || isRedeeming)
    }

    /// 发码服务：连着主机就用主机，没有主机才需要手填地址。
    private var serviceRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: pairedHostName == nil ? "server.rack" : "desktopcomputer")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                Text(pairedHostName == nil
                     ? (serviceAddress.isEmpty ? "还没有发码服务" : serviceAddress)
                     : "发码服务 · \(pairedHostName ?? "")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text3)
                    .lineLimit(1)
                Spacer()
                if pairedHostName == nil {
                    Button(showAddress ? "收起" : "填地址") {
                        withAnimation(.easeOut(duration: 0.16)) { showAddress.toggle() }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.accent)
                    .buttonStyle(.plain)
                }
            }
            if showAddress, pairedHostName == nil {
                TextField("192.168.1.20:8790", text: $serviceAddress)
                    .font(.system(size: 12).monospacedDigit())
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
                    .onChange(of: serviceAddress) { _, value in
                        UserDefaults.standard.set(value.trimmingCharacters(in: .whitespaces),
                                                  forKey: MobileSkillCode.serviceAddressKey)
                    }
            }
        }
    }

    // MARK: - 历史

    private func historyRow(_ entry: MobileSkillCode.HistoryEntry) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "key.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MobileBrand.gold)
                .frame(width: 28, height: 28)
                .background(MobileBrand.gold.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("技能码 \(entry.code)")
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.text)
                Text(historySubtitle(entry))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(entry.redeemedAt.formatted(date: .numeric, time: .shortened))
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
        }
        .padding(.vertical, 2)
    }

    private func historySubtitle(_ entry: MobileSkillCode.HistoryEntry) -> String {
        var parts: [String] = []
        if entry.installedCount > 0 {
            parts.append("装入 \(entry.installedCount) 个源")
        } else {
            parts.append("源已在库中")
        }
        if !entry.sourceNames.isEmpty {
            parts.append(entry.sourceNames.prefix(2).joined(separator: " / "))
        }
        if let service = entry.serviceName, !service.isEmpty {
            parts.append(service)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 兑换

    private func redeem() async {
        guard !isRedeeming else { return }
        isRedeeming = true
        errorText = nil
        defer { isRedeeming = false }
        let redeemed = code
        do {
            let result = try await MobileSkillCode.resolve(code: redeemed,
                                                           client: hostModel.client,
                                                           serviceAddress: serviceAddress.trimmingCharacters(in: .whitespaces))
            var added = 0
            var skipped = 0
            for config in result.configs {
                do {
                    if try store.installSkillSource(config) { added += 1 } else { skipped += 1 }
                } catch {
                    skipped += 1
                }
            }
            Task { await MobileSkillCode.applyToHost(codeID: result.response.codeID,
                                                     configs: result.configs,
                                                     client: hostModel.client) }
            MobileSkillCode.record(MobileSkillCode.HistoryEntry(
                code: redeemed,
                sourceNames: result.configs.map(\.name),
                installedCount: added,
                redeemedAt: Date(),
                serviceName: pairedHostName ?? (serviceAddress.isEmpty ? nil : serviceAddress)))
            history = MobileSkillCode.history()
            code = ""
            focused = false
            toast.show(added == 0
                       ? "这些源已经装过了"
                       : "兑换成功 · 已装 \(added) 个源" + (skipped > 0 ? "，跳过 \(skipped) 个" : ""))
        } catch {
            errorText = error.localizedDescription
        }
    }
}
#endif