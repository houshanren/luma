import Foundation
import LumaDomain

enum HostSkillInstallError: Error {
    case missingBaseURL
    case missingPlaylist
}

/// 把技能码解出来的源写进主机模型。
///
/// 去重口径：网页源按「站点 host + 名称」，电视源按播放列表地址。
/// 同一份技能码重复落地不会产生重复条目。
@MainActor
struct HostSkillSourceInstaller {

    let catalog: CatalogBrowserModel
    let television: IPTVBrowserModel

    /// 返回 true 表示新增，false 表示已存在被跳过。
    func install(_ config: SkillSourceConfig) throws -> Bool {
        switch config.kind {
        case .cinema, .catalog:
            return try installCatalogSource(config)
        case .television:
            return try installPlaylist(config)
        }
    }

    // MARK: - 影院 / 资源站

    private func installCatalogSource(_ config: SkillSourceConfig) throws -> Bool {
        let baseURL = (config.baseURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseURL.isEmpty else { throw HostSkillInstallError.missingBaseURL }

        let host = (URLComponents(string: baseURL)?.host ?? baseURL).lowercased()
        let exists = catalog.sources.contains { source in
            source.host == host && source.name == config.name
        }
        guard !exists else { return false }

        let provider = CatalogProviderKind(rawValue: config.provider ?? "") ?? .maccms
        let source = CatalogSource(
            name: config.name,
            kind: provider,
            baseURL: baseURL,
            apiBase: config.apiBase,
            addressPageURL: config.addressPageURL,
            userAgent: config.userAgent ?? "",
            referer: config.referer ?? "",
            cookie: config.cookie,
            artworkKey: config.artworkKey,
            artworkIV: config.artworkIV,
            allowsInsecureTLS: config.allowsInsecureTLS,
            categories: [],
            isEnabled: config.isEnabled
        )
        catalog.addSource(source)
        return true
    }

    // MARK: - 网络电视

    private func installPlaylist(_ config: SkillSourceConfig) throws -> Bool {
        let urlString = (config.playlistURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let inline = (config.inlinePlaylist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlString.isEmpty || !inline.isEmpty else {
            throw HostSkillInstallError.missingPlaylist
        }

        if !urlString.isEmpty,
           television.playlists.contains(where: { $0.urlString == urlString }) {
            return false
        }

        let region = TVRegion(rawValue: config.region ?? "") ?? .mainland
        var playlist = TVPlaylist(id: UUID(),
                                  name: config.name,
                                  urlString: urlString,
                                  region: region,
                                  isEnabled: config.isEnabled,
                                  epgURLString: config.epgURL)
        if !inline.isEmpty {
            playlist.inlinePlaylist = inline
        }
        television.playlists.append(playlist)
        television.persistPlaylists()
        return true
    }
}