#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 演员资料缓存：详情页头图一排头像 + 点开的人物页共用同一份结果，同一个人只查一次。
@MainActor
final class MobileTMDBPeople {
    static let shared = MobileTMDBPeople()

    private var people: [String: MobileTMDB.Person?] = [:]
    private var credits: [Int: [MobileTMDB.Credit]] = [:]

    func person(named name: String) async -> MobileTMDB.Person? {
        if let cached = people[name] { return cached }
        let person = await MobileTMDB.person(named: name)
        people[name] = person
        return person
    }

    func credits(personID: Int) async -> [MobileTMDB.Credit] {
        if let cached = credits[personID] { return cached }
        let list = await MobileTMDB.credits(personID: personID)
        credits[personID] = list
        return list
    }
}

/// 轮播横向剧照缓存：同一部片只查一次，在途请求合并，
/// 轮播翻动时不会反复打 TMDB。
@MainActor
final class MobileTMDBBackdrops {
    static let shared = MobileTMDBBackdrops()

    private var cache: [String: String?] = [:]
    private var inflight: [String: Task<String?, Never>] = [:]

    func backdrop(title: String) async -> String? {
        if let cached = cache[title] { return cached }
        if let running = inflight[title] { return await running.value }
        let task = Task { await MobileTMDB.backdrop(title: title) }
        inflight[title] = task
        let url = await task.value
        inflight[title] = nil
        cache[title] = url
        return url
    }
}

/// 头图里的演员头像：TMDB 有照片就用照片，没有就退回名字首字母的圆片。
struct MobilePersonAvatar: View {
    let name: String
    var size: CGFloat = 22
    @Environment(\.phoneTheme) private var theme
    @State private var profileURL: String?

    var body: some View {
        ZStack {
            Circle().fill(theme.accentSoft)
            if let profileURL, !profileURL.isEmpty {
                RemoteArtwork(urlString: profileURL, aspect: 1)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Text(String(name.prefix(1)))
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().stroke(theme.line, lineWidth: 0.5))
        .task(id: name) {
            profileURL = await MobileTMDBPeople.shared.person(named: name)?.profileURL
        }
    }
}

/// 演员页：和详情页一样推进导航栈（左上角返回、可右滑回退），不再从底部弹。
/// 上半页是资料卡（头像、身份、生日、出生地、简介），下半页是全部作品；
/// 点某部作品不跳站点，而是在已接入的影院 / 资源源里聚合搜这部片。
struct MobilePersonPage: View {
    let name: String
    /// 作品点开后的聚合搜索要推到同一个导航栈里。
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @State private var person: MobileTMDB.Person?
    @State private var works: [MobileTMDB.Credit] = []
    @State private var loading = true
    @State private var filter: WorkFilter = .all
    @State private var bioExpanded = false

    private enum WorkFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case movie = "电影"
        case tv = "剧集"

        var id: String { rawValue }
    }

