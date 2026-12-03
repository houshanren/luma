import SwiftUI
import AppKit

extension AIAssistantView {
    var welcome: some View {
        // 620 以上是两列卡片：把纵向留白收紧一档，保证领域胶囊不用下滚就能完整看到。
        let dense = effectiveWidth >= 620
        return VStack(spacing: dense ? 12 : 14) {
            VStack(spacing: dense ? 8 : 10) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(colors: [Color.accentColor,
                                                    Color.accentColor.opacity(0.48)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 52, height: 52)
                        .shadow(color: Color.accentColor.opacity(0.32), radius: 14, y: 5)
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white)
                }

                VStack(spacing: 7) {
                    Text("把想法说出来，剩下的交给我。")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(colors: [.primary, Color.accentColor],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                    Text("图库整理、影院刮削、跨源检索、电视直播与播放，一句话就能直接执行；\(AICapabilityCatalog.capabilities.count) 个基础能力 + \(AICommandRegistry.actions.count) 个动作，修改数据前会先向你确认。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 560)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    heroStat(icon: "square.grid.2x2.fill",
                             value: "\(domains.count) 个领域", detail: "图库到电视")
                    heroStat(icon: "wrench.and.screwdriver.fill",
                             value: "\(enabledActionCount) 个动作", detail: "统一走审批")
                    heroStat(icon: "checkmark.shield.fill",
                             value: "\(AICapabilityCatalog.capabilities.count) 个基础能力", detail: "模型只看到这些")
                }
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: dense ? 8 : 10) {
                welcomeSectionHeader("上手试试", detail: "点一下填进输入框，按需再改")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                         count: effectiveWidth < 620 ? 1 : 2),
                          alignment: .leading,
                          spacing: dense ? 8 : 10) {
                    ForEach(cases) { item in
                        caseCard(item)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                welcomeSectionHeader("能力全景",
                                     detail: "\(domains.count) 个领域 · \(enabledActionCount) 个动作 · 点一下填入示例")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(domains) { domain in
                            domainChip(domain)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            // 两列宽度下把两行安全说明压成一行，省下的高度留给上面的卡片。
            if dense {
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                    Text("默认只发元数据与端侧标签；写操作先确认，Key 存钥匙串 · \(store.aiConfig.mode.title)模式")
                }
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield")
                        Text("默认只发送元数据与端侧标签，不包含原图；写操作默认先确认，Key 保存在钥匙串。")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                    HStack(spacing: 6) {
                        Image(systemName: store.aiConfig.mode.symbol)
                        Text("当前模式：\(store.aiConfig.mode.title) · \(store.aiConfig.mode.detail)")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                }
            }

            if !store.aiConfigurationReady || !store.aiHasAPIKey {
                // 没接上模型时，欢迎页直接把下一步交代清楚：点一下就到填写的地方。
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Image(systemName: store.aiConfigurationReady ? "key" : "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(store.aiConfigurationReady
                             ? "还差 \(store.aiConfig.provider.title) 的 API Key"
                             : "先接入一个模型")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 8)
                        Button("去填写") { openModelSettings() }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                    }
                    Text(store.aiConfigurationReady
                         ? "粘贴 Key 并保存，回来就能直接对话。"
                         : "选一个在线提供商，或切到「本机语言模型」；填好模型名即可开始，Key 只存钥匙串。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .background(Color.accentColor.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 8)
    }

    func caseCard(_ item: CaseCard) -> some View {
        let hovered = hoveredID == item.id
        // 两列宽度下卡片变密：少一点留白，让两行案例 + 领域胶囊一屏放下。
        let dense = effectiveWidth >= 620
        return Button {
            insert(item.prompt)
        } label: {
            VStack(alignment: .leading, spacing: dense ? 7 : 9) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(hovered ? 0.22 : 0.14))
                            .frame(width: 28, height: 28)
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(hovered ? Color.accentColor : Color.secondary.opacity(0.45))
                }
                Text(item.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Image(systemName: "quote.opening")
                        .font(.system(size: 8))
                    Text(item.prompt)
                        .font(.system(size: dense ? 9.5 : 10))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, dense ? 2 : 4)
                .background(Color.accentColor.opacity(0.08), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(dense ? 9 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(hovered ? 0.075 : 0.04),
                        in: RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous)
                    .stroke(Color.accentColor.opacity(hovered ? 0.30 : 0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredID = inside ? item.id : nil
            }
        }
        .help("填入输入框")
    }

    /// 领域胶囊：一行放下五个领域，点一下把该领域的示例填进输入框。
    func domainChip(_ domain: CapabilityDomain) -> some View {
        let current = domain.id == currentDomainID
        let hovered = hoveredID == "domain-\(domain.id)"
        return Button {
            if let example = domain.examples.first {
                insert(example)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: domain.icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(domain.title)
                    .font(.system(size: 10.5, weight: current ? .semibold : .medium))
            }
            .foregroundStyle(current ? Color.accentColor : Color.primary.opacity(0.78))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(current
                            ? Color.accentColor.opacity(0.12)
                            : Color.primary.opacity(hovered ? 0.07 : 0.04),
                        in: Capsule())
            .overlay(
                Capsule()
                    .stroke(current ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.06),
                            lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredID = inside ? "domain-\(domain.id)" : nil
            }
        }
        .help("填入「\(domain.examples.first ?? domain.tagline)」")
    }

    /// 深度场景卡：标题 + 一句说明 + 可直接执行的完整指令。
    func deepScenarioCard(_ item: DeepScenario) -> some View {
        let hovered = hoveredID == item.id
        return Button {
            insert(item.prompt)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(hovered ? 0.22 : 0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: item.icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(hovered ? Color.accentColor : Color.secondary.opacity(0.45))
                    }
                    Text(item.detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        Image(systemName: "quote.opening")
                            .font(.system(size: 7))
                        Text(item.prompt)
                            .font(.system(size: 9.5))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.accentColor.opacity(0.08), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(hovered ? 0.075 : 0.04),
                        in: RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous)
                    .stroke(Color.accentColor.opacity(hovered ? 0.26 : 0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredID = inside ? item.id : nil
            }
        }
        .help("填入输入框")
    }

    /// 首页顶部的小统计：领域数 / 工具数 / 需要确认的写操作数。
    func heroStat(icon: String, value: String, detail: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                Text(detail)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .overlay(Capsule().stroke(Color.accentColor.opacity(0.10), lineWidth: 1))
    }

    func welcomeSectionHeader(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    /// 跨源统一检索：一次问遍六个来源，是单个模块卡片装不下的能力。
    var unifiedSearchBanner: some View {
        let hovered = hoveredID == "unified-search"
        let prompt = "在全部来源里一起搜「海边」，把每个来源的结果都列出来"
        return Button {
            insert(prompt)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.accentColor.opacity(hovered ? 0.22 : 0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: "magnifyingglass.circle.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("跨源统一检索")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("一次问遍图库、网盘、影院、网络影院、网络电视与网络资源，按来源分区返回。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text("试一下")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.10), in: Capsule())
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(hovered ? 0.075 : 0.05),
                        in: RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous)
                    .stroke(Color.accentColor.opacity(hovered ? 0.28 : 0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredID = inside ? "unified-search" : nil
            }
        }
        .help("填入输入框")
    }

    /// 能力领域卡：工具数来自真实注册表，能力名与示例都可直接提问。
    func domainCard(_ domain: CapabilityDomain) -> some View {
        let hovered = hoveredID == domain.id
        let current = domain.id == currentDomainID
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(hovered || current ? 0.20 : 0.13))
                        .frame(width: 30, height: 30)
                    Image(systemName: domain.icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(domain.title)
                            .font(.system(size: 12.5, weight: .semibold))
                        if current {
                            Text("当前")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(domain.tagline)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(domain.actionCount.map { "\($0) 项动作" } ?? "只读")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(hovered || current ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.05), in: Capsule())
            }

            FlexibleTagLayout(spacing: 5) {
                ForEach(domain.abilities, id: \.self) { ability in
                    Text(ability)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }
            }

            VStack(spacing: 5) {
                ForEach(domain.examples, id: \.self) { example in
                    Button {
                        insert(example)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "quote.opening")
                                .font(.system(size: 8))
                            Text(example)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(hovered ? 0.10 : 0.07),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("填入输入框")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(current ? 0.055 : (hovered ? 0.075 : 0.04)),
                    in: RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: settings.cardRadius, style: .continuous)
                .stroke(Color.accentColor.opacity(current ? 0.22 : (hovered ? 0.18 : 0.08)),
                        lineWidth: 1)
        )
        .onHover { inside in
            withAnimation(settings.motion.hover) {
                hoveredID = inside ? domain.id : nil
            }
        }
    }
}
