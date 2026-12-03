import SwiftUI
import AppKit

extension AIAssistantView {

    func suggestionCard(_ suggestion: AISearchSuggestion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                if let keywords = suggestion.keywords, !keywords.isEmpty {
                    Text("搜索：\(keywords)")
                        .font(.system(size: 11.5, weight: .medium))
                }
                if let raw = suggestion.filter,
                   let filter = PhotoFilter(rawValue: raw) {
                    Text("筛选：\(filter.title)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button("应用到当前网格") {
                store.applyAISuggestion(suggestion)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - 输入

    var composer: some View {
        @Bindable var store = store
        return VStack(spacing: 9) {
            if store.aiTakeoverPaused {
                takeoverBar
            }

            if let error = store.aiError {
                errorBanner(error)
            }

            if !store.aiContextCapsules.isEmpty {
                contextChips
            }

            if !store.aiMessages.isEmpty, !store.aiIsResponding, store.aiInput.isEmpty {
                quickCommands
            }

            if !store.aiMentionedPhotoIDs.isEmpty || store.aiMentionedTimecode != nil
                || !store.aiMentionedEntities.isEmpty
                || store.aiViewerTimecodeLabel != nil {
                mentionChips
            }

            VStack(spacing: 8) {
                if let query = mentionQuery {
                    mentionPanel(query: query)
                }

                ZStack(alignment: .topLeading) {
                    if store.aiInput.isEmpty {
                        Text(inputPlaceholder)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 4)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $store.aiInput, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .lineLimit(1...6)
                        .focused($inputFocused)
                        .onSubmit {
                            resetHistoryNavigation()
                            store.sendAIMessage()
                        }
                        .onKeyPress(.upArrow) {
                            historyBack()
                        }
                        .onKeyPress(.downArrow) {
                            historyForward()
                        }
                        .onChange(of: store.aiInput) { _, value in
                            updateMentionQuery(value)
                            inputHistory.edited(value, history: userQuestionHistory)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                }

                HStack(spacing: isCompact ? 6 : 8) {
                    imageToggleButton
                    voiceButton
                    modeMenu
                    if !isCompact || effectiveWidth >= 420 {
                        planModeButton
                    }
                    if !isInspector {
                        modelChip
                    }
                    Spacer(minLength: 0)
                    if !isCompact {
                        Text("↩ 发送")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    sendButton
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(inputFocused ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08),
                            lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.10), radius: 12, y: 4)
            .animation(settings.motion.hover, value: inputFocused)

            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 5, height: 5)
                Text("\(store.aiConfig.provider.title) · \(store.aiConfig.model)")
                    .lineLimit(1)
                if store.aiConfig.provider == .local {
                    Text("·")
                    localServiceStatus
                }
                Spacer(minLength: 0)
                Text(store.aiConfig.mode.title)
                if store.aiForcePlan {
                    Text("· 计划")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.trailing, 4)
            .help(statusHelp)
        }
        .frame(maxWidth: isCompact ? .infinity : 860)
        .padding(.horizontal, isCompact ? 12 : 22)
        .padding(.top, isCompact ? 10 : 12)
        .padding(.bottom, isCompact ? 10 : 12)
        .frame(maxWidth: .infinity)
    }

    // MARK: - 指认

    func updateMentionQuery(_ text: String) {
        guard let at = text.lastIndex(of: "@") else {
            mentionQuery = nil
            return
        }
        if at > text.startIndex {
            let previous = text[text.index(before: at)]
            guard previous.isWhitespace || "，。,.!?！？、；;：:（(".contains(previous) else {
                mentionQuery = nil
                return
            }
        }
        let token = text[text.index(after: at)...]
        guard !token.contains(where: { $0.isWhitespace || $0.isNewline }),
              token.count <= 24 else {
            mentionQuery = nil
            return
        }
        mentionQuery = String(token)
    }

    func insertMention(_ photo: PhotoItem) {
        replaceMentionToken(with: "@\(photo.originalName) ")
        store.pinAIMention(photo)
        mentionQuery = nil
        inputFocused = true
    }

    func insertEntityMention(_ entity: AIMentionEntity) {
        replaceMentionToken(with: "@\(entity.title) ")
        store.pinAIMentionEntity(entity)
        mentionQuery = nil
        inputFocused = true
    }

    func insertTimecodeMention() {
        guard let seconds = store.aiViewerTimecode, let label = store.aiViewerTimecodeLabel else { return }
        replaceMentionToken(with: "@\(label) ")
        store.pinAIMentionTimecode(seconds)
        mentionQuery = nil
        inputFocused = true
    }

    /// 把输入框里正在输入的 `@关键字` 换成完整名字；找不到就追加到末尾。
    func replaceMentionToken(with text: String) {
        let token = "@" + (mentionQuery ?? "")
        if let range = store.aiInput.range(of: token, options: .backwards) {
            store.aiInput.replaceSubrange(range, with: text)
        } else {
            store.aiInput += text
        }
    }
}
