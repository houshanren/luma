import Foundation
import LumaAI
import LumaContentCore
import LumaDomain

extension LibraryStore {
    /// 当前图库的 Ref 解析入口。resolver 只读，不触发扫描或写操作。
    var aiRefResolver: AIEntityResolverRegistry {
        AIEntityResolverRegistry([LibraryAIRefResolver(store: self)])
    }
}

/// 把现有 Store 的稳定 ID 投影成统一实体卡片。
/// 第一批覆盖 8 类高频实体：photo / album / folder / cinema / series / catalog / channel / program。
@MainActor
private struct LibraryAIRefResolver: AIEntityResolver {
    unowned let store: LibraryStore

    var kinds: Set<AIRefKind> { Set(AIRefKind.allCases.filter(\.isEntity)) }

    func resolve(_ ref: AIRef) -> AIEntityResolution {
        switch ref.kind {
        case .photo: return resolvePhoto(ref)
        case .album: return resolveAlbum(ref)
        case .folder: return resolveFolder(ref)
        case .person: return resolvePerson(ref)
        case .place: return resolvePlace(ref)
        case .scene: return resolveScene(ref)
        case .cinema: return resolveCinema(ref)
        case .series: return resolveSeries(ref)
        case .cinemaScope: return resolveCinemaScope(ref)
        case .cinemaList: return resolveCinemaList(ref)
        case .catalog: return resolveCatalogItem(ref, kind: .catalog, domain: nil)
        case .networkCinema: return resolveCatalogItem(ref, kind: .networkCinema, domain: .networkCinema)
        case .catalogSource: return resolveCatalogSource(ref, domain: nil)
        case .networkCinemaSource: return resolveCatalogSource(ref, domain: .networkCinema)
        case .catalogPerson: return resolveCatalogPerson(ref)
        case .channel: return resolveChannel(ref)
        case .program: return resolveProgram(ref)
        case .tvSource: return resolveTVSource(ref)
        case .smartAlbum: return resolveSmartAlbum(ref)
        case .trip: return resolveTrip(ref)
        case .memory: return resolveMemory(ref)
        case .cloudMount: return resolveCloudMount(ref)
        case .cloudFile: return resolveCloudEntry(ref, folder: false)
        case .cloudFolder: return resolveCloudEntry(ref, folder: true)
        case .artifact: return resolveArtifact(ref)
        case .task: return resolveTask(ref)
        case .plan: return resolvePlan(ref)
        case .note: return resolveNote(ref)
        case .schedule: return resolveSchedule(ref)
        case .job: return resolveJob(ref)
        case .session: return resolveSession(ref)
        case .library: return resolveLibrary(ref)
        case .url, .result: return .notFound(.unsupportedKind(ref.kind))
        }
    }

    // MARK: - 照片 / 视频

