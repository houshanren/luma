import Foundation
import LumaDomain

/// `operate` 的一个动作：声明风险、权限、diff、撤销与批量上限。
/// 模块扩展只新增 descriptor，不再新增工具名。
package struct AICommandDescriptor: Sendable, Equatable {
    package let id: String
    package let domain: String
    package let action: String
    package let title: String
    /// 承接执行的旧工具；双轨期间由它保证行为完全一致。
    package let toolName: String
    package let risk: AIRiskLevel
    package let permissions: [String]
    /// 审批卡要展示的字段级差异。
    package let diffFields: [String]
    /// `field_snapshot` / `group_snapshot` / `none`。
    package let undoStrategy: String
    package let batchLimit: Int
    package let availability: [String]
    package let requiresTargets: Bool
    /// 动作必须在 `args` 里提供的键。
    package let requiredArgs: [String]

    package init(id: String,
                 domain: String,
                 action: String,
                 title: String,
                 toolName: String,
                 risk: AIRiskLevel,
                 permissions: [String],
                 diffFields: [String],
                 undoStrategy: String,
                 batchLimit: Int,
                 availability: [String],
                 requiresTargets: Bool = true,
                 requiredArgs: [String] = []) {
        self.id = id
        self.domain = domain
        self.action = action
        self.title = title
        self.toolName = toolName
        self.risk = risk
        self.permissions = permissions
        self.diffFields = diffFields
        self.undoStrategy = undoStrategy
        self.batchLimit = batchLimit
        self.availability = availability
        self.requiresTargets = requiresTargets
        self.requiredArgs = requiredArgs
    }

    package var isNative: Bool { toolName.isEmpty }

    package var jsonObject: [String: Any] {
        [
            "id": id,
            "domain": domain,
            "action": action,
            "title": title,
            "risk": risk.rawValue,
            "permissions": permissions,
            "diff_fields": diffFields,
            "undo": undoStrategy,
            "batch_limit": batchLimit,
            "availability": availability,
            "requires_targets": requiresTargets,
            "required_args": requiredArgs
        ]
    }
}

