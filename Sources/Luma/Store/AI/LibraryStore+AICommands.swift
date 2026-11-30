import Foundation
import LumaAI
import LumaDomain

extension LibraryStore {
    /// `operate`：按动作注册表执行写操作。
    /// 首批 5 个可逆动作复用旧工具实现；dry_run 只返回计划与字段 diff。
    func operateTool(_ args: [String: Any]) async -> AIToolExecution {
        let domain = (AILibraryTools.string(args["domain"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let action = (AILibraryTools.string(args["action"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !domain.isEmpty, !action.isEmpty else {
            return failure("operate 需要 domain 与 action，例如 photo.rate；可用动作见 AICommandRegistry")
        }
        guard let descriptor = AICommandRegistry.descriptor(domain: domain, action: action) else {
            let available = AICommandRegistry.actions.map(\.id).joined(separator: " / ")
            return failure("不支持的动作「\(domain).\(action)」。当前可用：\(available)")
        }
        // 模块关闭后，属于该模块的动作一律拒绝；提示里直接给出开启入口。
        if let denial = AppModules.aiDomainDenial(descriptor.domain) {
            return failure(denial)
        }

        let targets = AILibraryTools.stringArray(args["targets"])
        let actionArgs = (args["args"] as? [String: Any]) ?? [:]
        let dryRun = AILibraryTools.bool(args["dry_run"], fallback: false)

        if descriptor.requiresTargets, targets.isEmpty {
            return failure("\(descriptor.id) 需要 targets；先用 search 或 get 拿到 ref")
        }
        if targets.count > descriptor.batchLimit {
            return failure("单次最多 \(descriptor.batchLimit) 项，当前 \(targets.count) 项；请分批执行")
        }
        let missing = descriptor.requiredArgs.filter { actionArgs[$0] == nil }
        if !missing.isEmpty {
            return failure("缺少参数 \(missing.joined(separator: "、"))；\(descriptor.title) 需要在 args 里提供")
        }
        // 原生动作没有旧工具：diff 与执行都直接走能力层。
        if descriptor.isNative {
            let diff = nativeAIApprovalPreview(descriptor: descriptor,
                                               targets: targets,
                                               args: actionArgs)
            if dryRun {
                return success(nativePlanPayload(descriptor, targets: targets, diff: diff),
                               summary: "计划：\(descriptor.title)" + (diff.isEmpty ? "" : " · \(diff)"),
                               photoIDs: [])
            }
            return await executeNativeAIAction(descriptor, targets: targets, args: actionArgs)
        }

        guard let legacy = AICommandRegistry.legacyArguments(descriptor,
                                                             targets: targets,
                                                             args: actionArgs) else {
            return failure("参数不完整，无法执行 \(descriptor.id)；先 get 目标或补全 args")
        }

        let previewCall = AIToolCall(id: UUID().uuidString,
                                     name: descriptor.toolName,
                                     arguments: "{}")
        let diff = aiApprovalPreview(for: previewCall, args: legacy)

        if dryRun {
            var payload: [String: Any] = [
                "executed": false,
                "action": descriptor.id,
                "title": descriptor.title,
                "risk": descriptor.risk.rawValue,
                "batch_limit": descriptor.batchLimit,
                "targets": targets.count,
                "diff": diff,
                "undo": descriptor.undoStrategy
            ]
            if !descriptor.permissions.isEmpty {
                payload["permissions"] = descriptor.permissions
            }
            return success(payload,
                           summary: "计划：\(descriptor.title)" + (diff.isEmpty ? "" : " · \(diff)"),
                           photoIDs: [])
        }

        guard let json = Self.aiCommandJSONString(legacy) else {
            return failure("参数序列化失败")
        }
        let legacyResult = await executeAITool(AIToolCall(id: UUID().uuidString,
                                                          name: descriptor.toolName,
                                                          arguments: json))
        var legacyObject: [String: Any] = [:]
        if let data = legacyResult.json.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            legacyObject = object
        }
        let legacyOK = (legacyObject["ok"] as? Bool) != false
        var payload: [String: Any] = [
            "executed": legacyOK,
            "action": descriptor.id,
            "title": descriptor.title,
            "risk": descriptor.risk.rawValue,
            "targets": targets.count,
            "diff": diff,
            "result": legacyObject
        ]
        guard legacyOK else {
            let message = (legacyObject["error"] as? String) ?? "动作执行失败"
            payload["ok"] = false
            payload["error"] = message
            return AIToolExecution(json: Self.aiCommandJSONString(payload) ?? "{\"ok\":false}",
                                   summary: message,
                                   photoIDs: legacyResult.photoIDs)
        }
        payload["ok"] = true
        return AIToolExecution(json: Self.aiCommandJSONString(payload) ?? "{\"ok\":true}",
                               summary: legacyResult.summary ?? "\(descriptor.title) 完成",
                               photoIDs: legacyResult.photoIDs)
    }

    private static func aiCommandJSONString(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    // MARK: - 原生动作（没有旧工具）

    /// 原生动作的审批 diff：不经过旧工具，直接读当前状态。
    func nativeAIApprovalPreview(descriptor: AICommandDescriptor,
                                 targets: [String],
                                 args: [String: Any]) -> String {
        switch descriptor.id {
        case "artifact.remove":
            let titles = targets.compactMap { raw -> String? in
                guard let ref = AIRef(rawValue: raw), ref.kind == .artifact,
                      let first = ref.components.first,
                      let id = UUID(uuidString: first) else { return nil }
                return aiArtifactLibrary.first { $0.id == id }?.title
            }
            if titles.isEmpty {
                return targets.isEmpty ? "" : "移除 \(targets.count) 个成果物记录"
            }
            let head = titles.prefix(3).joined(separator: "、")
            return titles.count > 3 ? "移除 \(head) 等 \(titles.count) 个成果物" : "移除 \(head)"
        case "app.setting.set":
            guard let key = AILibraryTools.string(args["key"]) else { return "" }
            return "\(key): \(aiSettingValue(key: key)) → \(aiSettingDisplay(args["value"]))"
        case "app.export.run":
            guard let folder = aiExportFolder(args) else { return "" }
            return "导出 \(targets.count) 项到 \(folder.lastPathComponent)"
        case "library.switch":
            guard let pair = aiLibraryEntry(for: targets) else { return "" }
            return "切换到「\(pair.entry.name)」· 当前选择、播放与撤销上下文会重置"
        case "library.import":
            guard let path = AILibraryTools.string(args["path"]) else { return "" }
            let name = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                .deletingPathExtension().lastPathComponent
            return AILibraryTools.bool(args["switch"], fallback: false)
                ? "接入并切换到「\(name)」"
                : "把「\(name)」接入图库列表"
        case "app.share.create":
            let title = AILibraryTools.string(args["title"]) ?? "分享"
            return "生成分享包「\(title)」· \(targets.count) 项"
        case "library.save_images":
            let urls = AILibraryTools.stringArray(args["urls"])
            guard !urls.isEmpty else { return "" }
            let album = (AILibraryTools.string(args["album_name"]) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let hosts = Array(Set(urls.compactMap { URL(string: $0)?.host })).sorted()
            let source = hosts.prefix(2).joined(separator: "、") + (hosts.count > 2 ? " 等" : "")
            var text = "下载 \(urls.count) 张外部图片写入图库"
            if isNativeContainer { text = "下载 \(urls.count) 张外部图片写入官方「照片」图库" }
            if !album.isEmpty { text += "，放进相簿「\(album)」" }
            if !source.isEmpty { text += " · \(source)" }
            return text
        case "tv.source.add":
            guard let raw = AILibraryTools.string(args["url"]),
                  let url = URL(string: raw) else { return "" }
            let name = AILibraryTools.string(args["name"]) ?? url.host ?? "M3U 电视源"
            return "添加电视源「\(name)」· \(url.absoluteString)"
        default:
            return ""
        }
    }

    private func nativePlanPayload(_ descriptor: AICommandDescriptor,
                                   targets: [String],
                                   diff: String) -> [String: Any] {
        var payload: [String: Any] = [
            "executed": false,
            "action": descriptor.id,
            "title": descriptor.title,
            "risk": descriptor.risk.rawValue,
            "batch_limit": descriptor.batchLimit,
            "targets": targets.count,
            "diff": diff,
            "undo": descriptor.undoStrategy
        ]
        if !descriptor.permissions.isEmpty {
            payload["permissions"] = descriptor.permissions
        }
        return payload
    }

    private func executeNativeAIAction(_ descriptor: AICommandDescriptor,
                                       targets: [String],
                                       args: [String: Any]) async -> AIToolExecution {
        switch descriptor.id {
        case "artifact.remove":
            return removeArtifactsTool(targets)
        case "app.setting.set":
            return applySettingTool(args)
        case "app.export.run":
            return await exportForAITool(args, targets: targets)
        case "library.switch":
            return switchLibraryTool(targets)
        case "library.import":
            return importLibraryTool(args)
        case "library.save_images":
            return await saveImagesToLibraryTool(args)
        case "app.share.create":
            return await shareCreateTool(args, targets: targets)
        case "tv.source.add":
            return await addTVSourceTool(args)
        default:
            return failure("动作 \(descriptor.id) 还没有执行器")
        }
    }

    /// 把 `search(kinds=[library])` 返回的 ref 还原成图库条目。
    private func aiLibraryEntry(for targets: [String]) -> (ref: String, entry: LibraryEntry)? {
        aiLibraryEntries().first { pair in targets.contains(pair.ref) }
    }

    private func switchLibraryTool(_ targets: [String]) -> AIToolExecution {
        guard targets.count == 1, let pair = aiLibraryEntry(for: targets) else {
            return failure("library.switch 一次只能切到一个图库；target 用 search(kinds=[library]) 返回的 ref")
        }
        let entry = pair.entry
        guard !entry.isCurrent else {
            return failure("「\(entry.name)」已经是当前图库")
        }
        guard !isImporting, !isScanningHealth else {
            return failure("正在导入或体检，结束后再切换图库")
        }
        let url = entry.url.standardizedFileURL
        guard LibraryPaths.isLibraryContainer(url) else {
            return failure("找不到「\(entry.name)」；可能已移动、删除或外置盘未连接")
        }
        switchLibraryContainer(url)
        guard LibraryPaths.containerLibraryURL?.standardizedFileURL.path == url.path else {
            return failure("切换失败：请确认「\(entry.name)」可写；当前图库未改变")
        }
        let payload: [String: Any] = [
            "ok": true,
            "executed": true,
            "action": "library.switch",
            "switched_to": entry.name,
            "requires_reload": true
        ]
        return success(payload,
                       summary: "已切换到「\(entry.name)」；请基于新图库重新提问",
                       photoIDs: [])
    }

    /// 接入一个磁盘上已有的图库包：只登记到「全部图库」，可选顺手切过去。
    /// 不做复制，原图库保持原位；切库失败时登记结果依然保留。
    private func importLibraryTool(_ args: [String: Any]) -> AIToolExecution {
        guard let raw = AILibraryTools.string(args["path"]),
              !raw.trimmingCharacters(in: .whitespaces).isEmpty else {
            return failure("library.import 需要 path，例如 ~/Pictures/旧图库.photoslibrary")
        }
        let expanded = (raw as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard LibraryPaths.isLibraryContainer(url) else {
            return failure("「\(url.lastPathComponent)」不是有效的 .photoslibrary 图库包；AI 不能导入散装照片目录")
        }
        let name = url.deletingPathExtension().lastPathComponent
        let alreadyKnown = knownLibraries.contains { isSameSystemLibraryPath($0.path, url.path) }
        registerKnownLibrary(url)

        let shouldSwitch = AILibraryTools.bool(args["switch"], fallback: false)
        guard shouldSwitch else {
            let payload: [String: Any] = [
                "ok": true,
                "executed": true,
                "action": "library.import",
                "library": name,
                "path": url.path,
                "already_known": alreadyKnown,
                "switched": false
            ]
            return success(payload,
                           summary: alreadyKnown ? "「\(name)」已在图库列表里" : "已接入「\(name)」",
                           photoIDs: [])
        }

        guard !isImporting, !isScanningHealth else {
            return failure("「\(name)」已接入图库列表，但正在导入或体检，稍后再切换")
        }
        switchLibraryContainer(url)
        guard LibraryPaths.containerLibraryURL?.standardizedFileURL.path == url.path else {
            return failure("已接入「\(name)」，但切换失败：请确认图库可写；当前图库未改变")
        }
        let payload: [String: Any] = [
            "ok": true,
            "executed": true,
            "action": "library.import",
            "library": name,
            "path": url.path,
            "already_known": alreadyKnown,
            "switched": true,
            "requires_reload": true
        ]
        return success(payload,
                       summary: "已接入并切换到「\(name)」；请基于新图库重新提问",
                       photoIDs: [])
    }

    // MARK: - 外部图片写入图库

    private struct AIImageFetch {
        let source: URL
        var local: URL?
        var failure: String?
    }

    private struct AIImageImport {
        let source: URL
        var item: PhotoItem?
        var duplicate = false
        var failure: String?
    }

    /// 下载外部图片并按设置里的审批策略写入当前图库。
    /// 只接受 http(s) 的图片响应；单次最多 12 张，按内容哈希跳过库里已有的同一张。
    /// 当前是官方「照片」图库时改走 PhotoKit 写入队列。
    private func saveImagesToLibraryTool(_ args: [String: Any]) async -> AIToolExecution {
        let raw = AILibraryTools.stringArray(args["urls"])
        guard !raw.isEmpty else {
            return failure("library.save_images 需要 urls：要写入图库的图片地址")
        }
        guard raw.count <= 12 else {
            return failure("单次最多写入 12 张，当前 \(raw.count) 张；请分批执行")
        }
        var remoteURLs: [URL] = []
        for text in raw {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty else {
                return failure("只接受 http(s) 图片地址：\(text)")
            }
            remoteURLs.append(url)
        }
        let albumName = (AILibraryTools.string(args["album_name"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let fetched = await Self.fetchAIImages(remoteURLs)
        let successes = fetched.compactMap { item -> (local: URL, source: URL)? in
            guard let local = item.local else { return nil }
            return (local, item.source)
        }
        let fetchFailures = fetched.compactMap { item -> String? in
            guard let reason = item.failure else { return nil }
            return reason
        }
        guard !successes.isEmpty else {
            return failure("图片下载失败：" + fetchFailures.prefix(2).joined(separator: "；"))
        }
        // 官方「照片」图库：PhotoKit 写入是异步队列，交给统一导入管线。
        if isNativeContainer {
            return await queueImagesToSystemLibrary(successes,
                                                   albumName: albumName,
                                                   fetchFailures: fetchFailures)
        }

        let existingHashes = Set(metadataStore?.contentHashes().keys.map { $0 } ?? [])
        let results = await Task.detached(priority: .userInitiated) { () -> [AIImageImport] in
            successes.map { pair in
                defer { try? FileManager.default.removeItem(at: pair.local) }
                var outcome = AIImageImport(source: pair.source)
                let hashes = PhotoHasher.hashes(for: pair.local, includePerceptual: true)
                if let sha = hashes.sha256, existingHashes.contains(sha) {
                    outcome.duplicate = true
                    return outcome
                }
                do {
                    var item = try ImportService.importFile(pair.local)
                    item.contentHash = hashes.sha256
                    item.perceptualHash = hashes.perceptualHash
                    outcome.item = item
                } catch {
                    outcome.failure = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
                return outcome
            }
        }.value

        var imported: [PhotoItem] = []
        var duplicates = 0
        var failures = fetchFailures
        for result in results {
            if let item = result.item {
                imported.append(item)
            } else if result.duplicate {
                duplicates += 1
            } else if let message = result.failure {
                failures.append("\(result.source.host ?? "站点")：\(message)")
            }
        }
        guard !imported.isEmpty else {
            let reason = failures.prefix(2).joined(separator: "；")
            return failure(reason.isEmpty ? "这些图片和图库现有内容重复，没有新增项目" : "图片没有写入图库：\(reason)")
        }

        photos.append(contentsOf: imported)
        persistImported(imported)
        if !albumName.isEmpty, let albumID = ensureAlbum(path: [albumName], preserveStructure: false) {
            for item in imported {
                addPhotoToAlbum(item.id, albumID: albumID)
            }
        }
        save()
        showToast(albumName.isEmpty
                  ? "已把 \(imported.count) 张图片写入图库"
                  : "已把 \(imported.count) 张图片写入相簿「\(albumName)」")

        var summaryParts = ["写入 \(imported.count) 张"]
        if duplicates > 0 { summaryParts.append("跳过 \(duplicates) 张重复") }
        if !failures.isEmpty { summaryParts.append("失败 \(failures.count) 张") }
        let payload: [String: Any] = [
            "ok": true,
            "executed": true,
            "action": "library.save_images",
            "album": albumName,
            "imported": imported.count,
            "duplicates": duplicates,
            "failed": failures,
            "photo_ids": imported.map { $0.id.uuidString },
            "photos": imported.prefix(12).map { ["id": $0.id.uuidString, "title": $0.displayTitle] }
        ]
        return success(payload,
                       summary: summaryParts.joined(separator: "，"),
                       photoIDs: imported.map(\.id))
    }

    /// 官方「照片」图库：先校验写入目标，再把下载好的临时文件交给系统导入队列。
    /// PhotoKit 写入是逐项异步事务，工具只能汇报「已提交」，进度与结果在任务条与 toast。
    private func queueImagesToSystemLibrary(_ files: [(local: URL, source: URL)],
                                            albumName: String,
                                            fetchFailures: [String]) async -> AIToolExecution {
        let previous = sidebarItem
        guard await prepareSystemLibraryWrite() else {
            for file in files {
                try? FileManager.default.removeItem(at: file.local)
            }
            return failure("没有写入官方「照片」图库：需要相册读写权限，且当前图库要是「照片」正在使用的图库")
        }
        let folders = albumName.isEmpty ? [] : [albumName]
        let entries = files.map { (url: $0.local, folders: folders) }
        runImport(entries: entries, options: ImportOptions(), restoreSidebarItem: previous)

        var summary = "已提交 \(entries.count) 张图片写入官方「照片」图库"
        if !albumName.isEmpty { summary += "，归档到相簿「\(albumName)」" }
        if !fetchFailures.isEmpty { summary += "（另有 \(fetchFailures.count) 张下载失败）" }
        let payload: [String: Any] = [
            "ok": true,
            "executed": true,
            "action": "library.save_images",
            "target": "system_library",
            "queued": entries.count,
            "album": albumName,
            "failed": fetchFailures,
            "note": "PhotoKit 逐项写入，进度见任务条；重复内容会自动跳过，完成后可在「照片」里查看"
        ]
        showToast(summary)
        return success(payload, summary: summary, photoIDs: [])
    }

    /// 并发下载（最多 4 个），结果按下标回填，保证与输入顺序一致。
    private nonisolated static func fetchAIImages(_ urls: [URL]) async -> [AIImageFetch] {
        var results = urls.map { AIImageFetch(source: $0) }
        let concurrency = min(4, urls.count)
        await withTaskGroup(of: (Int, AIImageFetch).self) { group in
            for index in 0..<concurrency {
                let url = urls[index]
                group.addTask { (index, await downloadAIImage(url)) }
            }
            var next = concurrency
            for await (index, result) in group {
                results[index] = result
                if next < urls.count {
                    let url = urls[next]
                    let current = next
                    group.addTask { (current, await downloadAIImage(url)) }
                    next += 1
                }
            }
        }
        return results
    }

    private nonisolated static func downloadAIImage(_ remote: URL) async -> AIImageFetch {
        var result = AIImageFetch(source: remote)
        var request = URLRequest(url: remote)
        request.timeoutInterval = 30
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 "
                         + "(KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                result.failure = "\(remote.host ?? "站点") 返回 \(status)"
                return result
            }
            guard data.count <= 40 * 1024 * 1024 else {
                result.failure = "\(remote.lastPathComponent) 超过 40 MB"
                return result
            }
            guard let ext = imageExtension(mime: (response as? HTTPURLResponse)?.mimeType,
                                           data: data) else {
                result.failure = "\(remote.host ?? "站点") 返回的不是图片"
                return result
            }
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("luma-ai-image-\(UUID().uuidString).\(ext)")
            try data.write(to: temp)
            result.local = temp
        } catch {
            result.failure = "\(remote.host ?? "站点") 下载失败：\(error.localizedDescription)"
        }
        return result
    }

    /// 先看 Content-Type，再按魔数兜底：宁可拒绝，也不把 HTML 当图片写进图库。
    private nonisolated static func imageExtension(mime: String?, data: Data) -> String? {
        switch (mime ?? "").lowercased() {
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/png": return "png"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/heic", "image/heif": return "heic"
        case "image/bmp": return "bmp"
        case "image/tiff": return "tiff"
        case "image/avif": return "avif"
        default: break
        }
        let head = [UInt8](data.prefix(12))
        func hasPrefix(_ bytes: [UInt8]) -> Bool { head.starts(with: bytes) }
        if hasPrefix([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if hasPrefix([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if hasPrefix([0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if head.count >= 12, hasPrefix([0x52, 0x49, 0x46, 0x46]),
           head[8...11].elementsEqual([0x57, 0x45, 0x42, 0x50]) { return "webp" }
        if head.count >= 12, head[4...7].elementsEqual([0x66, 0x74, 0x79, 0x70]) {
            let brand = head[8...11]
            if brand.elementsEqual([0x68, 0x65, 0x69, 0x63])
                || brand.elementsEqual([0x68, 0x65, 0x69, 0x78])
                || brand.elementsEqual([0x6D, 0x69, 0x66, 0x31]) { return "heic" }
            if brand.elementsEqual([0x61, 0x76, 0x69, 0x66]) { return "avif" }
        }
        if hasPrefix([0x42, 0x4D]) { return "bmp" }
        return nil
    }

    /// 生成一个可分享的本地文件包：走同一条导出管线，落到 `~/Downloads/拾光分享/`。
    /// 目前只做本地文件包，不上传、不生成公网短链。
    private func shareCreateTool(_ args: [String: Any], targets: [String]) async -> AIToolExecution {
        let rawTitle = AILibraryTools.string(args["title"]) ?? ""
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 60 else {
            return failure("app.share.create 需要 1–60 字的 title")
        }
        var ids: [UUID] = []
        for raw in targets {
            guard let ref = AIRef(rawValue: raw), ref.kind == .photo,
                  let first = ref.components.first,
                  let id = UUID(uuidString: first) else { continue }
            ids.append(id)
        }
        guard !ids.isEmpty else {
            return failure("app.share.create 需要 photo ref；先用 search 拿到照片")
        }
        let safeTitle = title
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        let folder = downloads
            .appendingPathComponent("拾光分享", isDirectory: true)
            .appendingPathComponent("\(safeTitle)-\(formatter.string(from: Date()))", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return failure("无法创建分享目录：\(folder.path)")
        }
        let result = await exportForAI(photoIDs: ids, to: folder, options: exportOptions)
        let ok = result.exported > 0
        var payload: [String: Any] = [
            "ok": ok,
            "executed": ok,
            "action": "app.share.create",
            "title": title,
            "requested": ids.count,
            "exported": result.exported,
            "failed": result.failed,
            "path": folder.path,
            "share_url": folder.absoluteString
        ]
        if !ok {
            payload["error"] = "没有文件被导出，请检查原文件是否可读"
            return AIToolExecution(json: Self.aiCommandJSONString(payload) ?? "{\"ok\":false}",
                                   summary: "分享包生成失败：没有文件被导出",
                                   photoIDs: [])
        }
        let summary = result.failed == 0
            ? "已生成分享包「\(title)」· \(result.exported) 项，位置 \(folder.path)"
            : "已生成分享包「\(title)」· \(result.exported) 项，\(result.failed) 项失败"
        return AIToolExecution(json: Self.aiCommandJSONString(payload) ?? "{\"ok\":true}",
                               summary: summary,
                               photoIDs: [])
    }

    /// 添加一条 M3U 电视源：先拉一次确认能解析出频道，再写入本地源列表。
    /// AI 只接受公网 http(s)；本地文件仍由用户手动导入。
    private func addTVSourceTool(_ args: [String: Any]) async -> AIToolExecution {
        guard let raw = AILibraryTools.string(args["url"])?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return failure("tv.source.add 需要 url，指向一个 M3U / M3U8 播放列表")
        }
        switch AIURLGuard.validate(raw) {
        case .rejected(let message):
            return failure(message)
        case .allowed(let url):
            guard ["m3u", "m3u8"].contains(url.pathExtension.lowercased()) else {
                return failure("电视源地址应以 .m3u 或 .m3u8 结尾；当前是「\(url.lastPathComponent)」")
            }
        }
        if let existing = tvModel.playlists.first(where: {
            $0.urlString.trimmingCharacters(in: .whitespacesAndNewlines) == raw
        }) {
            return failure("这个电视源已经添加过：「\(existing.name)」")
        }
        let region = TVRegion(rawValue: (AILibraryTools.string(args["region"]) ?? "").lowercased())
            ?? .mainland
        let name = AILibraryTools.string(args["name"]) ?? ""
        do {
            let playlist = try await tvModel.addPlaylist(name: name, urlString: raw, region: region)
            let payload: [String: Any] = [
                "ok": true,
                "executed": true,
                "action": "tv.source.add",
                "source": playlist.name,
                "url": playlist.urlString,
                "region": playlist.region.rawValue,
                "channels": playlist.lastChannelCount ?? 0,
                "epg": playlist.epgURLString ?? ""
            ]
            return success(payload,
                           summary: "已添加电视源「\(playlist.name)」· \(playlist.lastChannelCount ?? 0) 个频道",
                           photoIDs: [])
        } catch {
            return failure("添加电视源失败：\(error.localizedDescription)")
        }
    }

    private func removeArtifactsTool(_ targets: [String]) -> AIToolExecution {
        var ids: Set<UUID> = []
        var invalid: [String] = []
        for raw in targets {
            guard let ref = AIRef(rawValue: raw), ref.kind == .artifact,
                  let first = ref.components.first,
                  let id = UUID(uuidString: first) else {
                invalid.append(raw)
                continue
            }
            ids.insert(id)
        }
        let existing = Set(aiArtifactLibrary.map(\.id))
        let removed = ids.intersection(existing)
        guard !removed.isEmpty else {
            return failure("没有找到对应成果物；先用 get(artifact:…) 确认 ref")
        }
        aiArtifactLibrary.removeAll { removed.contains($0.id) }
        aiArtifacts.removeAll { removed.contains($0.id) }
        persistAIArtifactLibrary()
        var payload: [String: Any] = [
            "ok": true,
            "executed": true,
            "action": "artifact.remove",
            "removed": removed.count
        ]
        if !invalid.isEmpty { payload["missing"] = invalid.sorted() }
        return success(payload,
                       summary: "已移除 \(removed.count) 个成果物记录",
                       photoIDs: [])
    }

    private func applySettingTool(_ args: [String: Any]) -> AIToolExecution {
        guard let key = AILibraryTools.string(args["key"]) else {
            return failure("app.setting.set 需要 key")
        }
        guard let value = args["value"] else {
            return failure("app.setting.set 需要 value")
        }
        if let error = AISettingCatalog.validate(key: key, value: value) {
            return failure(error)
        }
        let settings = AppSettings.shared
        let before = aiSettingValue(key: key)
        switch key {
        case "appearance":
            guard let raw = value as? String, let appearance = AppAppearance(rawValue: raw) else {
                return failure("appearance 只能是 system / light / dark")
            }
            settings.appearance = appearance
        case "grid_columns":
            guard let number = value as? Int else { return failure("grid_columns 需要整数") }
            settings.defaultGridColumns = number
        case "video.autoplay":
            guard let flag = value as? Bool else {
                return failure("video.autoplay 需要 true / false")
            }
            settings.autoPlayVideo = flag
        case "video.mute_by_default":
            guard let flag = value as? Bool else {
                return failure("video.mute_by_default 需要 true / false")
            }
            settings.muteVideoByDefault = flag
        case "viewer.filmstrip":
            guard let flag = value as? Bool else {
                return failure("viewer.filmstrip 需要 true / false")
            }
            settings.viewerFilmstrip = flag
        default:
            return failure("不支持的设置键「\(key)」")
        }
        let after = aiSettingValue(key: key)
        let payload: [String: Any] = [
            "ok": true,
            "executed": true,
            "action": "app.setting.set",
            "key": key,
            "before": before,
            "after": after
        ]
        return success(payload, summary: "\(key)：\(before) → \(after)", photoIDs: [])
    }

    func aiSettingValue(key: String) -> String {
        let settings = AppSettings.shared
        switch key {
        case "appearance": return settings.appearance.rawValue
        case "grid_columns": return String(settings.defaultGridColumns)
        case "video.autoplay": return settings.autoPlayVideo ? "true" : "false"
        case "video.mute_by_default": return settings.muteVideoByDefault ? "true" : "false"
        case "viewer.filmstrip": return settings.viewerFilmstrip ? "true" : "false"
        default: return "?"
        }
    }

    private func aiSettingDisplay(_ value: Any?) -> String {
        switch value {
        case let flag as Bool: return flag ? "true" : "false"
        case let number as Int: return String(number)
        case let text as String: return text
        default: return "?"
        }
    }

    // MARK: - 导出（原生动作）

    /// 默认写到 `~/Downloads/拾光导出-日期`；也接受用户目录下的绝对路径。
    private func aiExportFolder(_ args: [String: Any]) -> URL? {
        if let raw = AILibraryTools.string(args["folder"]),
           !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            let folder = URL(fileURLWithPath: expanded).standardizedFileURL
            guard folder.path.hasPrefix(NSHomeDirectory()) else { return nil }
            return folder
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return downloads.appendingPathComponent("拾光导出-\(formatter.string(from: Date()))",
                                                isDirectory: true)
    }

    private func exportForAITool(_ args: [String: Any], targets: [String]) async -> AIToolExecution {
        var ids: [UUID] = []
        for raw in targets {
            guard let ref = AIRef(rawValue: raw), ref.kind == .photo,
                  let first = ref.components.first,
                  let id = UUID(uuidString: first) else { continue }
            ids.append(id)
        }
        guard !ids.isEmpty else {
            return failure("app.export.run 需要 photo ref；先用 search 拿到照片")
        }
        guard let folder = aiExportFolder(args) else {
            return failure("导出目录必须在用户目录下，例如 ~/Downloads/拾光导出")
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return failure("无法创建导出目录：\(folder.path)")
        }
        let result = await exportForAI(photoIDs: ids, to: folder, options: exportOptions)
        let payload: [String: Any] = [
            "ok": result.failed == 0 && result.exported > 0,
            "executed": result.exported > 0,
            "action": "app.export.run",
            "requested": ids.count,
            "exported": result.exported,
            "failed": result.failed,
            "folder": folder.path
        ]
        let summary = result.failed == 0
            ? "已导出 \(result.exported) 项到 \(folder.lastPathComponent)"
            : "已导出 \(result.exported) 项，\(result.failed) 项失败"
        return AIToolExecution(json: Self.aiCommandJSONString(payload) ?? "{\"ok\":false}",
                               summary: summary,
                               photoIDs: [])
    }

    /// 与 `performExport(to:)` 同一条导出管线，但等待完成并返回计数，不弹面板、不改选择态。
    private func exportForAI(photoIDs: [UUID],
                             to folder: URL,
                             options: ExportOptions) async -> (exported: Int, failed: Int) {
        let items = photos(forIDs: photoIDs)
        var exported = 0
        var failed = 0
        for (index, photo) in items.enumerated() {
            let name = exportFilename(for: photo, index: index, options: options)
            let destination = uniqueDestination(folder.appendingPathComponent(name))
            do {
                if photo.isCloud {
                    try await downloadCloudItem(photo, to: destination)
                } else if options.exportOriginal,
                          let original = unmodifiedOriginalURL(for: photo) {
                    try copyFile(original, to: destination)
                } else if photo.isVideo {
                    try ImageTransform.export(photo: photo, to: destination)
                } else if options.format != .original || options.maxDimension > 0 {
                    try exportRendered(photo: photo, to: destination, options: options)
                } else {
                    try ImageTransform.export(photo: photo, to: destination)
                }
                exportLivePhotoCompanion(for: photo, alongside: destination)
                exported += 1
            } catch {
                failed += 1
            }
        }
        return (exported, failed)
    }
}
