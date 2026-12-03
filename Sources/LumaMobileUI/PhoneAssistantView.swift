#if os(iOS)
import SwiftUI
import LumaRemoteClient
import LumaMobileKit

// MARK: - 全局 AI 光球

/// 浮在 TabBar 上方的 AI 入口：轻微呼吸的光环，点开是覆盖全屏的“光幕”。
struct PhoneAIOrb: View {
    var action: () -> Void
    @Environment(\.phoneTheme) private var theme
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 50, height: 50)
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [theme.accent,
                                                 Color(red: 0.55, green: 0.42, blue: 1.0),
                                                 Color(red: 1.0, green: 0.60, blue: 0.36),
                                                 theme.accent],
                                        center: .center),
                        lineWidth: 2
                    )
                    .frame(width: 50, height: 50)
                Circle()
                    .stroke(theme.accent.opacity(0.35), lineWidth: 1)
                    .frame(width: pulse ? 66 : 56, height: pulse ? 66 : 56)
                    .opacity(pulse ? 0 : 1)
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
            .frame(width: 54, height: 54)
            .shadow(color: theme.accent.opacity(0.32), radius: 14, y: 6)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
        .accessibilityLabel("拾光助手")
    }
}

// MARK: - AI 光幕

/// 覆盖全屏的助手面板：不是系统弹窗，而是带上下文的一层光幕。
/// 打开时知道自己来自哪个 Tab，问题建议随之变化。
struct PhoneAILayer: View {
    let model: MobileHostModel
    let context: PhoneTab
    let seed: String?
    var onClose: () -> Void

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast

    @State private var messages: [AsstMessage] = []
    @State private var input = ""
    @State private var thinking = false
    @State private var showVoice = false
    @State private var engine: String?
    @State private var scrollID = UUID()
    @State private var didSeed = false

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            backgroundGlow
            VStack(spacing: 0) {
                header
                conversation
                quickRow
                inputBar
            }
        }
        .onAppear {
            if messages.isEmpty {
                messages = [.bot(AsstCopy.greeting(for: context))]
            }
        }
        .task { seedIfNeeded() }
        .sheet(isPresented: $showVoice) { voiceSheet }
    }

    // MARK: - 背景与头部

    private var backgroundGlow: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [theme.accent.opacity(theme.isDark ? 0.22 : 0.12),
                                    Color(red: 0.55, green: 0.42, blue: 1.0).opacity(theme.isDark ? 0.14 : 0.07),
                                    .clear],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(theme.accent.opacity(theme.isDark ? 0.14 : 0.08))
                .frame(width: 260, height: 260)
                .blur(radius: 80)
                .offset(x: 120, y: -110)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(AngularGradient(colors: [theme.accent,
                                                   Color(red: 0.55, green: 0.42, blue: 1.0),
                                                   Color(red: 1.0, green: 0.60, blue: 0.36),
                                                   theme.accent],
                                          center: .center))
                    .frame(width: 34, height: 34)
                Circle().fill(theme.bg.opacity(0.82)).frame(width: 26, height: 26)
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("拾光助手")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.text)
                HStack(spacing: 4) {
                    Image(systemName: contextIcon)
                        .font(.system(size: 8.5))
                    Text(engine ?? "主机 AI · \(context.aiContextLabel)")
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                }
                .foregroundStyle(theme.text3)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 32, height: 32)
                    .background(theme.surface2, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var contextIcon: String {
        switch context {
        case .library: return "photo.stack"
        case .tv: return "tv"
        case .cinema: return "film"
        case .resource: return "play.rectangle.on.rectangle"
        case .me: return "person"
        }
    }

    // MARK: - 对话

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(messages) { message in
                        row(message).id(message.id)
                    }
                    if thinking {
                        HStack(spacing: 5) {
                            ForEach(0..<3, id: \.self) { _ in
                                Circle().fill(theme.text4).frame(width: 5, height: 5)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.line, lineWidth: 0.5))
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.vertical, 6)
            }
            .onChange(of: scrollID) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func row(_ message: AsstMessage) -> some View {
        if message.isUser {
            HStack {
                Spacer(minLength: 50)
                Text(message.text)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        LinearGradient(colors: [theme.accent,
                                                Color(red: 0.55, green: 0.42, blue: 1.0)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16,
                                                   bottomTrailingRadius: 5, topTrailingRadius: 16)
                    )
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("拾光助手")
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(0.5)
                    .foregroundStyle(theme.text4)
                VStack(alignment: .leading, spacing: 10) {
                    Text(message.text)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.text)
                        .lineSpacing(3)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(theme.surface, in: UnevenRoundedRectangle(topLeadingRadius: 16,
                                                                      bottomLeadingRadius: 5,
                                                                      bottomTrailingRadius: 16,
                                                                      topTrailingRadius: 16))
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 5,
                                                bottomTrailingRadius: 16, topTrailingRadius: 16)
                    .stroke(theme.line, lineWidth: 0.5))
                .frame(maxWidth: 330, alignment: .leading)
            }
        }
    }

    // MARK: - 建议与输入

    private var quickRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(AsstCopy.quickQuestions(for: context), id: \.self) { question in
                    Button { send(question) } label: {
                        Text(question)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.text2)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(theme.line2, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.vertical, 8)
    }

    private var inputBar: some View {
        HStack(spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.accent)
                TextField("问点什么，例如：今晚有什么好看的", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .autocorrectionDisabled()
                    .onSubmit { send(input) }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(theme.surface2, in: Capsule())

            Button { showVoice = true } label: {
                Image(systemName: "mic")
                    .font(.system(size: 15))
                    .foregroundStyle(theme.text2)
                    .frame(width: 40, height: 40)
                    .background(theme.surface2, in: Circle())
            }
            .buttonStyle(.plain)

            Button { send(input) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(
                        LinearGradient(colors: [theme.accent,
                                                Color(red: 0.55, green: 0.42, blue: 1.0)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
                    .opacity(input.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            }
            .buttonStyle(.plain)
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background {
            Rectangle().fill(theme.line).frame(height: 0.5)
        }
    }

    // MARK: - 动作

    private func seedIfNeeded() {
        guard !didSeed, let seed, !seed.isEmpty else { return }
        didSeed = true
        send(seed)
    }

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !thinking else { return }
        input = ""
        messages.append(.user(text))
        scrollID = UUID()
        thinking = true
        Task {
            guard model.isOnline, let client = model.client else {
                thinking = false
                messages.append(.bot("还没连上主机。AI 助手跑在 Mac 上，先在「我的 › 主机」里连上再问。"))
                scrollID = UUID()
                return
            }
            do {
                let reply = try await client.askAssistant(question: text, context: context.rawValue)
                let answer = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                engine = reply.engine
                thinking = false
                messages.append(.bot(answer.isEmpty ? "主机这次没给出内容，换个问法再试。" : answer))
            } catch {
                thinking = false
                messages.append(.bot(failureText(error)))
            }
            scrollID = UUID()
        }
    }

    /// 503 是主机没配模型，504 是模型太慢；其余按传输错误直说。
    private func failureText(_ error: Error) -> String {
        if let clientError = error as? HostClientError {
            switch clientError {
            case .status(503, let message):
                return "主机那边还不能回答：\(message)"
            case .status(504, _):
                return "主机模型这次超时了，过一会儿再问一次。"
            case .unauthorized:
                return "主机不认这台手机的令牌了，重新配对一次。"
            default:
                return clientError.errorDescription ?? "主机没有回应。"
            }
        }
        return "问不到主机：\(error.localizedDescription)"
    }

    private var voiceSheet: some View {
        PhoneSheet(title: "语音", subtitle: "按住说话，松开即执行；也可以直接点一句。") {
            VStack(spacing: 14) {
                Circle()
                    .fill(LinearGradient(colors: [theme.accent,
                                                  Color(red: 0.55, green: 0.42, blue: 1.0),
                                                  Color(red: 1, green: 0.62, blue: 0.36)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 84, height: 84)
                    .overlay(Image(systemName: "waveform").font(.system(size: 28)).foregroundStyle(.white))
                Text("正在听…").font(.system(size: 12)).foregroundStyle(theme.text3)
                VStack(spacing: 0) {
                    ForEach(AsstCopy.quickQuestions(for: context), id: \.self) { command in
                        PhoneSheetRow(icon: "quote.bubble", title: command) {
                            showVoice = false
                            toast.show("已转为文字 · \(command)")
                            send(command)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 状态与文案

struct AsstMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String

    static func user(_ text: String) -> AsstMessage { AsstMessage(isUser: true, text: text) }
    static func bot(_ text: String) -> AsstMessage { AsstMessage(isUser: false, text: text) }
}

enum AsstCopy {
    static func greeting(for context: PhoneTab) -> String {
        switch context {
        case .library:
            return "你在图库。我可以帮你找照片、整理相簿，或把某次旅行做成一条回忆。"
        case .tv:
            return "你在电视。我可以按频道排今晚的节目单，也可以直接帮你找想看的直播。"
        case .cinema:
            return "你在影院。网盘与在线影院都在这里；告诉我时长、类型或心情，我帮你选一部。"
        case .resource:
            return "你在资源。我可以跨站搜索片名，或告诉你哪个源今天更新了。"
        case .me:
            return "你在「我的」。连接、缓存、外观设置都可以直接问我。"
        }
    }

    static func quickQuestions(for context: PhoneTab) -> [String] {
        switch context {
        case .library:
            return ["找出云海的照片", "把选中的照片做成相簿", "上周拍的视频"]
        case .tv:
            return ["今晚有什么直播", "帮我排今晚的节目单", "找体育频道"]
        case .cinema:
            return ["今晚看什么", "找一部 90 分钟的电影", "继续上次没看完的"]
        case .resource:
            return ["我的资源站有什么新片", "跨站搜一部纪录片", "哪个源这两天更新了"]
        case .me:
            return ["连接状态怎么样", "清理一下缓存", "把外观切成深色"]
        }
    }
}
#endif