/// 动作注册表：`operate` 的唯一事实源。
/// 37 个旧写工具全部映射到动作；另外 4 个没有旧工具的动作由能力层直接执行（`isNative`）。
package enum AICommandRegistry {
    // MARK: - 动作清单

    package static let actions: [AICommandDescriptor] = photoActions
        + albumActions
        + folderActions
        + cinemaActions
        + catalogActions
        + tvActions
        + artifactActions
        + appActions
        + libraryActions

    private static let libraryPermissions = ["library"]
    private static let photoPermissions = ["library", "system_library", "cloud"]
    private static let photoLocalPermissions = ["library"]

    private static let photoActions: [AICommandDescriptor] = [
        action("photo", "favorite", title: "收藏 / 取消收藏照片", tool: "set_favorite",
               diff: ["isFavorite"], batch: 2000, availability: ["library", "cinema"],
               required: ["favorite"]),
        action("photo", "rate", title: "设置照片星级", tool: "set_rating",
               diff: ["rating"], batch: 2000, availability: ["library", "cinema"],
               required: ["rating"]),
        action("photo", "flag", title: "设置照片旗标", tool: "set_flag",
               diff: ["flag"], batch: 2000, availability: ["library", "cinema"],
               required: ["flag"]),
        action("photo", "hide", title: "隐藏 / 取消隐藏照片", tool: "set_hidden",
               permissions: ["library", "system_library"],
               diff: ["isHidden"], batch: 2000, availability: ["library"],
               required: ["hidden"]),
        action("photo", "color", title: "设置照片色标", tool: "set_color_label",
               diff: ["colorLabel"], batch: 2000, availability: ["library", "cinema"],
               required: ["label"]),
        action("photo", "keyword.add", title: "给照片添加关键词", tool: "add_keywords",
               diff: ["keywords"], batch: 2000, availability: ["library", "cinema"],
               required: ["keywords"]),
        action("photo", "keyword.remove", title: "从照片移除关键词", tool: "remove_keywords",
               diff: ["keywords"], batch: 2000, availability: ["library", "cinema"],
               required: ["keywords"]),
        action("photo", "title", title: "设置照片标题", tool: "set_title",
               permissions: photoLocalPermissions,
               diff: ["title"], batch: 2000, availability: ["library"],
               required: ["title"]),
        action("photo", "compress", title: "原地压缩照片", tool: "compress_photos",
               risk: .destructive, permissions: photoLocalPermissions,
               diff: ["fileSize"], undo: "none", batch: 200, availability: ["library"]),
        action("photo", "beautify", title: "生成美化副本", tool: "beautify_photos",
               permissions: photoLocalPermissions,
               diff: ["edits"], undo: "none", batch: 500, availability: ["library"]),
        action("photo", "trash", title: "移入最近删除", tool: "trash_photos",
               risk: .destructive, permissions: photoLocalPermissions,
               diff: ["deletedAt"], undo: "group_snapshot", batch: 2000,
               availability: ["library"]),
        action("photo", "restore", title: "从最近删除恢复", tool: "restore_photos",
               permissions: photoLocalPermissions,
               diff: ["deletedAt"], undo: "group_snapshot", batch: 2000,
               availability: ["library"])
    ]

    private static let albumActions: [AICommandDescriptor] = [
        action("album", "create", title: "创建相簿并放入照片", tool: "create_albums",
               permissions: libraryPermissions,
               diff: ["album.photoIDs"], undo: "group_snapshot", batch: 100,
               availability: ["library"], required: ["name"]),
        action("album", "add", title: "把照片加入相簿", tool: "add_photos_to_album",
               permissions: libraryPermissions,
               diff: ["album.photoIDs"], undo: "group_snapshot", batch: 500,
               availability: ["library"]),
        action("album", "remove", title: "把照片移出相簿", tool: "remove_photos_from_album",
               permissions: libraryPermissions,
               diff: ["album.photoIDs"], undo: "group_snapshot", batch: 500,
               availability: ["library"]),
        action("album", "rename", title: "重命名相簿", tool: "rename_album",
               permissions: libraryPermissions,
               diff: ["album.name"], undo: "group_snapshot", batch: 100,
               availability: ["library"], required: ["new_name"]),
        action("album", "move", title: "移动相簿到文件夹", tool: "move_album",
               permissions: libraryPermissions,
               diff: ["album.folderID"], undo: "group_snapshot", batch: 100,
               availability: ["library"]),
        action("album", "delete", title: "删除相簿", tool: "delete_album",
               risk: .destructive, permissions: libraryPermissions,
               diff: ["albums"], undo: "group_snapshot", batch: 100,
               availability: ["library"]),
        action("album", "cover", title: "设置相簿封面", tool: "set_album_cover",
               permissions: libraryPermissions,
               diff: ["album.coverPhotoID"], undo: "group_snapshot", batch: 50,
               availability: ["library"], required: ["photo_id"]),
        action("album", "create_smart", title: "创建智能相簿", tool: "make_smart_album",
               permissions: libraryPermissions,
               diff: ["smartAlbums"], undo: "none", batch: 1,
               availability: ["library"], requiresTargets: false,
               required: ["description"])
    ]

    private static let folderActions: [AICommandDescriptor] = [
        action("folder", "create", title: "新建相簿文件夹", tool: "create_folder",
               permissions: libraryPermissions,
               diff: ["folders"], undo: "group_snapshot", batch: 1,
               availability: ["library"], requiresTargets: false,
               required: ["name"]),
        action("folder", "rename", title: "重命名相簿文件夹", tool: "rename_folder",
               permissions: libraryPermissions,
               diff: ["folder.name"], undo: "group_snapshot", batch: 100,
               availability: ["library"], required: ["new_name"]),
        action("folder", "delete", title: "删除相簿文件夹", tool: "delete_folder",
               risk: .destructive, permissions: libraryPermissions,
               diff: ["folders"], undo: "group_snapshot", batch: 100,
               availability: ["library"])
    ]

    private static let cinemaPermissions = ["cinema", "cloud"]

    private static let cinemaActions: [AICommandDescriptor] = [
        action("cinema", "scrape", title: "刮削影院元数据", tool: "scrape_cinema",
               risk: .destructive, permissions: cinemaPermissions,
               diff: ["cinema.entries"], undo: "group_snapshot", batch: 1,
               availability: ["cinema"], requiresTargets: false),
        action("cinema", "match", title: "手动匹配影院影片", tool: "match_cinema",
               permissions: cinemaPermissions,
               diff: ["cinema.entries"], undo: "group_snapshot", batch: 1000,
               availability: ["cinema"], requiresTargets: false),
        action("cinema", "apply", title: "写回匹配候选", tool: "apply_cinema_match",
               permissions: cinemaPermissions,
               diff: ["cinema.entries"], undo: "group_snapshot", batch: 1000,
               availability: ["cinema"], requiresTargets: false,
               required: ["candidate_id"]),
        action("cinema", "state", title: "修改影院收藏 / 想看 / 评分", tool: "update_cinema_state",
               permissions: cinemaPermissions,
               diff: ["cinema.userState"], undo: "group_snapshot", batch: 2000,
               availability: ["cinema"]),
        action("cinema", "list.manage", title: "管理影院自定义清单", tool: "manage_cinema_list",
               permissions: cinemaPermissions,
               diff: ["cinema.lists"], undo: "group_snapshot", batch: 500,
               availability: ["cinema"], requiresTargets: false,
               required: ["action"]),
        action("cinema", "ignore", title: "忽略影院影片", tool: "ignore_cinema",
               risk: .destructive, permissions: cinemaPermissions,
               diff: ["cinema.ignored"], undo: "group_snapshot", batch: 2000,
               availability: ["cinema"]),
        action("cinema", "restore", title: "恢复被忽略的影院影片", tool: "restore_cinema_ignored",
               permissions: cinemaPermissions,
               diff: ["cinema.ignored"], undo: "group_snapshot", batch: 1,
               availability: ["cinema"], requiresTargets: false),
        action("cinema", "progress", title: "管理影院观看记录", tool: "manage_cinema_progress",
               risk: .destructive, permissions: cinemaPermissions,
               diff: ["cinema.progress"], undo: "group_snapshot", batch: 2000,
               availability: ["cinema"], requiresTargets: false,
               required: ["action"]),
        action("cinema", "intro_skip", title: "设置跳过片头 / 片尾", tool: "set_cinema_intro_skip",
               permissions: cinemaPermissions,
               diff: ["cinema.introMarks"], undo: "group_snapshot", batch: 100,
               availability: ["cinema"]),
        action("cinema", "refresh", title: "刷新影院元数据", tool: "refresh_cinema_metadata",
               risk: .destructive, permissions: cinemaPermissions,
               diff: ["cinema.entries"], undo: "group_snapshot", batch: 1000,
               availability: ["cinema"], requiresTargets: false)
    ]

    private static let catalogActions: [AICommandDescriptor] = [
        action("catalog", "watchlist", title: "加入 / 移出网络资源稍后看", tool: "set_catalog_watchlist",
               permissions: ["catalog"],
               diff: ["catalog.watchlist"], undo: "none", batch: 500,
               availability: ["catalog"], requiresTargets: false),
        action("catalog", "follow", title: "关注网络资源人物 / 片商", tool: "follow_catalog_person",
               permissions: ["catalog"],
               diff: ["catalog.following"], undo: "none", batch: 20,
               availability: ["catalog"], requiresTargets: false,
               required: ["name"])
    ]

    private static let tvActions: [AICommandDescriptor] = [
        action("tv", "favorite", title: "收藏 / 取消收藏电视频道", tool: "favorite_tv_channel",
               permissions: ["tv"],
               diff: ["tv.favorites"], undo: "none", batch: 500,
               availability: ["tv"], required: ["favorite"]),
        action("tv", "cleanup", title: "清洗电视频道表", tool: "cleanup_tv_channels",
               permissions: ["tv"],
               diff: ["tv.channels"], undo: "none", batch: 1,
               availability: ["tv"], requiresTargets: false),
        AICommandDescriptor(id: "tv.source.add",
                            domain: "tv",
                            action: "source.add",
                            title: "添加一个 M3U 电视源",
                            toolName: "",
                            risk: .reversible,
                            permissions: ["tv", "network"],
                            diffFields: ["tv.sources"],
                            undoStrategy: "none",
                            batchLimit: 5,
                            availability: ["tv"],
                            requiresTargets: false,
                            requiredArgs: ["url"])
    ]

    // MARK: - 能力层原生动作（没有旧工具）

    /// 成果物只删记录，不动相簿与文件；风险低，但仍走审批。
    private static let artifactActions: [AICommandDescriptor] = [
        AICommandDescriptor(id: "artifact.remove",
                            domain: "artifact",
                            action: "remove",
                            title: "删除成果物记录",
                            toolName: "",
                            risk: .reversible,
                            permissions: libraryPermissions,
                            diffFields: ["artifact.removed"],
                            undoStrategy: "none",
                            batchLimit: 20,
                            availability: ["library"],
                            requiresTargets: true)
    ]

    /// 只允许白名单键，值在能力层校验；凭据、AI 权限与分析参数不在允许范围。
    private static let appActions: [AICommandDescriptor] = [
        AICommandDescriptor(id: "app.setting.set",
                            domain: "app",
                            action: "setting.set",
                            title: "修改外观 / 网格 / 播放偏好",
                            toolName: "",
                            risk: .reversible,
                            permissions: ["app"],
                            diffFields: ["app.setting"],
                            undoStrategy: "field_snapshot",
                            batchLimit: 1,
                            availability: ["library", "cinema", "tv"],
                            requiresTargets: false,
                            requiredArgs: ["key", "value"]),
        AICommandDescriptor(id: "app.export.run",
                            domain: "app",
                            action: "export.run",
                            title: "导出照片 / 视频到文件夹",
                            toolName: "",
                            risk: .reversible,
                            permissions: ["app", "library"],
                            diffFields: ["export.files"],
                            undoStrategy: "none",
                            batchLimit: 200,
                            availability: ["library", "cinema"],
                            requiresTargets: true),
        AICommandDescriptor(id: "app.share.create",
                            domain: "app",
                            action: "share.create",
                            title: "生成可分享的本地文件包",
                            toolName: "",
                            risk: .reversible,
                            permissions: ["app", "library"],
                            diffFields: ["share.files"],
                            undoStrategy: "none",
                            batchLimit: 20,
                            availability: ["library", "cinema"],
                            requiresTargets: true,
                            requiredArgs: ["title"])
    ]

    /// 切换图库是会话级重建：必须显式指到已知图库，且当前没有导入 / 体检。
    private static let libraryActions: [AICommandDescriptor] = [
        AICommandDescriptor(id: "library.switch",
                            domain: "library",
                            action: "switch",
                            title: "切换当前图库",
                            toolName: "",
                            risk: .destructive,
                            permissions: libraryPermissions,
                            diffFields: ["library.current"],
                            undoStrategy: "none",
                            batchLimit: 1,
                            availability: ["library"],
                            requiresTargets: true),
        AICommandDescriptor(id: "library.import",
                            domain: "library",
                            action: "import",
                            title: "接入一个已有图库",
                            toolName: "",
                            risk: .reversible,
                            permissions: libraryPermissions,
                            diffFields: ["library.known"],
                            undoStrategy: "none",
                            batchLimit: 1,
                            availability: ["library"],
                            requiresTargets: false,
                            requiredArgs: ["path"]),
        // 唯一会把外部内容写进图库的动作：下载图片再入库。
        // 风险按可逆写处理，审批策略由设置里的「写操作审批」决定。
        AICommandDescriptor(id: "library.save_images",
                            domain: "library",
                            action: "save_images",
                            title: "下载网络图片到图库",
                            toolName: "",
                            risk: .reversible,
                            permissions: ["library", "network"],
                            diffFields: ["library.photos"],
                            undoStrategy: "none",
                            batchLimit: 12,
                            availability: ["library"],
                            requiresTargets: false,
                            requiredArgs: ["urls"])
    ]

    private static func action(_ domain: String,
                               _ action: String,
                               title: String,
                               tool: String,
                               risk: AIRiskLevel = .reversible,
                               permissions: [String]? = nil,
                               diff: [String],
                               undo: String = "field_snapshot",
                               batch: Int,
                               availability: [String],
                               requiresTargets: Bool = true,
                               required: [String] = []) -> AICommandDescriptor {
        AICommandDescriptor(id: "\(domain).\(action)",
                            domain: domain,
                            action: action,
                            title: title,
                            toolName: tool,
                            risk: risk,
                            permissions: permissions ?? (domain == "photo" ? photoPermissions : ["library"]),
                            diffFields: diff,
                            undoStrategy: undo,
                            batchLimit: batch,
                            availability: availability,
                            requiresTargets: requiresTargets,
                            requiredArgs: required)
    }

    // MARK: - 查询

    package static var domains: [String] {
        Array(Set(actions.map(\.domain))).sorted()
    }

    package static func descriptor(domain: String, action: String) -> AICommandDescriptor? {
        let id = "\(domain).\(action)"
        return actions.first { $0.id == id }
    }

    package static func descriptor(id: String) -> AICommandDescriptor? {
        actions.first { $0.id == id }
    }

    package static func actions(domain: String) -> [AICommandDescriptor] {
        actions.filter { $0.domain == domain }
    }

    /// 该动作是否没有撤销策略；动作不存在时返回 false，避免误标。
    package static func isIrreversible(domain: String, action: String) -> Bool {
        descriptor(domain: domain, action: action)?.undoStrategy == "none"
    }

    /// 旧工具名反查：一对多时，只有全部动作都不可撤销才算不可撤销。
    package static func isIrreversible(toolName: String) -> Bool {
        let matches = actions.filter { $0.toolName == toolName }
        return !matches.isEmpty && matches.allSatisfy { $0.undoStrategy == "none" }
    }

    /// 动作的真实风险：少数旧工具按 `args.action` 细分。
    package static func risk(_ descriptor: AICommandDescriptor,
                             args: [String: Any]) -> AIRiskLevel {
        if descriptor.id == "cinema.list.manage" {
            let action = (args["action"] as? String) ?? ""
            return (action == "delete" || action == "clear_items") ? .destructive : .reversible
        }
        return descriptor.risk
    }

    // MARK: - ref 翻译

    /// 把 ref 形态的 target 还原成旧工具使用的裸 ID。
    package static func strippedTarget(_ raw: String) -> String {
        guard let ref = AIRef(rawValue: raw) else { return raw }
        switch ref.kind {
        case .photo, .album, .folder, .channel, .smartAlbum, .tvSource, .catalogSource, .cinemaList:
            return ref.components.first ?? raw
        case .cinema, .series, .catalog, .networkCinema:
            return ref.components.last ?? raw
        default:
            return raw
        }
    }

    /// `cinema:<scope>/<entry>`、`series:<scope>/<id>` 里的作用域。
    package static func cinemaScope(in targets: [String]) -> String? {
        for raw in targets {
            guard let ref = AIRef(rawValue: raw),
                  ref.kind == .cinema || ref.kind == .series,
                  ref.components.count == 2 else { continue }
            return ref.components[0]
        }
        return nil
    }

    /// `catalog:<sourceUUID>/<item>` 里的源 ID。
    package static func catalogSource(in targets: [String]) -> String? {
        for raw in targets {
            guard let ref = AIRef(rawValue: raw),
                  ref.kind == .catalog,
                  ref.components.count == 2 else { continue }
            return ref.components[0]
        }
        return nil
    }

    /// 校验并翻译成旧工具参数；缺目标或必填参数时返回 nil。
    package static func legacyArguments(_ descriptor: AICommandDescriptor,
                                        targets: [String],
                                        args: [String: Any]) -> [String: Any]? {
        let ids = targets.map(strippedTarget)
        if descriptor.requiresTargets, ids.isEmpty { return nil }
        for key in descriptor.requiredArgs where args[key] == nil { return nil }
        if ids.count > descriptor.batchLimit { return nil }

        switch descriptor.id {
        // MARK: 照片字段
        case "photo.favorite":
            return ["photo_ids": ids, "favorite": args["favorite"] ?? true]
        case "photo.rate":
            return ["photo_ids": ids, "rating": args["rating"] ?? 0]
        case "photo.flag":
            return ["photo_ids": ids, "flag": args["flag"] ?? "none"]
        case "photo.hide":
            return ["photo_ids": ids, "hidden": args["hidden"] ?? true]
        case "photo.color":
            return ["photo_ids": ids, "label": args["label"] ?? "none"]
        case "photo.keyword.add":
            return ["photo_ids": ids, "keywords": args["keywords"] ?? []]
        case "photo.keyword.remove":
            return ["photo_ids": ids, "keywords": args["keywords"] ?? []]
        case "photo.title":
            return ["photo_ids": ids, "title": args["title"] ?? ""]
        case "photo.compress":
            var legacy: [String: Any] = ["photo_ids": ids]
            copy(["mode", "quality", "max_dimension", "format", "keep_backup"],
                 from: args, to: &legacy)
            return legacy
        case "photo.beautify":
            var legacy: [String: Any] = ["photo_ids": ids]
            copy(["strength"], from: args, to: &legacy)
            return legacy
        case "photo.trash", "photo.restore":
            return ["photo_ids": ids]

        // MARK: 相簿
        case "album.create":
            guard let name = args["name"] as? String else { return nil }
            var spec: [String: Any] = ["name": name, "photo_ids": ids]
            if let folderID = args["folder_id"] as? String {
                spec["folder_id"] = strippedTarget(folderID)
            }
            if let folderName = args["folder_name"] as? String {
                spec["folder_name"] = folderName
            }
            return ["albums": [spec]]
        case "album.add", "album.remove":
            var legacy: [String: Any] = ["photo_ids": ids]
            if let albumID = args["album_id"] as? String {
                legacy["album_id"] = strippedTarget(albumID)
            }
            if let albumName = args["album_name"] as? String {
                legacy["album_name"] = albumName
            }
            guard legacy["album_id"] != nil || legacy["album_name"] != nil else { return nil }
            return legacy
        case "album.rename", "album.delete", "album.move", "album.cover":
            var legacy = albumReference(ids, args: args)
            guard !legacy.isEmpty else { return nil }
            switch descriptor.id {
            case "album.rename":
                legacy["new_name"] = args["new_name"] ?? ""
            case "album.move":
                if let folderID = args["folder_id"] as? String {
                    legacy["folder_id"] = strippedTarget(folderID)
                }
                if let folderName = args["folder_name"] as? String {
                    legacy["folder_name"] = folderName
                }
            case "album.cover":
                guard let photoID = args["photo_id"] as? String else { return nil }
                legacy["photo_id"] = strippedTarget(photoID)
            default:
                break
            }
            return legacy
        case "album.create_smart":
            var legacy: [String: Any] = ["description": args["description"] ?? ""]
            if let name = args["name"] as? String { legacy["name"] = name }
            return legacy

        // MARK: 文件夹
        case "folder.create":
            var legacy: [String: Any] = ["name": args["name"] ?? ""]
            if let parentID = args["parent_id"] as? String {
                legacy["parent_id"] = strippedTarget(parentID)
            }
            if let parentName = args["parent_name"] as? String {
                legacy["parent_name"] = parentName
            }
            return legacy
        case "folder.rename", "folder.delete":
            guard var legacy = folderArguments(ids, args: args) else { return nil }
            if descriptor.id == "folder.rename" {
                legacy["new_name"] = args["new_name"] ?? ""
            }
            return legacy

        // MARK: 影院
        case "cinema.scrape":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args, includeTargets: false)
            copy(["folder", "force"], from: args, to: &legacy)
            return legacy
        case "cinema.match":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args, includeTargets: false)
            if let target = args["target"] as? String {
                legacy["target"] = target
            } else if let first = ids.first {
                legacy["target"] = first
            }
            copy(["query", "is_tv", "year", "limit"], from: args, to: &legacy)
            return legacy
        case "cinema.apply":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args, includeTargets: false)
            if !ids.isEmpty { legacy["photo_ids"] = ids }
            copy(["candidate_id", "folder", "season", "episodes"], from: args, to: &legacy)
            return legacy
        case "cinema.state":
            guard args["favorite"] != nil || args["watchlist"] != nil || args["rating"] != nil else {
                return nil
            }
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args)
            copy(["favorite", "watchlist", "rating"], from: args, to: &legacy)
            return legacy
        case "cinema.list.manage":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args)
            copy(["action", "list_id", "list_name", "name"], from: args, to: &legacy)
            if let listID = legacy["list_id"] as? String {
                legacy["list_id"] = strippedTarget(listID)
            }
            if let action = legacy["action"] as? String,
               action == "add" || action == "remove",
               ids.isEmpty {
                return nil
            }
            return legacy
        case "cinema.ignore":
            return cinemaArguments(ids, rawTargets: targets, args: args)
        case "cinema.restore":
            return cinemaArguments([], rawTargets: targets, args: args, includeTargets: false)
        case "cinema.progress":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args)
            copy(["action"], from: args, to: &legacy)
            if let action = legacy["action"] as? String, action == "remove", ids.isEmpty {
                return nil
            }
            return legacy
        case "cinema.intro_skip":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args)
            copy(["intro_seconds", "outro_seconds", "per_episode", "clear"], from: args, to: &legacy)
            return legacy
        case "cinema.refresh":
            var legacy = cinemaArguments(ids, rawTargets: targets, args: args)
            copy(["mode", "force", "limit"], from: args, to: &legacy)
            return legacy

        // MARK: 网络资源
        case "catalog.watchlist":
            var legacy: [String: Any] = ["favorite": args["favorite"] ?? true]
            if let refs = args["refs"] as? [String], !refs.isEmpty {
                legacy["refs"] = refs
                return legacy
            }
            if let source = args["source_id"] as? String {
                legacy["source_id"] = source
            } else if let source = catalogSource(in: targets) {
                legacy["source_id"] = source
            }
            let itemIDs = (args["item_ids"] as? [String]).flatMap { $0.isEmpty ? nil : $0 } ?? ids
            guard legacy["source_id"] != nil, !itemIDs.isEmpty else { return nil }
            legacy["item_ids"] = itemIDs
            return legacy
        case "catalog.follow":
            var legacy: [String: Any] = ["name": args["name"] ?? ""]
            copy(["role", "source"], from: args, to: &legacy)
            return legacy

        // MARK: 网络电视
        case "tv.favorite":
            var legacy: [String: Any] = ["targets": ids, "favorite": args["favorite"] ?? true]
            copy(["source"], from: args, to: &legacy)
            return legacy
        case "tv.cleanup":
            var legacy: [String: Any] = [:]
            copy(["source"], from: args, to: &legacy)
            return legacy

        // MARK: 能力层原生动作
        case "artifact.remove", "app.setting.set", "app.export.run", "app.share.create",
             "library.switch", "library.import", "library.save_images":
            var payload = args
            if !targets.isEmpty { payload["targets"] = targets }
            return payload

        default:
            return nil
        }
    }

    // MARK: - 翻译辅助

    /// 相簿引用：优先 `args.album_id`，否则用 targets（相簿 ref）里的第一项。
    private static func albumReference(_ ids: [String], args: [String: Any]) -> [String: Any] {
        var legacy: [String: Any] = [:]
        if let albumID = args["album_id"] as? String {
            legacy["album_id"] = strippedTarget(albumID)
        } else if let first = ids.first {
            legacy["album_id"] = first
        }
        if let albumName = args["album_name"] as? String {
            legacy["album_name"] = albumName
        }
        return legacy
    }

    /// 文件夹引用：优先 `args.folder_id`，其次 `args.folder_name`，最后用 targets（文件夹 ref）里的第一项。
    private static func folderArguments(_ ids: [String], args: [String: Any]) -> [String: Any]? {
        var legacy: [String: Any] = [:]
        if let folderID = args["folder_id"] as? String {
            legacy["folder_id"] = strippedTarget(folderID)
        } else if let first = ids.first {
            legacy["folder_id"] = first
        }
        if let folderName = args["folder_name"] as? String {
            legacy["folder_name"] = folderName
        }
        guard legacy["folder_id"] != nil || legacy["folder_name"] != nil else { return nil }
        return legacy
    }

    /// 影院参数：targets 只在需要时放进 `targets`，作用域从 ref 或 `args.scope` 取。
    private static func cinemaArguments(_ ids: [String],
                                        rawTargets: [String],
                                        args: [String: Any],
                                        includeTargets: Bool = true) -> [String: Any] {
        var legacy: [String: Any] = [:]
        if includeTargets, !ids.isEmpty { legacy["targets"] = ids }
        if let scope = args["scope"] as? String, !scope.isEmpty {
            legacy["scope"] = scope
        } else if let scope = cinemaScope(in: rawTargets) {
            legacy["scope"] = scope
        }
        return legacy
    }

    private static func copy(_ keys: [String],
                             from args: [String: Any],
                             to legacy: inout [String: Any]) {
        for key in keys where args[key] != nil {
            legacy[key] = args[key]
        }
    }
}
