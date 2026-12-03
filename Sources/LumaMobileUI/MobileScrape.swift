#if os(iOS)
import SwiftUI
import LumaMobileKit

/// 设置里的刮削配置：iOS 原生分组列表，Key 只进钥匙串，下次打开自动回填。
/// 和 mac 是同一把钥匙、同一套键名，三端填过任意一端就能直接回填。
struct MobileScrapeSettingsPage: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast

    @State private var tmdbKey = ""
    @State private var doubanCookie = ""
    @State private var testing = false
    @State private var testResult: String?

    var body: some View {
        List {
            Section {
                SecureField("粘贴 v3 Key，或从钥匙串回填", text: $tmdbKey)
                    .font(.system(size: 14))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack(spacing: 10) {
                    Button {
                        Task { await test() }
                    } label: {
                        Text(testing ? "测试中…" : "测试连接")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(testing)
                    if let testResult {
                        Text(testResult)
                            .font(.system(size: 12))
                            .foregroundStyle(testResult.contains("正常") ? theme.ok : theme.danger)
                    }
                    Spacer()
                }
            } header: {
                HStack {
                    Text("TMDB API Key")
                    Spacer()
                    Text(MobileScrapeConfig.isTMDBConfigured ? "已配置" : "未配置")
                        .foregroundStyle(MobileScrapeConfig.isTMDBConfigured ? theme.ok : theme.text4)
                }
            } footer: {
                Text("详情页的海报、评分、简介与演员表来自这里。密钥只存钥匙串，不上传。")
            }

            Section {
                TextField("粘贴 douban.com 的 Cookie", text: $doubanCookie, axis: .vertical)
                    .font(.system(size: 13))
                    .lineLimit(2...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                HStack {
                    Text("豆瓣登录态（可选）")
                    Spacer()
                    Text(MobileScrapeConfig.isDoubanConfigured ? "已配置" : "未配置")
                        .foregroundStyle(MobileScrapeConfig.isDoubanConfigured ? theme.ok : theme.text4)
                }
            } footer: {
                Text("豆瓣用来补中文评分与简介；不填也能只用 TMDB。")
            }

            Section {
                valueRow("lock.shield", "凭据存在哪", value: "钥匙串")
                valueRow("bolt.fill", "未配置时", value: "快速通道")
            } footer: {
                Text("没配置刮削时详情页不发任何 TMDB / 豆瓣请求，直接用站点自带的数据渲染，加载更快。"
                     + "钥匙串条目与 mac、iPad 同格式（com.baymax.luma.credentials），多端复用。")
            }

            Section {
                Button {
                    MobileScrapeConfig.save(tmdbKey: tmdbKey, doubanCookie: doubanCookie)
                    toast.show("刮削配置已保存到钥匙串")
                } label: {
                    Text("保存到钥匙串")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .listRowBackground(theme.surface)
        .background(theme.bg)
        .navigationTitle("刮削与资料")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // 打开即回填：用户不用重新粘贴。
            tmdbKey = MobileScrapeConfig.tmdbKey
            doubanCookie = MobileScrapeConfig.doubanCookie
        }
    }

    private func valueRow(_ symbol: String, _ title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(theme.text3)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(theme.text)
            Spacer()
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(theme.text4)
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        switch await MobileScrapeConfig.testTMDB(tmdbKey) {
        case .success(let message):
            testResult = message
        case .failure(let error):
            testResult = error.localizedDescription
        }
    }
}
#endif