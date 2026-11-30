import Foundation
import LumaAI
import LumaDomain

extension LibraryStore {
    /// 网络资源 / 网络影院 / 网盘 / 电视四个模块的真实数据回归。
    ///
    /// 与 `runAIRefAudit` 的区别：ref 审计允许 `no_sample`，这里要求每个模块至少有一个
    /// 真实样本，并且逐项走一遍 `get` / `search`，把「源接上了但能力拿不到数据」挡在发布前。
    /// 只读；不写图库、不改来源配置。
    func runAIModuleAudit() async -> [String: Any] {
        var report: [String: Any] = [:]
        var errors: [String] = []

        // MARK: 网盘
        var cloud: [String: Any] = [
            "mounts": cloudModel.mounts.count,
            "files": cloudModel.photos.count,
            "folders": cloudModel.folders.count
        ]
        if let mount = cloudModel.mounts.first {
            cloud["get_mount_ok"] = await moduleAuditGetOK([AIRef.cloudMount(mount.id).rawValue])
        } else {
            errors.append("网盘没有挂载点")
        }
        if let photo = cloudModel.photos.first,
           let mountID = photo.cloudMountID,
           let path = photo.cloudPath, !path.isEmpty {
            cloud["get_file_ok"] = await moduleAuditGetOK([AIRef.cloudFile(mount: mountID, path: path).rawValue])
        } else {
            errors.append("网盘没有文件样本")
        }
        if cloudModel.mounts.count == 1,
           let mount = cloudModel.mounts.first,
           let folder = cloudModel.folders.first {
            cloud["get_folder_ok"] = await moduleAuditGetOK([AIRef.cloudFolder(mount: mount.id,
                                                                              path: folder.path).rawValue])
        }
        report["cloud"] = cloud

        // MARK: 网络资源
        let resourceSources = catalogModel.sources(in: .networkResource)
        var catalog: [String: Any] = [
            "sources": resourceSources.count,
            "items": catalogModel.items.count
        ]
        if let source = resourceSources.first, let item = catalogModel.items.first {
            let ref = AIRef.catalog(source: source.id, item: item.id).rawValue
            catalog["sample_ref"] = ref
            catalog["get_ok"] = await moduleAuditGetOK([ref])
        } else {
            errors.append("网络资源没有条目样本")
        }
        let catalogSearch = await searchCapability([
            "sources": ["catalog"],
            "query": catalogModel.items.first?.title ?? "",
            "limit": 3,
            "response_format": "brief"
        ])
        catalog["search_ok"] = Self.aiCapabilityObject(catalogSearch.json)?["ok"] as? Bool ?? false
        report["catalog"] = catalog

        // MARK: 网络影院
        let cinemaSources = catalogModel.sources(in: .networkCinema)
        var networkCinema: [String: Any] = ["sources": cinemaSources.count]
        if let source = cinemaSources.first {
            let ref = AIRef.networkCinemaSource(source.id).rawValue
            networkCinema["source_ref"] = ref
            networkCinema["get_source_ok"] = await moduleAuditGetOK([ref])
        } else {
            errors.append("网络影院没有来源")
        }
        let cinemaSearch = await searchCapability([
            "sources": ["network_cinema"],
            "query": "电影",
            "limit": 3,
            "response_format": "brief"
        ])
        networkCinema["search_ok"] = Self.aiCapabilityObject(cinemaSearch.json)?["ok"] as? Bool ?? false
        report["network_cinema"] = networkCinema

        // MARK: 电视
        var tv: [String: Any] = [
            "playlists": tvModel.playlists.count,
            "channels": tvModel.channels.count
        ]
        if let channel = tvModel.channels.first {
            tv["get_channel_ok"] = await moduleAuditGetOK([AIRef.channel(channel.id).rawValue])
            let programs = tvModel.programs(on: Date(), for: channel)
            tv["programs"] = programs.count
            if let program = programs.first {
                tv["get_program_ok"] = await moduleAuditGetOK([
                    AIRef.program(channel: channel.id, start: program.start).rawValue
                ])
            }
        } else {
            errors.append("电视没有频道样本")
        }
        report["tv"] = tv

        report["errors"] = errors
        report["generated_at"] = AIRef.timestamp(Date())
        return report
    }

    private func moduleAuditGetOK(_ refs: [String]) async -> Bool {
        let execution = await executeAITool(AIToolCall(
            id: UUID().uuidString,
            name: "get",
            arguments: Self.aiCapabilityJSON([
                "refs": refs,
                "response_format": "brief"
            ])
        ))
        guard let object = Self.aiCapabilityObject(execution.json) else { return false }
        return object["ok"] as? Bool ?? false
    }
}