    private var filteredWorks: [MobileTMDB.Credit] {
        switch filter {
        case .all: return works
        case .movie: return works.filter { !$0.isTV }
        case .tv: return works.filter(\.isTV)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                if loading {
                    loadingBlock
                } else if works.isEmpty {
                    emptyBlock
                } else {
                    worksSection
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .background(theme.bg)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: - 资料卡

    private var hero: some View {
        VStack(alignment: .leading, spacing: 13) {
            // 头像是圆片，后面垫一层同色柔光，页面上半部不再是一块死白。
            HStack(alignment: .center, spacing: 14) {
                avatar
                VStack(alignment: .leading, spacing: 6) {
                    Text(person?.name ?? name)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(theme.text)
                        .lineLimit(2)
                    if let facts = factLine {
                        Text(facts)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text3)
                            .lineLimit(2)
                    }
                    HStack(spacing: 6) {
                        if loading {
                            ProgressView().controlSize(.mini).tint(theme.text4)
                            Text("正在读取资料…")
                        } else {
                            Text("\(works.count) 部作品")
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 0)
            }

            if let bio = person?.biography, !bio.isEmpty {
                Text(bio)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                    .lineSpacing(3)
                    .lineLimit(bioExpanded ? nil : 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) { bioExpanded.toggle() }
                    }
            }
        }
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(theme.accent.opacity(theme.isDark ? 0.26 : 0.14))
                .frame(width: 96, height: 96)
                .blur(radius: 20)
            ZStack {
                Circle().fill(theme.accentSoft)
                if let url = person?.profileURL, !url.isEmpty {
                    RemoteArtwork(urlString: url, aspect: 1)
                        .clipShape(Circle())
                } else {
                    Text(String((person?.name ?? name).prefix(1)))
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
            }
            .frame(width: 86, height: 86)
            .overlay(Circle().stroke(theme.line, lineWidth: 0.5))
        }
        .frame(width: 96, height: 96)
    }

    /// 身份 · 生日 · 出生地：只用一行，缺哪项就少哪项。
    private var factLine: String? {
        var parts: [String] = []
        if let role = person?.knownFor, !role.isEmpty { parts.append(role) }
        if let birthday = person?.birthday { parts.append(prettyDate(birthday)) }
        if let place = person?.placeOfBirth, !place.isEmpty { parts.append(place) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func prettyDate(_ raw: String) -> String {
        let parts = raw.split(separator: "-")
        guard parts.count == 3,
              let month = Int(parts[1]), let day = Int(parts[2]) else { return raw }
        return "\(parts[0]) 年 \(month) 月 \(day) 日"
    }

    // MARK: - 作品

    private var worksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("作品")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(1)
                    .foregroundStyle(theme.text4)
                Text("\(filteredWorks.count)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                ForEach(WorkFilter.allCases) { item in
                    filterPill(item)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3),
                      alignment: .leading, spacing: 14) {
                ForEach(filteredWorks) { work in
                    Button {
                        path.append(.aggregate(work.title))
                    } label: {
                        workCard(work)
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
        }
    }

    private func filterPill(_ item: WorkFilter) -> some View {
        let active = filter == item
        return Button {
            guard !active else { return }
            withAnimation(.easeOut(duration: 0.18)) { filter = item }
        } label: {
            Text(item.rawValue)
                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? .white : theme.text2)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background {
                    if active {
                        Capsule().fill(theme.accent)
                    } else {
                        Capsule().fill(theme.surface2)
                    }
                }
                .overlay {
                    if !active { Capsule().stroke(theme.line, lineWidth: 0.5) }
                }
        }
        .buttonStyle(.plain)
    }

    private func workCard(_ work: MobileTMDB.Credit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(theme.surface2)
                if let poster = work.posterURL {
                    RemoteArtwork(urlString: poster, aspect: 2.0 / 3.0)
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.text4)
                }
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            // 右上角一颗「搜」角标：点开是在全部源里找这部片，不是跳单个站点。
            .overlay(alignment: .topTrailing) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(.black.opacity(0.42), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.16), lineWidth: 0.5))
                    .padding(5)
            }

            Text(work.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(subtitle(work))
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
                .lineLimit(1)
        }
    }

    private func subtitle(_ work: MobileTMDB.Credit) -> String {
        var parts: [String] = []
        if let year = work.year { parts.append(String(year)) }
        parts.append(work.isTV ? "剧集" : "电影")
        if let character = work.character, !character.isEmpty {
            parts.append(character)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 状态

    private var loadingBlock: some View {
        VStack(spacing: 10) {
            ProgressView().tint(theme.text3)
            Text("正在读取作品列表…")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    @ViewBuilder
    private var emptyBlock: some View {
        if MobileTMDB.isConfigured {
            PhoneEmptyState(icon: "person.crop.circle.badge.questionmark",
                            title: "没有找到作品",
                            message: "TMDB 里这位演员还没有登记作品。")
                .padding(.top, 10)
        } else {
            PhoneEmptyState(icon: "person.crop.circle.badge.questionmark",
                            title: "还没配置 TMDB",
                            message: "在「我的 › 刮削与资料」里填上 TMDB Key，这里会显示简介与全部作品。")
                .padding(.top, 10)
        }
    }

    private func load() async {
        guard !name.isEmpty else { loading = false; return }
        guard MobileTMDB.isConfigured else { loading = false; return }
        let found = await MobileTMDBPeople.shared.person(named: name)
        person = found
        if let found {
            works = await MobileTMDBPeople.shared.credits(personID: found.id)
        }
        loading = false
    }
}
#endif