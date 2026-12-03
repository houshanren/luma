import SwiftUI
import AppKit

extension AIAssistantView {

    // MARK: - 消息行

    @ViewBuilder
    func messageRow(_ message: AIChatMessage) -> some View {
        switch message.role {
        case .user:
            userRow(message)
        case .action:
            actionRow(message)
        case .assistant:
            assistantRow(message)
        }
    }

    func userRow(_ message: AIChatMessage) -> some View {
        // 长指令默认只留前几行，避免一整条提示词把对话压到看不见。
        let isLong = message.text.count > 180
            || message.text.filter(\.isNewline).count > 4
        let expanded = expandedUserMessages.contains(message.id)
        return HStack(alignment: .bottom) {
            Spacer(minLength: isNarrow ? 0 : 60)
            VStack(alignment: .trailing, spacing: 5) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(message.text)
                        .font(.system(size: 12.5))
                        .lineSpacing(1.5)
                        .textSelection(.enabled)
                        .lineLimit(isLong && !expanded ? 4 : nil)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if isLong {
                        HStack(spacing: 5) {
                            Text(expanded ? "已展开 · \(message.text.count) 字"
                                           : "长指令 \(message.text.count) 字")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Button {
                                withAnimation(settings.motion.layout) {
                                    if expanded {
                                        expandedUserMessages.remove(message.id)
                                    } else {
                                        expandedUserMessages.insert(message.id)
                                    }
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Text(expanded ? "收起" : "展开全文")
                                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, isNarrow ? 12 : 14)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(colors: [Color.accentColor.opacity(0.20),
                                            Color.accentColor.opacity(0.11)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.16), lineWidth: 1)
                )
                HStack(spacing: 6) {
                    if message.id == lastUserID, !store.aiIsResponding {
                        editButton(message)
                    }
                    copyButton(message)
                }
                .opacity(hoveredMessageID == message.id ? 1 : 0)
                .allowsHitTesting(hoveredMessageID == message.id)
            }
            .frame(maxWidth: isNarrow ? .infinity : 520, alignment: .trailing)
        }
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredMessageID = inside ? message.id
                    : (hoveredMessageID == message.id ? nil : hoveredMessageID)
            }
        }
    }

    func assistantRow(_ message: AIChatMessage) -> some View {
        let parsed = message.isError
            ? (text: message.text, choices: [AIActionChoice]())
            : parseActionChoices(from: message.text)
        let hasResult = !message.photoIDs.isEmpty
            || !message.previews.isEmpty
            || !message.artifacts.isEmpty
        return HStack(alignment: .top, spacing: 10) {
            miniAvatar(tint: message.isError ? .red : Color.accentColor,
                       icon: message.isError ? "exclamationmark" : "sparkles")

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(isInspector ? "助手" : "智能助手")
                        .font(.system(size: 12, weight: .semibold))
                    if !isNarrow {
                        Text(assistantMeta(message))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if message.id == lastAssistantID, !store.aiIsResponding {
                        regenerateButton(message)
                            .opacity(hoveredMessageID == message.id ? 1 : 0)
                            .allowsHitTesting(hoveredMessageID == message.id)
                    }
                    copyButton(message)
                        .opacity(hoveredMessageID == message.id ? 1 : 0)
                        .allowsHitTesting(hoveredMessageID == message.id)
                }

                // 过程层：计划与思考摘要收在上方，和回答正文分开，避免每块都撑一张卡。
                if let plan = message.plan {
                    planSummary(plan, messageID: message.id)
                }
                if let reasoning = message.reasoning, !reasoning.isEmpty {
                    reasoningDisclosure(reasoning)
                }

                answerCard(message, parsed: parsed, hasResult: hasResult)

                if !parsed.choices.isEmpty {
                    actionChoiceButtons(parsed.choices)
                } else if message.id == lastAssistantID, !store.aiIsResponding, !message.isError {
                    let ups = followUps(for: message)
                    if !ups.isEmpty {
                        followUpRow(ups)
                    }
                }

                if let code = message.errorCode, message.isError {
                    aiErrorActions(code)
                }

                assistantFooter(message)
            }
        }
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredMessageID = inside ? message.id
                    : (hoveredMessageID == message.id ? nil : hoveredMessageID)
            }
        }
    }

    /// 回答正文 + 结果区：正文在上，结果统一收进「结果」分隔区。
    func answerCard(_ message: AIChatMessage,
                            parsed: (text: String, choices: [AIActionChoice]),
                            hasResult: Bool) -> some View {
        // 配置类提示不算失败：用强调色呈现「下一步去哪填」，红色只留给真正的错误。
        let setupNotice = message.isError
            && (message.errorCode == .missingKey
                || message.errorCode == .unauthorized
                || message.errorCode == .invalidBaseURL)
        let cardTint: Color = setupNotice ? Color.accentColor : Color.red
        return VStack(alignment: .leading, spacing: 0) {
            AIMarkdownText(text: parsed.text,
                           tint: message.isError && !setupNotice ? Color.red : Color.primary)
                .padding(.horizontal, isNarrow ? 11 : 13)
                .padding(.vertical, 11)

            if hasResult {
                Divider()
                    .opacity(0.4)
                    .padding(.horizontal, 11)
                resultSection(message)
                    .padding(.horizontal, isNarrow ? 9 : 11)
                    .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(message.isError
                      ? cardTint.opacity(0.07)
                      : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(message.isError
                        ? cardTint.opacity(0.22)
                        : Color.primary.opacity(0.07),
                        lineWidth: 1)
        )
    }

    func resultCount(_ message: AIChatMessage) -> Int {
        message.photoIDs.count
            + message.previews.count
            + message.artifacts.reduce(0) { $0 + max(1, $1.count) }
    }

    /// 照片、视频预览、成果物原本是三段无标题堆叠，这里合并成一张「结果」区。
    func resultSection(_ message: AIChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.down.right")
                    .font(.system(size: 9, weight: .semibold))
                Text("结果")
                Text("\(resultCount(message)) 项")
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if !message.photoIDs.isEmpty {
                    Button {
                        store.revealAIPhotosInGrid(message.photoIDs)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 9, weight: .semibold))
                            Text("在网格中查看")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("切到照片网格并选中这 \(message.photoIDs.count) 张")
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)

            if !message.photoIDs.isEmpty {
                photoStrip(message.photoIDs)
            }
            if !message.previews.isEmpty {
                previewStrip(message.previews)
            }
            if !message.artifacts.isEmpty {
                artifactStrip(message.artifacts)
            }
        }
    }

    /// 回答底部只留真正需要点的：撤销、建议与错误操作，避免和正文挤在一起。
    @ViewBuilder
    func assistantFooter(_ message: AIChatMessage) -> some View {
        let canUndo = store.canUndoAITask(message.taskID)
        let hasSuggestion = message.suggestion.map {
            ($0.keywords?.isEmpty == false) || ($0.filter?.isEmpty == false)
        } ?? false

        if canUndo || hasSuggestion {
            VStack(alignment: .leading, spacing: 7) {
                if let suggestion = message.suggestion, hasSuggestion {
                    suggestionCard(suggestion)
                }
                if canUndo {
                    HStack(spacing: 6) {
                        undoTaskButton(message.taskID)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    /// 已批准 / 已取消的计划折成一行摘要，点一下才展开步骤。
    @ViewBuilder
    func planSummary(_ plan: AIPlan, messageID: UUID) -> some View {
        if plan.status == .pending {
            planCard(plan)
        } else {
            let expanded = expandedPlans.contains(messageID)
            let tint: Color = plan.status == .approved ? .green : .gray
            VStack(alignment: .leading, spacing: 7) {
                Button {
                    withAnimation(settings.motion.layout) {
                        if expanded {
                            expandedPlans.remove(messageID)
                        } else {
                            expandedPlans.insert(messageID)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.clipboard")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("计划 · \(plan.steps.count) 步")
                            .font(.system(size: 11, weight: .semibold))
                        Text(plan.summary)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(plan.status == .approved ? "已批准" : "已取消")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(tint)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)

                if expanded {
                    VStack(spacing: 4) {
                        ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                            HStack(alignment: .top, spacing: 7) {
                                Text("\(index + 1)")
                                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 15, height: 15)
                                    .background(Color.primary.opacity(0.06), in: Circle())
                                Text(step.title)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                riskPill(step.risk)
                            }
                        }
                    }
                    .padding(.leading, 2)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color.accentColor.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.12), lineWidth: 1)
            )
        }
    }

    // MARK: - 可执行动作

    /// 把「可选：① …；② …」渲染成可点击动作，点一下直接把该条指令发给助手执行。
    func actionChoiceButtons(_ choices: [AIActionChoice]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("推荐下一步")
                    .font(.system(size: 10, weight: .semibold))
                Text("· 点一下直接执行")
                    .font(.system(size: 9.5))
                if store.aiIsResponding {
                    Text("· 等本轮结束")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.orange)
                }
            }
            .foregroundStyle(.secondary)

            ForEach(choices) { choice in
                let hovered = hoveredID == "choice-\(choice.index)"
                Button {
                    guard !store.aiIsResponding else { return }
                    store.aiInput = choice.title
                    store.sendAIMessage()
                } label: {
                    HStack(spacing: 8) {
                        humanLoopNumber(choice.index)
                        Text(choice.title)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.accentColor)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor.opacity(hovered ? 0.95 : 0.65))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(hovered ? 0.14 : 0.09),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(hovered ? 0.30 : 0.18), lineWidth: 0.5)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.aiIsResponding)
                .onHover { inside in
                    withAnimation(settings.motion.hover) {
                        hoveredID = inside ? "choice-\(choice.index)" : nil
                    }
                }
                .help("让助手执行：\(choice.title)")
            }
        }
    }

    /// 解析回答里的「可选：① …；② …」段落；解析成功时把这段从正文中移除，避免和动作按钮重复。
    /// 带方括号标识且标识对不上动作 / 能力的项不生成按钮，改在正文末尾提示「暂不支持一键执行」。
    func parseActionChoices(from text: String) -> (text: String, choices: [AIActionChoice]) {
        guard let marker = text.range(of: "可选：") ?? text.range(of: "可选:") else {
            return (text, [])
        }
        let tail = text[marker.upperBound...]
        let terminator = tail.firstIndex(where: { $0 == "。" || $0 == "\n" }) ?? tail.endIndex
        let parsed = AIActionSuggestion.parseList(String(tail[..<terminator]),
                                                  webEnabled: store.aiConfig.webAccessEnabled)
        guard !parsed.choices.isEmpty,
              parsed.choices.count + parsed.dropped.count >= 2 else { return (text, []) }

        var visible = text
        let end = terminator < tail.endIndex ? text.index(after: terminator) : terminator
        visible.removeSubrange(marker.lowerBound..<end)
        visible = visible
            .replacingOccurrences(of: "\n\n\n", with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = parsed.choices.map {
            AIActionChoice(index: $0.index, title: $0.title, marker: $0.marker)
        }
        guard !visible.isEmpty else { return (text, choices) }
        if !parsed.dropped.isEmpty {
            visible += "\n\n暂不支持一键执行：" + parsed.dropped.joined(separator: "；")
        }
        return (visible, choices)
    }

    // MARK: - 人在回路：回答后的推荐

    /// 三种人在回路卡片（追问 / 审批 / 计划）共用的渐变图标块。
    func humanLoopIcon(_ icon: String, tint: Color = .accentColor, size: CGFloat = 32) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.62)],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }

    /// 小号眉标：说明此刻为什么需要人。
    func humanLoopEyebrow(_ text: String, tint: Color = .accentColor) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(tint)
    }

    /// 序号徽标：计划步骤、动作建议、追问选项共用同一套编号。
    func humanLoopNumber(_ index: Int, size: CGFloat = 16) -> some View {
        Text("\(index + 1)")
            .font(.system(size: size * 0.56, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.accentColor))
    }

    /// 按当前领域与这轮结果给出两步可执行的建议；只读优先，写操作仍走审批。
    func followUps(for message: AIChatMessage) -> [FollowUp] {
        if isTVContext {
            return [
                FollowUp(id: "tv-guide", icon: "calendar.badge.clock",
                         title: "看今晚节目单",
                         prompt: "看看今晚的节目单，按时段列出值得看的节目"),
                FollowUp(id: "tv-favorite", icon: "star",
                         title: "收藏常看的频道",
                         prompt: "帮我收藏常看的几个频道")
            ]
        }
        if isCinemaContext {
            return [
                FollowUp(id: "cinema-resume", icon: "play.circle",
                         title: "接着上次看",
                         prompt: "继续播放上次没看完的"),
                FollowUp(id: "cinema-unmatched", icon: "wand.and.stars",
                         title: "整理未识别",
                         prompt: "整理当前影院里未识别的影片，先按季集分组再匹配")
            ]
        }
        if isNetworkCinemaContext {
            return [
                FollowUp(id: "ncinema-resume", icon: "play.circle",
                         title: "继续没看完的",
                         prompt: "播放网络影院里上次没看完的那部"),
                FollowUp(id: "ncinema-history", icon: "clock.arrow.circlepath",
                         title: "最近看过什么",
                         prompt: "我最近在网络影院看了什么？")
            ]
        }
        if isCatalogContext {
            return [
                FollowUp(id: "catalog-today", icon: "sparkles.tv",
                         title: "今天的更新",
                         prompt: "今天网络资源有什么更新？把前三个加入稍后看"),
                FollowUp(id: "catalog-watchlist", icon: "bookmark",
                         title: "看看稍后看",
                         prompt: "列出我的稍后看和追更")
            ]
        }
        if !message.photoIDs.isEmpty {
            return [
                FollowUp(id: "library-album", icon: "rectangle.stack.badge.plus",
                         title: "存成相簿",
                         prompt: "把刚才这些照片按拍摄月份整理成相簿"),
                FollowUp(id: "library-place", icon: "mappin.and.ellipse",
                         title: "看拍摄地点",
                         prompt: "刚才这些照片都在哪些地方拍的？")
            ]
        }
        return [
            FollowUp(id: "library-tip", icon: "lightbulb",
                     title: "给个整理建议",
                     prompt: "基于当前范围，给我一个今天就能执行的整理建议"),
            FollowUp(id: "library-check", icon: "stethoscope",
                     title: "图库体检",
                     prompt: "做一次图库体检，看看重复、模糊和过大的视频能清理多少空间")
        ]
    }

    /// 推荐条：一行胶囊，点一下直接把这句发给助手。
    /// 点过的排前面并标「常用」——只按点击次数调整顺序，不改建议内容。
    func followUpRow(_ ups: [FollowUp]) -> some View {
        let affinity = store.aiFollowUpAffinity
        let ordered = ups.enumerated()
            .sorted { lhs, rhs in
                let left = affinity[lhs.element.id] ?? 0
                let right = affinity[rhs.element.id] ?? 0
                if left != right { return left > right }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("接着可以")
                    .font(.system(size: 10, weight: .semibold))
                Text("· 点一下直接执行")
                    .font(.system(size: 9.5))
            }
            .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ordered) { up in
                        let hovered = hoveredID == "follow-\(up.id)"
                        let frequent = LibraryStore.aiFollowUpIsFrequent(affinity[up.id] ?? 0)
                        Button {
                            guard !store.aiIsResponding else { return }
                            store.noteAIFollowUpUsed(up.id)
                            store.aiInput = up.prompt
                            store.sendAIMessage()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: up.icon)
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(up.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                if frequent {
                                    Text("常用")
                                        .font(.system(size: 8, weight: .bold))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                                }
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(hovered ? 0.16 : 0.09),
                                        in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(Color.accentColor.opacity(hovered ? 0.32 : 0.16),
                                            lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(store.aiIsResponding)
                        .onHover { inside in
                            withAnimation(settings.motion.hover) {
                                hoveredID = inside ? "follow-\(up.id)" : nil
                            }
                        }
                        .help("让助手执行：\(up.prompt)")
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: - 计划 / 成果物 / 撤销 / 错误

    func riskTint(_ risk: AIRiskLevel) -> Color {
        switch risk {
        case .read: return .gray
        case .reversible: return .green
        case .destructive: return .red
        case .external: return .orange
        }
    }

    func riskPill(_ risk: AIRiskLevel) -> some View {
        Text(risk.title)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(riskTint(risk))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(riskTint(risk).opacity(0.12), in: Capsule())
    }

    func planCard(_ plan: AIPlan) -> some View {
        let statusTint: Color = plan.status == .pending ? .orange
            : plan.status == .approved ? .green : .gray
        let eyebrow = plan.status == .pending ? "人在回路 · 等你批准"
            : plan.status == .approved ? "人在回路 · 已批准" : "人在回路 · 已取消"
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                humanLoopIcon("list.bullet.clipboard",
                              tint: plan.status == .pending ? .accentColor : Color.secondary,
                              size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    humanLoopEyebrow(eyebrow,
                                     tint: plan.status == .pending ? .accentColor : Color.secondary)
                    Text("执行计划 · \(plan.steps.count) 步")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Spacer(minLength: 0)
                Text(plan.status == .pending ? "待批准" : plan.status == .approved ? "已批准" : "已取消")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusTint.opacity(0.12), in: Capsule())
            }

            Text(plan.summary)
                .font(.system(size: 12.5, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 5) {
                ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                    HStack(alignment: .top, spacing: 7) {
                        humanLoopNumber(index)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(step.title)
                                .font(.system(size: 11.5, weight: .medium))
                            if !step.detail.isEmpty {
                                Text(step.detail)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        riskPill(step.risk)
                    }
                }
            }

            if plan.status == .pending, store.aiPendingPlan?.id == plan.id {
                HStack(spacing: 7) {
                    Button("取消") { store.cancelAIPlan() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("调整计划") { store.adjustAIPlan() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    Button("批准执行") { store.approveAIPlan() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.accentColor, in: Capsule())
                }
            }
        }
        .padding(11)
        .background(Color.accentColor.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.accentColor.opacity(0.16), lineWidth: 1)
        )
    }
}
