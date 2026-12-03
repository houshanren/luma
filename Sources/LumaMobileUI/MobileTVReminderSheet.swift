#if os(iOS)
import SwiftUI
import LumaMobileKit

/// 电视提醒中心：预约、追剧、赛事关注三件事都收在同一张卡里。
///
/// iPhone 上没有「录制」，所以这里只做本地通知：到点提醒，点通知直接看直播，
/// 已结束且源支持回看的直接进回看。
struct MobileTVReminderSheet: View {
    /// 当前节目单里的节目，用来给「追剧」与「关注赛事」批量排提醒。
    var refs: [MobileTVProgramRef]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast

    @State private var reminder = MobileTVReminders.shared
    @State private var keyword = ""
    @FocusState private var focused: Bool

    private var upcoming: [MobileTVScheduledReminder] { reminder.upcoming }

    var body: some View {
        PhoneSheet(title: "电视提醒",
                   subtitle: "到点本地通知 · 不用主机在线") {
            upcomingSection
            subscriptionSection
            followSection
        } footer: {
            AnyView(
                Text("通知由系统发送；关掉「设置 › 通知 › 拾光」后预约仍然保留，只是不再提醒。")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                    .multilineTextAlignment(.center)
            )
        }
    }

    // MARK: - 即将开始

    @ViewBuilder
    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("即将开始", trailing: "\(upcoming.count) 条")
            if upcoming.isEmpty {
                Text("还没有预约。在节目单里点「预约」，或给关注的赛事一键排提醒。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .padding(.vertical, 6)
            } else {
                ForEach(upcoming) { item in
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(dayText(item.start))
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(theme.accent)
                            Text(item.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                            Text("\(item.channelName) · \(clock(item.start))\(item.catchUpAvailable ? " · 可回看" : "")")
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.text4)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Button {
                            reminder.cancel(programID: item.programID)
                        } label: {
                            Text("取消")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.text3)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(theme.surface2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(theme.line).frame(height: 0.5)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: - 追剧

    private var subscriptionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader("我的追剧", trailing: "\(reminder.subscriptions.count) 个")
            if reminder.subscriptions.isEmpty {
                Text("在节目行上点书签，同名节目未来 7 天的播出会自动排 3 场提醒。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .padding(.vertical, 4)
            } else {
                TVReminderFlowChips(items: reminder.subscriptions.map(\.title)) { title in
                    if let subscription = reminder.subscriptions.first(where: { $0.title == title }) {
                        reminder.removeSubscription(subscription)
                        toast.show("已取消追《\(title)》")
                    }
                }
            }
        }
        .padding(.top, 14)
    }

    // MARK: - 赛事关注

    private var followSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("关注赛事", trailing: "\(reminder.sportFollows.count) 个")
            HStack(spacing: 8) {
                TextField("球队或联赛，例如 湖人 / 英超", text: $keyword)
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
                Button {
                    toast.show(reminder.toggleSportFollow(keyword))
                    keyword = ""
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 34, height: 34)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }
            if !reminder.sportFollows.isEmpty {
                TVReminderFlowChips(items: reminder.sportFollows) { word in
                    reminder.removeSportFollow(word)
                }
                Button {
                    Task { toast.show(await reminder.remindFollowedSports(in: refs)) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bell.badge")
                            .font(.system(size: 11))
                        Text("为关注赛事排提醒")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(theme.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 14)
    }

    // MARK: - 组件

    private func sectionHeader(_ title: String, trailing: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text2)
            Text(trailing)
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
            Spacer()
        }
    }

    private func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if calendar.isDateInToday(date) {
            formatter.dateFormat = "今天 HH:mm"
        } else if calendar.isDateInTomorrow(date) {
            formatter.dateFormat = "明天 HH:mm"
        } else {
            formatter.dateFormat = "M月d日 HH:mm"
        }
        return formatter.string(from: date)
    }

    private func clock(_ date: Date) -> String {
        MobileTVReminders.clock(date)
    }
}

/// 一行可以换行的胶囊：追剧与关注词都用它。
private struct TVReminderFlowChips: View {
    let items: [String]
    var onRemove: (String) -> Void
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { item in
                        Button { onRemove(item) } label: {
                            HStack(spacing: 4) {
                                Text(item)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.text2)
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(theme.text4)
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(theme.surface2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// 按估算宽度折行：每个字约 11pt，胶囊左右内边距 20，间距 6。
    private var rows: [[String]] {
        var result: [[String]] = []
        var current: [String] = []
        var width: CGFloat = 0
        let limit: CGFloat = 300
        for item in items {
            let itemWidth = CGFloat(item.count) * 11 + 26
            if width + itemWidth > limit, !current.isEmpty {
                result.append(current)
                current = []
                width = 0
            }
            current.append(item)
            width += itemWidth
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
#endif