    private func resolvePhoto(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "photo ref 需要单个 UUID"))
        }
        guard let photo = store.anyPhoto(id: id) else {
            return .notFound(.stale(ref, hint: "照片可能已被删除或不在当前图库；先 search 再 get"))
        }

        var badges: [String] = []
        if photo.isVideo { badges.append("视频") }
        if photo.isLivePhoto { badges.append("实况") }
        if photo.isRAWFile { badges.append("RAW") }
        if photo.isFavorite { badges.append("已收藏") }
        if photo.isHidden { badges.append("已隐藏") }

        var meta: [String: String] = [
            "id": photo.id.uuidString,
            "kind": photo.kind.rawValue,
            "source": photo.source?.rawValue ?? "local",
            "width": String(photo.pixelWidth),
            "height": String(photo.pixelHeight)
        ]
        if let place = photo.placePOI ?? photo.placeCity {
            meta["place"] = place
        }
        if let camera = photo.model ?? photo.make {
            meta["camera"] = camera
        }
        if let duration = photo.duration {
            meta["duration"] = String(format: "%.1f", duration)
        }
        if let rating = photo.rating, rating > 0 {
            meta["rating"] = String(rating)
        }

        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .photo,
            title: photo.displayTitle,
            subtitle: photoSubtitle(photo),
            badges: badges,
            meta: meta,
            playable: photo.isVideo,
            source: photo.source?.rawValue ?? "local",
            details: photoDetails(photo)
        ))
    }

    /// 照片的富字段：只读缓存与已加载关系，不跑清晰度 / 美化 / ffprobe。
    /// 取不到的字段统一写进 `analysis.missing`，不补默认值。
    private func photoDetails(_ photo: PhotoItem) -> [String: AIJSONValue] {
        let analysis = store.analysisIndex[photo.id]
            ?? store.cloudModel.analysis[photo.id]
            ?? store.systemAnalysisIndex[photo.id]
        let labels = analysis?.labels.sorted() ?? []
        let tags = store.photoTagTitles(for: photo)
        let scenes = store.sceneTitles(for: photo)
        let ocr = store.ocrText(for: photo.id)
        let landmark = store.landmarkName(for: photo)
        let peopleNames = store.personNames(for: photo.id).map(\.name)
        let event = LibraryStore.savedEventTriples()[photo.id]

        var missing: [String: AIJSONValue] = [
            "sharpness": .string("requires_scan"),
            "beauty": .string("requires_scan"),
            "vector": .string("not_loaded")
        ]
        if analysis == nil { missing["analysis"] = .string("not_analyzed") }
        if ocr == nil { missing["ocr"] = .string("no_text") }
        if photo.isVideo { missing["probe"] = .string("probe_required") }
        if photo.isCloud { missing["cloud_exif"] = .string("not_read") }

        var analysisObject: [String: AIJSONValue] = [
            "state": .string(analysis == nil ? "not_analyzed" : "ready"),
            "labels": .strings(labels),
            "tags": .strings(tags),
            "scenes": .strings(scenes),
            "ocr_text": .optionalString(ocr.map { String($0.prefix(500)) }),
            "ocr_truncated": .bool((ocr?.count ?? 0) > 500),
            "landmark": .optionalString(landmark),
            "people": .array(peopleNames.map { name in
                var item: [String: AIJSONValue] = ["name": .string(name)]
                if let personRef = personRef(named: name) {
                    item["ref"] = .string(personRef)
                }
                return .object(item)
            }),
            "missing": .object(missing)
        ]
        if analysis?.labels.contains(PhotoTagCatalog.sentinel) == true {
            analysisObject["version"] = .string(PhotoTagCatalog.sentinel)
        }
        if let event {
            analysisObject["event"] = .object([
                "activity": .string(event.activity),
                "participants": .string(event.participants),
                "setting": .string(event.setting),
                "confidence": .number(event.confidence),
                "persisted": .bool(true)
            ])
        } else {
            analysisObject["event"] = .null
        }

        var camera: [String: AIJSONValue] = [:]
        if let make = photo.make { camera["make"] = .string(make) }
        if let model = photo.model { camera["model"] = .string(model) }
        if let lens = photo.lens { camera["lens"] = .string(lens) }
        if let focalLength = photo.focalLength { camera["focal_length"] = .string(focalLength) }
        if let aperture = photo.aperture { camera["aperture"] = .string(aperture) }
        if let shutterSpeed = photo.shutterSpeed { camera["shutter_speed"] = .string(shutterSpeed) }
        if let iso = photo.iso { camera["iso"] = .string(iso) }

        var location: [String: AIJSONValue] = [:]
        if let latitude = photo.latitude { location["latitude"] = .number(latitude) }
        if let longitude = photo.longitude { location["longitude"] = .number(longitude) }
        if let country = photo.placeCountry { location["country"] = .string(country) }
        if let province = photo.placeProvince { location["province"] = .string(province) }
        if let city = photo.placeCity { location["city"] = .string(city) }
        if let district = photo.placeDistrict { location["district"] = .string(district) }
        if let poi = photo.placePOI { location["poi"] = .string(poi) }
        if let landmark { location["landmark"] = .string(landmark) }

        let facts: [String: AIJSONValue] = [
            "captured_at": .string(AIRef.timestamp(photo.capturedAt)),
            "added_at": .string(AIRef.timestamp(photo.addedAt)),
            "width": .integer(photo.pixelWidth),
            "height": .integer(photo.pixelHeight),
            "size_bytes": .integer(Int(clamping: photo.fileSize)),
            "duration": .optionalNumber(photo.duration),
            "rotation": .optionalInt(photo.rotation),
            "kind": .string(photo.kind.rawValue),
            "is_video": .bool(photo.isVideo),
            "is_live_photo": .bool(photo.isLivePhoto),
            "is_burst": .bool(photo.isBurstItem),
            "is_raw": .bool(photo.isRAWFile),
            "is_animated": .bool(photo.isAnimated),
            "is_spatial": .bool(photo.isSpatial),
            "is_portrait_capture": .bool(photo.isPortraitCapture),
            "content_hash": .optionalString(photo.contentHash),
            "perceptual_hash": .optionalString(photo.perceptualHash.map { String($0) }),
            "edit_version": .integer(photo.editVersion),
            "has_edits": .bool(photo.hasEdits),
            "camera": .object(camera),
            "location": .object(location)
        ]

        let state: [String: AIJSONValue] = [
            "favorite": .bool(photo.isFavorite),
            "hidden": .bool(photo.isHidden),
            "deleted": .bool(photo.deletedAt != nil),
            "rating": .optionalInt(photo.rating),
            "flag": .optionalString(photo.flag?.rawValue),
            "color_label": .optionalString(photo.colorLabel?.rawValue),
            "keywords": .strings(photo.keywords ?? []),
            "title": .optionalString(photo.title)
        ]

        let albumRefs: [AIJSONValue] = store.albums
            .filter { $0.photoIDs.contains(photo.id) }
            .map { album in
                .object(["ref": .string(AIRef.album(album.id).rawValue),
                         "title": .string(album.name)])
            }
        let folderIDs = Set(store.albums
            .filter { $0.photoIDs.contains(photo.id) }
            .compactMap(\.folderID))
        let folderRefs: [AIJSONValue] = store.folders
            .filter { folderIDs.contains($0.id) }
            .map { folder in
                .object(["ref": .string(AIRef.folder(folder.id).rawValue),
                         "title": .string(folder.name)])
            }

        var insights: [String: AIJSONValue] = [:]
        if let place = store.placeClusters.first(where: {
            $0.title == photo.placePOI || $0.title == photo.placeCity || $0.title == photo.placeDistrict
        }) {
            insights["place"] = .string(AIRef.place(place.id).rawValue)
        } else {
            insights["place"] = .null
        }
        insights["trip"] = .null
        insights["missing"] = .object(["trip": .string("not_indexed")])

        return [
            "facts": .object(facts),
            "state": .object(state),
            "relations": .object([
                "albums": .array(albumRefs),
                "folders": .array(folderRefs),
                "people": .array(peopleNames.map { name in
                    var item: [String: AIJSONValue] = ["name": .string(name)]
                    if let personRef = personRef(named: name) {
                        item["ref"] = .string(personRef)
                    }
                    return .object(item)
                })
            ]),
            "permissions": .object([
                "read_only": .bool(photo.isReadOnly),
                "source": .string(photo.source?.rawValue ?? "local")
            ]),
            "playback": .object([
                "playable": .bool(photo.isVideo),
                "probe_required": .bool(photo.isVideo)
            ]),
            "provenance": .object([
                "source": .string(photo.source?.rawValue ?? "local"),
                "added_at": .string(AIRef.timestamp(photo.addedAt)),
                "cloud_mount": .optionalString(photo.cloudMountID?.uuidString),
                "cloud_path": .optionalString(photo.cloudPath)
            ]),
            "analysis": .object(analysisObject),
            "insights": .object(insights)
        ]
    }

    private func personRef(named name: String) -> String? {
        if let person = store.localPeople.first(where: { $0.name == name }) {
            return AIRef.person(person.id.uuidString).rawValue
        }
        if let person = store.cloudPeople.first(where: { $0.name == name }) {
            return AIRef.person(person.id.uuidString).rawValue
        }
        if let person = store.systemPeople.first(where: { $0.name == name }) {
            return AIRef.person(String(person.id)).rawValue
        }
        return nil
    }

    private func photoSubtitle(_ photo: PhotoItem) -> String {
        var parts = [Self.dayFormatter.string(from: photo.capturedAt)]
        if let poi = photo.placePOI, !poi.isEmpty {
            parts.append(poi)
        } else if let city = photo.placeCity, !city.isEmpty {
            parts.append(city)
        }
        if photo.isVideo {
            parts.append("视频")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 相簿 / 文件夹

    private func resolveAlbum(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "album ref 需要单个 UUID"))
        }
        guard let album = store.albums.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "相簿可能已被删除；先 search 或 list_albums"))
        }
        var meta: [String: String] = [
            "id": album.id.uuidString,
            "count": String(album.photoIDs.count),
            "created_at": Self.dayFormatter.string(from: album.createdAt)
        ]
        if let folderID = album.folderID {
            meta["folder_id"] = folderID.uuidString
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .album,
            title: album.name,
            subtitle: "\(album.photoIDs.count) 张",
            meta: meta
        ))
    }

    private func resolveFolder(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "folder ref 需要单个 UUID"))
        }
        guard let folder = store.folders.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "文件夹可能已被删除；先 search 或 list_folders"))
        }
        let albumCount = store.albums.filter { $0.folderID == id }.count
        var meta: [String: String] = [
            "id": folder.id.uuidString,
            "albums": String(albumCount)
        ]
        if let parentID = folder.parentID {
            meta["parent_id"] = parentID.uuidString
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .folder,
            title: folder.name,
            subtitle: "\(albumCount) 个相簿",
            meta: meta
        ))
    }

    // MARK: - 人物 / 场景

    private func resolvePerson(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1 else {
            return .notFound(.invalidRef(ref.rawValue, reason: "person ref 需要单个 ID"))
        }
        let token = ref.components[0]
        if let id = UUID(uuidString: token) {
            if let person = store.localPeople.first(where: { $0.id == id }) {
                return personCard(ref, name: person.name,
                                  count: person.assetIDs.count,
                                  faceCount: person.faceCount,
                                  isPet: false, scope: "local")
            }
            if let person = store.cloudPeople.first(where: { $0.id == id }) {
                return personCard(ref, name: person.name,
                                  count: person.assetIDs.count,
                                  faceCount: nil,
                                  isPet: false, scope: "cloud")
            }
        }
        if let person = store.systemPeople.first(where: { String($0.id) == token }) {
            return personCard(ref, name: person.name,
                              count: person.assetIDs.count,
                              faceCount: nil,
                              isPet: person.isPet, scope: "system")
        }
        return .notFound(.stale(ref, hint: "人物可能已重新聚类；先 list_people"))
    }

    private func personCard(_ ref: AIRef, name: String, count: Int,
                            faceCount: Int?, isPet: Bool, scope: String) -> AIEntityResolution {
        var meta: [String: String] = ["photos": String(count), "scope": scope]
        if let faceCount { meta["faces"] = String(faceCount) }
        if isPet { meta["pet"] = "true" }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .person,
            title: name,
            subtitle: "\(count) 张",
            meta: meta,
            source: scope
        ))
    }

    private func resolveScene(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1,
              let category = SceneCatalog.categories.first(where: { $0.id == ref.components[0] }) else {
            return .notFound(.stale(ref, hint: "场景已随标签目录更新；先 search"))
        }
        let count = store.sceneCounts[category.title] ?? 0
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .scene,
            title: category.title,
            subtitle: "\(count) 张",
            meta: ["id": category.id, "photos": String(count)],
            source: "analysis"
        ))
    }

    // MARK: - 影院作用域 / 清单

    private func resolveCinemaScope(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1,
              let scope = Self.cinemaScope(from: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "cinema_scope ref 需要 local 或 mount-UUID"))
        }
        let count = store.cinemaIndexes[scope]?.count ?? 0
        let title: String
        switch scope {
        case .local:
            title = "本地影院"
        case .mount(let id):
            title = store.cloudModel.mounts.first { $0.id == id }?.name ?? "网盘影院"
        case .allMounts:
            title = "全部存储影院"
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .cinemaScope,
            title: title,
            subtitle: "\(count) 个视频",
            meta: ["scope": Self.cinemaScopeToken(scope), "entries": String(count)],
            source: "cinema"
        ))
    }

    private func resolveCinemaList(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "cinema_list ref 需要单个 UUID"))
        }
        guard let list = store.cinemaLists.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "片单可能已删除；先 list_cinema_lists"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .cinemaList,
            title: list.name,
            subtitle: "\(list.count) 项",
            meta: ["id": list.id.uuidString,
                   "count": String(list.count),
                   "created_at": Self.dayFormatter.string(from: list.createdAt)],
            source: "cinema"
        ))
    }

    // MARK: - 智能相簿 / 旅行 / 回忆

    private func resolveSmartAlbum(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "smart_album ref 需要单个 UUID"))
        }
        guard let album = store.smartAlbums.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "智能相簿可能已删除；先 search"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .smartAlbum,
            title: album.name,
            subtitle: album.summary,
            meta: ["id": album.id.uuidString,
                   "rules": String(album.rules.count),
                   "match_all": album.matchAll ? "true" : "false"],
            source: "library"
        ))
    }

    private func resolveTrip(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1 else {
            return .notFound(.invalidRef(ref.rawValue, reason: "trip ref 需要单个 ID"))
        }
        guard let trip = store.trips.first(where: { $0.id == ref.components[0] }) else {
            return .notFound(.stale(ref, hint: "旅行可能因照片变化而重新识别；先 list_trips"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .trip,
            title: trip.title,
            subtitle: trip.subtitle,
            meta: ["id": trip.id,
                   "days": String(trip.dayCount),
                   "places": String(trip.placeCount),
                   "photos": String(trip.photos.count)],
            playable: true,
            source: "library"
        ))
    }

    private func resolveMemory(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1 else {
            return .notFound(.invalidRef(ref.rawValue, reason: "memory ref 需要单个 ID"))
        }
        guard let memory = store.memories.first(where: { $0.id == ref.components[0] }) else {
            return .notFound(.stale(ref, hint: "回忆可能因照片变化而重新生成；先 search"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .memory,
            title: memory.title,
            subtitle: memory.subtitle,
            meta: ["id": memory.id,
                   "kind": memory.kind.rawValue,
                   "photos": String(memory.photos.count)],
            playable: true,
            source: "library"
        ))
    }

    // MARK: - 网络资源源 / 电视源 / 网盘挂载

    private func resolveCatalogSource(_ ref: AIRef, domain: CatalogDomain?) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "catalog_source ref 需要单个 UUID"))
        }
        guard let source = store.catalogModel.sources.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "资源源可能已删除；先 list_catalog_sources"))
        }
        if let domain, source.domain != domain {
            return .notFound(.stale(ref, hint: "这个源属于\(source.domain.title)，不是\(domain.title)"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: ref.kind,
            title: source.name,
            subtitle: source.host,
            meta: ["id": source.id.uuidString,
                   "kind": source.kind.rawValue,
                   "domain": source.domain.rawValue,
                   "enabled": source.isEnabled ? "true" : "false"],
            source: "catalog"
        ))
    }

    private func resolveTVSource(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "tv_source ref 需要单个 UUID"))
        }
        guard let playlist = store.tvModel.playlists.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "电视源可能已删除；先 list_tv_sources"))
        }
        var meta: [String: String] = [
            "id": playlist.id.uuidString,
            "region": playlist.region.rawValue,
            "enabled": playlist.isEnabled ? "true" : "false"
        ]
        if let channels = playlist.lastChannelCount { meta["channels"] = String(channels) }
        if let latency = playlist.lastLatencyMilliseconds { meta["latency_ms"] = String(latency) }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .tvSource,
            title: playlist.name,
            subtitle: playlist.region.rawValue,
            meta: meta,
            source: "tv"
        ))
    }

    private func resolveCloudMount(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "cloud_mount ref 需要单个 UUID"))
        }
        guard let mount = store.cloudModel.mounts.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "网盘挂载可能已删除；先列出网络存储"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .cloudMount,
            title: mount.name,
            subtitle: mount.kind.rawValue,
            meta: ["id": mount.id.uuidString,
                   "kind": mount.kind.rawValue,
                   "created_at": Self.dayFormatter.string(from: mount.createdAt),
                   "scan_all": mount.scanAll ? "true" : "false"],
            source: "cloud",
            details: cloudMountDetails(mount)
        ))
    }

    /// 网盘挂载的富字段：接入配置 + 索引完整度。只读已落库的状态。
    private func cloudMountDetails(_ mount: CloudMount) -> [String: AIJSONValue] {
        var facts: [String: AIJSONValue] = [
            "name": .string(mount.name),
            "kind": .string(mount.kind.rawValue),
            "auth_mode": .string(mount.authMode.rawValue),
            "scan_all": .bool(mount.scanAll),
            "trust_self_signed": .bool(mount.trustSelfSigned),
            "created_at": .string(AIRef.timestamp(mount.createdAt)),
            "scope_roots": .strings(mount.scopeRoots.map(\.path)),
            "excluded_roots": .strings(mount.excludedRoots.map(\.path))
        ]
        if !mount.baseURL.isEmpty { facts["base_url"] = .string(mount.baseURL) }
        if let drive = mount.remoteDriveID { facts["remote_drive_id"] = .string(drive) }
        if !mount.lastPath.isEmpty { facts["last_path"] = .string(mount.lastPath) }

        var state: [String: AIJSONValue]
        if let index = store.cloudIndexStates()[mount.id] {
            state = [
                "indexed": .bool(true),
                "folders": .integer(index.folderCount),
                "media": .integer(index.mediaCount),
                "complete": .bool(index.complete),
                "truncated": .bool(index.truncated),
                "path_version": .integer(index.pathVersion),
                "updated_at": .string(AIRef.timestamp(index.updatedAt))
            ]
            if let deepScanAt = store.cloudDeepScanDate(mount.id) {
                state["deep_scan_at"] = .string(AIRef.timestamp(deepScanAt))
            }
        } else {
            state = [
                "indexed": .bool(false),
                "missing": .string("not_indexed")
            ]
        }

        return [
            "facts": .object(facts),
            "state": .object(state),
            "provenance": .object(["source": .string("cloud")])
        ]
    }

    private func resolveLibrary(_ ref: AIRef) -> AIEntityResolution {
        if ref.components == ["current"] {
            return .found(AIEntityCard(
                ref: ref.rawValue,
                kind: .library,
                title: "当前图库",
                subtitle: "\(store.photos.count) 项 · \(store.albums.count) 个相簿 · \(store.folders.count) 个文件夹",
                meta: ["photos": String(store.photos.count),
                       "albums": String(store.albums.count),
                       "folders": String(store.folders.count)],
                source: "local"
            ))
        }
        guard let pair = store.aiLibraryEntries().first(where: { $0.ref == ref.rawValue }) else {
            return .notFound(.invalidRef(
                ref.rawValue,
                reason: "library ref 只支持 library:current 或 search(kinds=[library]) 返回的 ref"
            ))
        }
        let entry = pair.entry
        var meta: [String: String] = [
            "name": entry.name,
            "is_current": entry.isCurrent ? "true" : "false",
            "is_default": entry.isDefault ? "true" : "false"
        ]
        if let modified = entry.modifiedAt {
            meta["modified_at"] = ISO8601DateFormatter().string(from: modified)
        }
        let subtitle = entry.isCurrent
            ? "当前图库 · 用 get(library:current) 看计数"
            : "已记录的图库 · 切换后才能读取内容"
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .library,
            title: entry.name,
            subtitle: subtitle,
            meta: meta,
            source: "system"
        ))
    }

    // MARK: - 地点 / 资源人物 / 网盘条目

    private func resolvePlace(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1 else {
            return .notFound(.invalidRef(ref.rawValue, reason: "place ref 需要单个 ID 或地名"))
        }
        let token = ref.components[0]
        guard let place = store.placeClusters.first(where: { $0.id == token || $0.title == token }) else {
            return .notFound(.stale(ref, hint: "地点可能随照片或地名解析变化；先 search"))
        }
        var meta: [String: String] = [
            "id": place.id,
            "group": place.group,
            "photos": String(place.count),
            "latitude": String(format: "%.5f", place.latitude),
            "longitude": String(format: "%.5f", place.longitude)
        ]
        if let subtitle = place.subtitle, !subtitle.isEmpty { meta["subtitle"] = subtitle }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .place,
            title: place.title,
            subtitle: place.subtitle ?? "\(place.count) 张",
            meta: meta,
            source: "library"
        ))
    }

    private func resolveCatalogPerson(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1 else {
            return .notFound(.invalidRef(ref.rawValue, reason: "catalog_person ref 需要单个 ID"))
        }
        let id = ref.components[0]
        let model = store.catalogModel
        let person = model.followedPeople.first { $0.id == id }
            ?? (model.followedProfile?.id == id ? model.followedProfile : nil)
        guard let person else {
            return .notFound(.stale(ref, hint: "关注记录可能已变更；先 list_catalog_following"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .catalogPerson,
            title: person.name,
            subtitle: person.role,
            meta: ["id": person.id,
                   "source_id": person.sourceID.uuidString,
                   "new_count": String(person.newCount),
                   "seen": String(person.seenIDs.count)],
            source: "catalog"
        ))
    }

    private func resolveCloudEntry(_ ref: AIRef, folder: Bool) -> AIEntityResolution {
        guard ref.components.count == 2,
              let mountID = UUID(uuidString: ref.components[0]),
              store.cloudModel.mounts.contains(where: { $0.id == mountID }) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "cloud ref 需要 挂载 UUID/路径"))
        }
        let path = ref.components[1]
        if folder {
            guard let entry = store.cloudModel.folders.first(where: { $0.path == path }) else {
                return .notFound(.stale(ref, hint: "文件夹不在当前浏览目录；先在网络存储里打开它"))
            }
            return .found(AIEntityCard(
                ref: ref.rawValue,
                kind: .cloudFolder,
                title: entry.name,
                subtitle: path,
                meta: ["path": entry.path,
                       "mount_id": mountID.uuidString],
                source: "cloud"
            ))
        }
        guard let photo = store.cloudModel.photos.first(where: { $0.cloudPath == path }) else {
            return .notFound(.stale(ref, hint: "文件不在当前浏览目录；先在网络存储里打开它"))
        }
        var meta: [String: String] = [
            "path": path,
            "mount_id": mountID.uuidString,
            "size": String(photo.fileSize)
        ]
        if let restricted = photo.cloudRestricted { meta["restricted"] = restricted ? "true" : "false" }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .cloudFile,
            title: photo.displayTitle,
            subtitle: photo.isVideo ? "视频" : "图片",
            meta: meta,
            playable: photo.isVideo,
            source: "cloud"
        ))
    }

    // MARK: - 助手元对象 / 播放会话

    private func resolveArtifact(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "artifact ref 需要单个 UUID"))
        }
        guard let artifact = store.aiArtifacts.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "成果物可能已清除；先查看任务中心"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .artifact,
            title: artifact.title,
            subtitle: artifact.kind.title,
            meta: ["id": artifact.id.uuidString,
                   "kind": artifact.kind.rawValue,
                   "count": String(artifact.count),
                   "detail": artifact.detail],
            source: "ai",
            details: artifactDetails(artifact)
        ))
    }

    /// 成果物的富字段：数量、成员与目标相簿（成员最多返回 50 个，其余标截断）。
    private func artifactDetails(_ artifact: AIArtifact) -> [String: AIJSONValue] {
        let limit = 50
        var facts: [String: AIJSONValue] = [
            "kind": .string(artifact.kind.rawValue),
            "title": .string(artifact.title),
            "detail": .string(artifact.detail),
            "count": .integer(artifact.count),
            "created_at": .string(AIRef.timestamp(artifact.createdAt))
        ]
        if artifact.photoIDs.count > limit {
            facts["members_truncated"] = .bool(true)
        }
        var relations: [String: AIJSONValue] = [
            "photos": .array(artifact.photoIDs.prefix(limit).map {
                .string(AIRef.photo($0).rawValue)
            })
        ]
        if let albumID = artifact.albumID {
            relations["album"] = .string(AIRef.album(albumID).rawValue)
        }
        return [
            "facts": .object(facts),
            "relations": .object(relations),
            "provenance": .object(["source": .string("ai")])
        ]
    }

    private func resolveTask(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "task ref 需要单个 UUID"))
        }
        guard let task = store.aiTaskRecords.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "任务记录只在本次运行内保留；先查看任务中心"))
        }
        var meta: [String: String] = [
            "id": task.id.uuidString,
            "status": task.status.rawValue,
            "steps": String(task.toolSteps),
            "background": task.isBackground ? "true" : "false",
            "started_at": AIRef.timestamp(task.startedAt)
        ]
        if let finishedAt = task.finishedAt { meta["finished_at"] = AIRef.timestamp(finishedAt) }
        if let error = task.errorText, !error.isEmpty { meta["error"] = error }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .task,
            title: task.title,
            subtitle: task.status.title,
            meta: meta,
            source: "ai",
            details: taskDetails(task)
        ))
    }

    /// 任务记录的富字段：耗时、工具步数、token 与审批 / 撤销埋点。
    private func taskDetails(_ task: AITaskRecord) -> [String: AIJSONValue] {
        var facts: [String: AIJSONValue] = [
            "status": .string(task.status.rawValue),
            "started_at": .string(AIRef.timestamp(task.startedAt)),
            "tool_steps": .integer(task.toolSteps),
            "background": .bool(task.isBackground),
            "approvals": .integer(task.approvalCount),
            "undo_entries": .integer(task.undoEntries),
            "tokens": .object([
                "prompt": .integer(task.promptTokens),
                "completion": .integer(task.completionTokens),
                "total": .integer(task.totalTokens)
            ])
        ]
        if !task.model.isEmpty { facts["model"] = .string(task.model) }
        if let finishedAt = task.finishedAt {
            facts["finished_at"] = .string(AIRef.timestamp(finishedAt))
        }
        if let duration = task.duration {
            facts["duration_seconds"] = .number(duration)
        }
        if let firstTokenMs = task.firstTokenMs {
            facts["first_token_ms"] = .integer(firstTokenMs)
        }
        if let error = task.errorText, !error.isEmpty {
            facts["error"] = .string(error)
        }
        return [
            "facts": .object(facts),
            "provenance": .object(["source": .string("ai")])
        ]
    }

    private func resolvePlan(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "plan ref 需要单个 UUID"))
        }
        guard let plan = store.aiPendingPlan, plan.id == id else {
            return .notFound(.stale(ref, hint: "计划已批准、取消或过期；没有待确认计划"))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .plan,
            title: plan.summary,
            subtitle: plan.status.rawValue,
            meta: ["id": plan.id.uuidString,
                   "steps": String(plan.steps.count),
                   "write_steps": String(plan.writeStepCount),
                   "risk": plan.highestRisk.rawValue],
            source: "ai",
            details: planDetails(plan)
        ))
    }

    /// 计划的富字段：逐步列出做了什么、用什么工具、风险多大。
    private func planDetails(_ plan: AIPlan) -> [String: AIJSONValue] {
        let facts: [String: AIJSONValue] = [
            "summary": .string(plan.summary),
            "status": .string(plan.status.rawValue),
            "created_at": .string(AIRef.timestamp(plan.createdAt)),
            "steps": .array(plan.steps.map { step in
                var item: [String: AIJSONValue] = [
                    "title": .string(step.title),
                    "detail": .string(step.detail),
                    "risk": .string(step.risk.rawValue)
                ]
                if let tool = step.tool { item["tool"] = .string(tool) }
                return .object(item)
            }),
            "write_steps": .integer(plan.writeStepCount),
            "highest_risk": .string(plan.highestRisk.rawValue)
        ]
        return [
            "facts": .object(facts),
            "provenance": .object(["source": .string("ai")])
        ]
    }

    private func resolveNote(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "note ref 需要单个 UUID"))
        }
        guard let note = store.aiMemories.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "长期偏好可能已删除；先查看助手记忆"))
        }
        let title = note.text.count > 80 ? String(note.text.prefix(80)) + "…" : note.text
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .note,
            title: title,
            subtitle: note.isEnabled ? "长期偏好 · 生效中" : "长期偏好 · 已停用",
            meta: ["id": note.id.uuidString,
                   "enabled": note.isEnabled ? "true" : "false",
                   "updated_at": AIRef.timestamp(note.updatedAt)],
            source: "ai",
            details: [
                "facts": .object([
                    "text": .string(note.text),
                    "enabled": .bool(note.isEnabled),
                    "created_at": .string(AIRef.timestamp(note.createdAt)),
                    "updated_at": .string(AIRef.timestamp(note.updatedAt))
                ]),
                "provenance": .object(["source": .string("ai")])
            ]
        ))
    }

    private func resolveSchedule(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "schedule ref 需要单个 UUID"))
        }
        guard let schedule = store.aiSchedules.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "定时任务可能已删除；先查看助手定时任务"))
        }
        var meta: [String: String] = [
            "id": schedule.id.uuidString,
            "enabled": schedule.isEnabled ? "true" : "false",
            "last_status": schedule.lastStatus
        ]
        if let nextRunAt = schedule.nextRunAt { meta["next_run_at"] = AIRef.timestamp(nextRunAt) }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .schedule,
            title: schedule.title,
            subtitle: schedule.prompt,
            meta: meta,
            source: "ai",
            details: scheduleDetails(schedule)
        ))
    }

    /// 定时任务的富字段：周期、触发时间与最近一次结果。
    private func scheduleDetails(_ schedule: AIScheduledTask) -> [String: AIJSONValue] {
        var facts: [String: AIJSONValue] = [
            "title": .string(schedule.title),
            "prompt": .string(schedule.prompt),
            "cadence": .string(schedule.cadence.rawValue),
            "hour": .integer(schedule.hour),
            "minute": .integer(schedule.minute),
            "enabled": .bool(schedule.isEnabled),
            "last_status": .string(schedule.lastStatus)
        ]
        if schedule.cadence == .weekly {
            facts["weekday"] = .integer(schedule.weekday)
        }
        if let lastRunAt = schedule.lastRunAt {
            facts["last_run_at"] = .string(AIRef.timestamp(lastRunAt))
        }
        if let nextRunAt = schedule.nextRunAt {
            facts["next_run_at"] = .string(AIRef.timestamp(nextRunAt))
        }
        return [
            "facts": .object(facts),
            "provenance": .object(["source": .string("ai")])
        ]
    }

    private func resolveJob(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "job ref 需要单个 UUID"))
        }
        guard let job = store.sourceJobHistory.first(where: { $0.id == id }) else {
            return .notFound(.stale(ref, hint: "后台任务记录可能已归档；先查看任务中心"))
        }
        var meta: [String: String] = [
            "id": job.id.uuidString,
            "kind": job.kind.rawValue,
            "phase": job.phase.rawValue,
            "completed": String(job.completed),
            "updated_at": AIRef.timestamp(job.updatedAt)
        ]
        if let total = job.total { meta["total"] = String(total) }
        if let message = job.message, !message.isEmpty { meta["message"] = message }
        if let startedAt = job.startedAt { meta["started_at"] = AIRef.timestamp(startedAt) }
        if let finishedAt = job.finishedAt { meta["finished_at"] = AIRef.timestamp(finishedAt) }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .job,
            title: job.title ?? job.kind.title,
            subtitle: job.phase.rawValue,
            meta: meta,
            source: "job",
            details: jobDetails(job)
        ))
    }

    /// 后台任务的富字段：进度、可取消性与错误信息。
    private func jobDetails(_ job: JobProgress) -> [String: AIJSONValue] {
        var facts: [String: AIJSONValue] = [
            "kind": .string(job.kind.rawValue),
            "phase": .string(job.phase.rawValue),
            "completed": .integer(job.completed),
            "cancellable": .bool(job.isCancellable),
            "updated_at": .string(AIRef.timestamp(job.updatedAt)),
            "source": .string(job.sourceID.rawValue)
        ]
        if let title = job.title, !title.isEmpty { facts["title"] = .string(title) }
        if let total = job.total { facts["total"] = .integer(total) }
        if let fraction = job.fractionValue { facts["fraction"] = .number(fraction) }
        if let message = job.message, !message.isEmpty { facts["message"] = .string(message) }
        if let startedAt = job.startedAt { facts["started_at"] = .string(AIRef.timestamp(startedAt)) }
        if let finishedAt = job.finishedAt { facts["finished_at"] = .string(AIRef.timestamp(finishedAt)) }
        return [
            "facts": .object(facts),
            "provenance": .object(["source": .string("job")])
        ]
    }

    private func resolveSession(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components == ["current"] else {
            return .notFound(.invalidRef(ref.rawValue, reason: "session ref 目前只支持 session:current"))
        }
        guard let viewerID = store.viewerID,
              let photo = store.anyPhoto(id: viewerID) else {
            return .notFound(.stale(ref, hint: "当前没有打开的查看器或播放会话"))
        }
        let player = store.viewerModel.videoPlayer
        var meta: [String: String] = [
            "id": "current",
            "photo_id": photo.id.uuidString,
            "playing": player.isPlaying ? "true" : "false",
            "current_time": String(format: "%.1f", player.currentTime),
            "speed": String(format: "%.2f", player.speed)
        ]
        if player.duration > 0 {
            meta["duration"] = String(format: "%.1f", player.duration)
        }
        var facts: [String: AIJSONValue] = [
            "photo_id": .string(photo.id.uuidString),
            "playing": .bool(player.isPlaying),
            "current_time": .number(player.currentTime),
            "speed": .number(player.speed),
            // 播放探测只在播放器界面里，不落库；这里如实说明拿不到。
            "probe": .string("not_persisted")
        ]
        if player.duration > 0 {
            facts["duration"] = .number(player.duration)
            let percent = min(1, max(0, player.currentTime / player.duration))
            facts["percent"] = .integer(Int((percent * 100).rounded()))
        }
        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .session,
            title: photo.displayTitle,
            subtitle: player.isPlaying ? "播放中" : "已暂停",
            meta: meta,
            playable: photo.isVideo,
            source: "player",
            details: [
                "facts": .object(facts),
                "relations": .object([
                    "photo": .string(AIRef.photo(photo.id).rawValue)
                ]),
                "playback": .object([
                    "playable": .bool(photo.isVideo),
                    "playing": .bool(player.isPlaying),
                    "current_time": .number(player.currentTime),
                    "speed": .number(player.speed)
                ]),
                "provenance": .object(["source": .string("player")])
            ]
        ))
    }

    // MARK: - 影院

    private func resolveCinema(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 2,
              let scope = Self.cinemaScope(from: ref.components[0]),
              let id = UUID(uuidString: ref.components[1]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "cinema ref 需要 scope/条目 UUID"))
        }
        let entry = store.cinemaIndexes[scope]?[id]
            ?? store.cinemaIndexes.values.lazy.compactMap { $0[id] }.first
        guard let entry else {
            return .notFound(.stale(ref, hint: "影院条目可能已重新刮削或不在当前图库；先 search_cinema_library"))
        }

        var badges: [String] = [entry.matched ? "已识别" : "未识别"]
        badges.append(entry.kind == .movie ? "电影" : "剧集")
        if let rating = entry.rating {
            badges.append(String(format: "%.1f", rating))
        }

        var meta: [String: String] = [
            "id": entry.id.uuidString,
            "scope": Self.cinemaScopeToken(scope),
            "kind": entry.kind.rawValue,
            "matched": entry.matched ? "true" : "false",
            "photo_id": entry.file.photoID.uuidString
        ]
        if let year = entry.year { meta["year"] = String(year) }
        if let season = entry.season { meta["season"] = String(season) }
        if let episode = entry.episode { meta["episode"] = String(episode) }
        if let runtime = entry.runtime { meta["runtime"] = String(runtime) }

        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .cinema,
            title: entry.title,
            subtitle: cinemaSubtitle(entry),
            badges: badges,
            meta: meta,
            playable: true,
            source: "cinema",
            details: cinemaDetails(entry, scope: scope)
        ))
    }

    /// 影院条目的富字段：刮削详情 + 续播进度 + 文件与来源。
    /// 只读已落库的结果，不触发重新刮削或网络请求。
    private func cinemaDetails(_ entry: CinemaEntry, scope: CinemaScope) -> [String: AIJSONValue] {
        var facts: [String: AIJSONValue] = [
            "title": .string(entry.title),
            "kind": .string(entry.kind.rawValue),
            "matched": .bool(entry.matched),
            "scraped_at": .string(AIRef.timestamp(entry.scrapedAt))
        ]
        if let value = entry.originalTitle { facts["original_title"] = .string(value) }
        if let value = entry.year { facts["year"] = .integer(value) }
        if let value = entry.season { facts["season"] = .integer(value) }
        if let value = entry.episode { facts["episode"] = .integer(value) }
        if let value = entry.episodeEnd { facts["episode_end"] = .integer(value) }
        if let value = entry.tmdbID { facts["tmdb_id"] = .integer(value) }
        if let value = entry.provider { facts["provider"] = .string(value.rawValue) }
        if let value = entry.overview { facts["overview"] = .string(value) }
        if let value = entry.tagline { facts["tagline"] = .string(value) }
        if let value = entry.runtime { facts["runtime"] = .integer(value) }
        if let value = entry.releaseDate { facts["release_date"] = .string(value) }
        if let value = entry.originalLanguage { facts["original_language"] = .string(value) }
        if let value = entry.certification { facts["certification"] = .string(value) }
        if let value = entry.status { facts["status"] = .string(value) }
        if let value = entry.genres, !value.isEmpty { facts["genres"] = .strings(value) }
        if let value = entry.directors, !value.isEmpty { facts["directors"] = .strings(value) }
        if let value = entry.countries, !value.isEmpty { facts["countries"] = .strings(value) }
        if let value = entry.companies, !value.isEmpty { facts["companies"] = .strings(value) }
        if let value = entry.networks, !value.isEmpty { facts["networks"] = .strings(value) }
        if let value = entry.seasonCount { facts["season_count"] = .integer(value) }
        if let value = entry.episodeTotal { facts["episode_total"] = .integer(value) }
        if let value = entry.voteCount { facts["vote_count"] = .integer(value) }
        if let value = entry.budget { facts["budget"] = .integer(Int(clamping: value)) }
        if let value = entry.revenue { facts["revenue"] = .integer(Int(clamping: value)) }
        if let value = entry.folderHint { facts["folder_hint"] = .string(value) }
        if let value = entry.collectionName {
            var collection: [String: AIJSONValue] = ["name": .string(value)]
            if let id = entry.collectionID { collection["id"] = .integer(id) }
            facts["collection"] = .object(collection)
        }
        var ratings: [String: AIJSONValue] = [:]
        if let value = entry.rating { ratings["tmdb"] = .number(value) }
        if let value = entry.doubanRating { ratings["douban"] = .number(value) }
        if let value = entry.imdbRating { ratings["imdb"] = .number(value) }
        if !ratings.isEmpty { facts["ratings"] = .object(ratings) }
        var artwork: [String: AIJSONValue] = [:]
        if let value = entry.posterURL { artwork["poster"] = .string(value) }
        if let value = entry.backdropURL { artwork["backdrop"] = .string(value) }
        if let value = entry.trailerKey { artwork["trailer_key"] = .string(value) }
        if !artwork.isEmpty { facts["artwork"] = .object(artwork) }
        if let cast = entry.cast, !cast.isEmpty {
            facts["cast"] = .array(cast.map { member in
                var item: [String: AIJSONValue] = ["name": .string(member.name)]
                if let character = member.character, !character.isEmpty {
                    item["character"] = .string(character)
                }
                return .object(item)
            })
        }
        if let value = entry.artworkLocked { facts["artwork_locked"] = .bool(value) }

        var relations: [String: AIJSONValue] = [
            "photo": .string(AIRef.photo(entry.file.photoID).rawValue)
        ]
        if entry.kind == .tv {
            relations["series"] = .string(AIRef.series(
                scope: Self.cinemaScopeToken(scope),
                id: store.seriesKey(entry)
            ).rawValue)
        }

        var playback: [String: AIJSONValue] = [
            "playable": .bool(true),
            "duration": .optionalNumber(entry.file.duration),
            "resolution": .string("\(entry.file.pixelWidth)×\(entry.file.pixelHeight)"),
            "codec": .optionalString(entry.file.videoCodec)
        ]
        if let progress = store.cinemaProgress[entry.file.photoID] {
            playback["position_seconds"] = .number(progress.position)
            playback["progress_duration"] = .number(progress.duration)
            playback["percent"] = .integer(Int((progress.fraction * 100).rounded()))
            playback["finished"] = .bool(progress.isFinished)
            playback["updated_at"] = .string(AIRef.timestamp(progress.updatedAt))
        }

        var provenance: [String: AIJSONValue] = [
            "source": .string("cinema"),
            "scope": .string(Self.cinemaScopeToken(scope)),
            "filename": .string(entry.file.filename),
            "captured_at": .string(AIRef.timestamp(entry.file.capturedAt)),
            "size_bytes": .integer(Int(clamping: entry.file.fileSize)),
            "scraped_at": .string(AIRef.timestamp(entry.scrapedAt))
        ]
        if let mountID = entry.file.cloudMountID { provenance["cloud_mount"] = .string(mountID.uuidString) }
        if let path = entry.file.cloudPath { provenance["cloud_path"] = .string(path) }
        if let path = entry.file.externalPath { provenance["external_path"] = .string(path) }

        return [
            "facts": .object(facts),
            "relations": .object(relations),
            "playback": .object(playback),
            "provenance": .object(provenance)
        ]
    }

    private func cinemaSubtitle(_ entry: CinemaEntry) -> String {
        var parts: [String] = []
        if let year = entry.year { parts.append(String(year)) }
        if let season = entry.season, let episode = entry.episode {
            parts.append(String(format: "S%02dE%02d", season, episode))
        }
        if let rating = entry.rating {
            parts.append(String(format: "%.1f 分", rating))
        }
        if let runtime = entry.runtime, runtime > 0 {
            parts.append("\(runtime) 分钟")
        }
        return parts.joined(separator: " · ")
    }

    private func resolveSeries(_ ref: AIRef) -> AIEntityResolution {
        let seriesID: String
        var scopes: [CinemaScope] = []
        if ref.components.count == 2, let scope = Self.cinemaScope(from: ref.components[0]) {
            seriesID = ref.components[1]
            scopes = [scope]
        } else if ref.components.count == 1 {
            seriesID = ref.components[0]
            scopes = [store.cinemaActiveScope]
                + store.cinemaIndexes.keys.filter { $0 != store.cinemaActiveScope }
        } else {
            return .notFound(.invalidRef(ref.rawValue, reason: "series ref 需要 id 或 scope/id"))
        }

        for scope in scopes {
            let series = store.cinemaSeries(for: scope).first { $0.id == seriesID }
                ?? store.cinemaSeries(for: scope, matched: false).first { $0.id == seriesID }
            guard let series else { continue }
            var meta: [String: String] = [
                "id": series.id,
                "scope": Self.cinemaScopeToken(scope),
                "episodes": String(series.episodeCount),
                "matched": series.isMatched ? "true" : "false"
            ]
            if let year = series.year { meta["year"] = String(year) }
            if let rating = series.rating { meta["rating"] = String(format: "%.1f", rating) }
            return .found(AIEntityCard(
                ref: ref.rawValue,
                kind: .series,
                title: series.title,
                subtitle: series.subtitle,
                badges: series.isMatched ? ["已识别"] : ["未识别"],
                meta: meta,
                playable: true,
                source: "cinema",
                details: seriesDetails(series, scope: scope)
            ))
        }
        return .notFound(.stale(ref, hint: "剧集可能已重新刮削；先 list_cinema_series"))
    }

    /// 剧集聚合的富字段：来自分集刮削结果，不额外请求。
    private func seriesDetails(_ series: CinemaSeries, scope: CinemaScope) -> [String: AIJSONValue] {
        var facts: [String: AIJSONValue] = [
            "title": .string(series.title),
            "episode_count": .integer(series.episodeCount),
            "matched": .bool(series.isMatched)
        ]
        if let value = series.year { facts["year"] = .integer(value) }
        if let value = series.overview { facts["overview"] = .string(value) }
        if let value = series.rating { facts["rating"] = .number(value) }
        if !series.genres.isEmpty { facts["genres"] = .strings(series.genres) }
        var artwork: [String: AIJSONValue] = [:]
        if let value = series.posterURL { artwork["poster"] = .string(value) }
        if let value = series.backdropURL { artwork["backdrop"] = .string(value) }
        if !artwork.isEmpty { facts["artwork"] = .object(artwork) }

        var relations: [String: AIJSONValue] = [
            "episodes": .array(series.episodes.map { .string(AIRef.cinema(
                scope: Self.cinemaScopeToken(scope),
                entry: $0.id
            ).rawValue) })
        ]
        if let latest = series.latestEpisode {
            relations["latest"] = .string(AIRef.cinema(
                scope: Self.cinemaScopeToken(scope),
                entry: latest.id
            ).rawValue)
        }
        return [
            "facts": .object(facts),
            "relations": .object(relations),
            "provenance": .object([
                "source": .string("cinema"),
                "scope": .string(Self.cinemaScopeToken(scope))
            ])
        ]
    }

    // MARK: - 网络资源

    private func resolveCatalogItem(_ ref: AIRef, kind: AIRefKind, domain: CatalogDomain?) -> AIEntityResolution {
        guard ref.components.count == 2,
              let sourceID = UUID(uuidString: ref.components[0]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "catalog ref 需要 源 UUID/条目 ID"))
        }
        let itemID = ref.components[1]
        let model = store.catalogModel
        if let domain,
           let source = model.sources.first(where: { $0.id == sourceID }),
           source.domain != domain {
            return .notFound(.stale(ref, hint: "这个条目属于\(source.domain.title)，不是\(domain.title)"))
        }
        let candidates = [model.inlineDetailItem, model.detail?.item]
            .compactMap { $0 }
            + model.items
        guard let item = candidates.first(where: { $0.id == itemID }) else {
            return .notFound(.stale(ref, hint: "条目不在当前加载列表；先 search_catalog 再 get"))
        }
        let sourceName = model.sources.first { $0.id == sourceID }?.name

        var meta: [String: String] = [
            "id": item.id,
            "source_id": sourceID.uuidString
        ]
        if let sourceName { meta["source"] = sourceName }
        if let categoryID = item.categoryID { meta["category_id"] = categoryID }
        if let publishedAt = item.publishedAt {
            meta["published_at"] = Self.dayFormatter.string(from: publishedAt)
        }
        if let mediaKind = item.mediaKind {
            meta["media_kind"] = mediaKind.rawValue
        }

        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: kind,
            title: item.title,
            subtitle: item.remark.isEmpty ? sourceName : item.remark,
            meta: meta,
            playable: true,
            source: "catalog",
            details: catalogDetails(item, sourceID: sourceID, kind: kind)
        ))
    }

    /// 网络资源条目的富字段：详情缓存 + 续播 + 网络影院 TMDB 补全。
    /// 只读已缓存的详情，不在 `get` 里发网络请求。
    private func catalogDetails(_ item: CatalogItem,
                                sourceID: UUID,
                                kind: AIRefKind) -> [String: AIJSONValue] {
        let model = store.catalogModel
        var facts: [String: AIJSONValue] = [
            "id": .string(item.id),
            "title": .string(item.title),
            "remark": .string(item.remark),
            "cover_url": .string(item.coverURL)
        ]
        if let value = item.categoryID { facts["category_id"] = .string(value) }
        if let value = item.publishedAt { facts["published_at"] = .string(AIRef.timestamp(value)) }
        if let value = item.mediaKind { facts["media_kind"] = .string(value.rawValue) }
        facts["is_collection_card"] = .bool(item.isCollectionCard)
        let source = model.sources.first { $0.id == sourceID }
        if let source {
            facts["source"] = .string(source.name)
            facts["is_gallery"] = .bool(item.isGallery(in: source))
            facts["is_video"] = .bool(item.isVideo(in: source))
        }

        var relations: [String: AIJSONValue] = [:]
        relations["source"] = .string(kind == .networkCinema
            ? AIRef.networkCinemaSource(sourceID).rawValue
            : AIRef.catalogSource(sourceID).rawValue)

        if let detail = model.cachedDetails[item.id] {
            facts["detail_cached"] = .bool(true)
            facts["episode_count"] = .integer(detail.episodes.count)
            facts["block_count"] = .integer(detail.blocks.count)
            facts["article_image_count"] = .integer(detail.articleImages.count)
            facts["is_collection"] = .bool(detail.isCollection)
            if let total = detail.collectionTotal { facts["collection_total"] = .integer(total) }
            if !detail.tags.isEmpty { facts["tags"] = .strings(detail.tags) }
            if !detail.facts.isEmpty {
                facts["detail_facts"] = .array(detail.facts.map { fact in
                    .object(["label": .string(fact.label), "value": .string(fact.value)])
                })
            }
            if !detail.episodes.isEmpty {
                facts["episodes"] = .array(detail.episodes.map { episode in
                    var entry: [String: AIJSONValue] = [
                        "index": .integer(episode.index),
                        "title": .string(episode.title)
                    ]
                    if let duration = episode.duration, !duration.isEmpty {
                        entry["duration"] = .string(duration)
                    }
                    return .object(entry)
                })
            }
        } else {
            facts["detail_cached"] = .bool(false)
            facts["missing"] = .object(["detail": .string("not_loaded")])
        }

        var playback: [String: AIJSONValue] = ["playable": .bool(true)]
        if let progress = model.progress(sourceID: sourceID, itemID: item.id) {
            playback["episode"] = .integer(progress.episode)
            playback["position_seconds"] = .number(progress.seconds)
            playback["progress_duration"] = .number(progress.duration)
            playback["percent"] = .integer(Int((progress.fraction * 100).rounded()))
            playback["updated_at"] = .string(AIRef.timestamp(progress.updatedAt))
        }

        if kind == .networkCinema,
           let entry = store.networkCinemaModel.items.first(where: {
               $0.source.id == sourceID && $0.item.id == item.id
           }),
           let enrichment = store.networkCinemaModel.enrichment(for: entry) {
            var extra: [String: AIJSONValue] = [
                "tmdb_id": .integer(enrichment.tmdbID),
                "is_tv": .bool(enrichment.isTV),
                "title": .string(enrichment.title)
            ]
            if let value = enrichment.originalTitle { extra["original_title"] = .string(value) }
            if let value = enrichment.year { extra["year"] = .integer(value) }
            if let value = enrichment.overview { extra["overview"] = .string(value) }
            if let value = enrichment.rating { extra["rating"] = .number(value) }
            if let value = enrichment.voteCount { extra["vote_count"] = .integer(value) }
            if !enrichment.genres.isEmpty { extra["genres"] = .strings(enrichment.genres) }
            var artwork: [String: AIJSONValue] = [:]
            if let value = enrichment.posterURL { artwork["poster"] = .string(value) }
            if let value = enrichment.backdropURL { artwork["backdrop"] = .string(value) }
            if !artwork.isEmpty { extra["artwork"] = .object(artwork) }
            facts["enrichment"] = .object(extra)
        }

        var provenance: [String: AIJSONValue] = [
            "source": .string(kind.rawValue),
            "source_id": .string(sourceID.uuidString)
        ]
        if let name = source?.name { provenance["source_name"] = .string(name) }

        return [
            "facts": .object(facts),
            "relations": .object(relations),
            "playback": .object(playback),
            "provenance": .object(provenance)
        ]
    }

    // MARK: - 电视

    private func resolveChannel(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 1 else {
            return .notFound(.invalidRef(ref.rawValue, reason: "channel ref 需要单个频道 ID"))
        }
        let channelID = ref.components[0]
        guard let channel = store.tvModel.channels.first(where: { $0.id == channelID }) else {
            return .notFound(.stale(ref, hint: "频道可能已随播放列表更新；先 list_tv_channels"))
        }

        var meta: [String: String] = [
            "id": channel.id,
            "group": channel.group,
            "region": channel.region.rawValue,
            "source": store.tvModel.playlistName(for: channel.playlistID),
            "lines": String(channel.lineCount)
        ]
        if let quality = channel.qualityLabel { meta["quality"] = quality }
        if let province = channel.province { meta["province"] = province }
        meta["catchup_days"] = String(channel.effectiveCatchUpDays)

        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .channel,
            title: channel.name,
            subtitle: [channel.group, channel.qualityLabel].compactMap { $0 }.joined(separator: " · "),
            meta: meta,
            playable: true,
            source: "tv"
        ))
    }

    private func resolveProgram(_ ref: AIRef) -> AIEntityResolution {
        guard ref.components.count == 2,
              let start = AIRef.date(fromTimestamp: ref.components[1]) else {
            return .notFound(.invalidRef(ref.rawValue, reason: "program ref 需要 频道 ID/ISO8601 开始时间"))
        }
        let channelID = ref.components[0]
        guard let channel = store.tvModel.channels.first(where: { $0.id == channelID }) else {
            return .notFound(.stale(ref, hint: "频道可能已随播放列表更新；先 list_tv_channels"))
        }
        store.tvModel.loadEPGIfNeeded()
        var programs = store.tvModel.programs(on: start, for: channel)
        if programs.isEmpty {
            // 首次解析时磁盘缓存可能还没垫进来；触发一次加载后再读当前缓存。
            store.tvModel.loadEPGIfNeeded()
            programs = store.tvModel.programs(on: start, for: channel)
        }
        guard let program = programs.min(by: {
            abs($0.start.timeIntervalSince(start)) < abs($1.start.timeIntervalSince(start))
        }), abs(program.start.timeIntervalSince(start)) <= 120 else {
            return .notFound(.stale(ref, hint: "节目单可能已更新；先 get_tv_guide"))
        }

        var meta: [String: String] = [
            "id": program.id,
            "channel_ref": AIRef.channel(channel.id).rawValue,
            "start": AIRef.timestamp(program.start),
            "end": AIRef.timestamp(program.end),
            "live": program.isLive ? "true" : "false"
        ]
        if let subtitle = program.subtitle, !subtitle.isEmpty {
            meta["subtitle"] = subtitle
        }

        return .found(AIEntityCard(
            ref: ref.rawValue,
            kind: .program,
            title: program.title,
            subtitle: "\(channel.name) · \(Self.timeFormatter.string(from: program.start))",
            badges: program.isLive ? ["直播中"] : [],
            meta: meta,
            playable: true,
            source: "tv"
        ))
    }

    // MARK: - 作用域与格式化

    static func cinemaScopeToken(_ scope: CinemaScope) -> String {
        switch scope {
        case .local: return "local"
        case .mount(let id): return "mount-\(id.uuidString)"
        case .allMounts: return "all"
        }
    }

    private static func cinemaScope(from token: String) -> CinemaScope? {
        if token == "local" { return .local }
        if token.hasPrefix("mount-"), let id = UUID(uuidString: String(token.dropFirst(6))) {
            return .mount(id)
        }
        return nil
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()
}
