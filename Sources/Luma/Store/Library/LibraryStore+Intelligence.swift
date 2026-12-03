import Foundation
import LumaContentCore

/// 场景总览用的汇总：数量与封面各一次遍历算完。
struct SceneSummary {
    var counts: [String: Int] = [:]
    var covers: [String: PhotoItem] = [:]
    /// 封面候选 ID：系统图库索引模式下内存里没有照片对象，用它在索引里补封面。
    var coverIDs: [String: UUID] = [:]
}

/// 端侧智能分析：场景标签、OCR 文字与相似照片检索。本地图库写入数据库；
/// 系统图库（`systemAnalysisIndex`）的结果写入 `system_analysis`，网盘（`CloudBrowserModel.analysis`）写入 `cloud_assets`。
extension LibraryStore {
    // MARK: - 分析索引

    /// 打开图库后把已分析结果读入内存（只含标签与文字，不含特征向量）。
    func loadAnalysisIndex() {
        guard !isSystemScope, !isCloudScope, let store = metadataStore else {
            analysisIndex = [:]
            return
        }
        let rows = store.loadAnalysisIndex()
        var index: [UUID: PhotoAnalysis] = [:]
        index.reserveCapacity(rows.count)
        for row in rows {
            let labels = Set(row.labels.split(separator: " ").map { $0.lowercased() })
            index[row.id] = PhotoAnalysis(labels: labels,
                                          text: row.text,
                                          searchBlob: (row.labels + " " + row.text).lowercased())
        }
        analysisIndex = index
        sceneCountsCacheKey = nil
    }

    var canAnalyzeIntelligence: Bool {
        !isSystemScope && !isCloudScope && !needsLibrarySetup && metadataStore != nil
    }

    var analyzedCount: Int { analysisIndex.count }

    /// 当前范围是否依赖端侧分析结果（场景 / 图内文字）。
    var isAnalysisScope: Bool {
        switch sidebarItem {
        case .scene, .ocrTexts, .systemScene, .systemOcrTexts: return true
        default: return false
        }
    }

    /// 输入搜索词时按需载入人物名单，并把自然语言扩展成标准标签。
    func prepareSemanticSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        loadFaceDataIfNeeded()
        guard !query.isEmpty else {
            tasks.cancel(.semanticSearch)
            semanticSearchQuery = ""
            if !semanticSearchTags.isEmpty { semanticSearchTags = [] }
            return
        }
        if query == semanticSearchQuery, tasks.isRunning(.semanticSearch) { return }
        semanticSearchQuery = query
        tasks.cancel(.semanticSearch)
        guard AppSettings.shared.visionSemanticSearch else {
            if !semanticSearchTags.isEmpty { semanticSearchTags = [] }
            return
        }
        // 词表直配先立即生效，模型扩展结果随后补齐。
        let lexical = PhotoTagCatalog.shared?.searchTitles(for: query) ?? []
        if lexical != semanticSearchTags { semanticSearchTags = lexical }
        tasks.adopt(.semanticSearch, Task { [weak self] in
            let expanded = await Task.detached(priority: .userInitiated) {
                SigLIPEngine.shared.expand(query: query)
            }.value
            guard let self, !Task.isCancelled, self.semanticSearchQuery == query else { return }
            var merged: [String] = []
            for tag in lexical + expanded where !merged.contains(tag) { merged.append(tag) }
            if merged != self.semanticSearchTags { self.semanticSearchTags = merged }
            self.tasks.finish(.semanticSearch)
        })
    }

    /// 信息面板「画面」一行：按标签目录顺序展示模型命中的中文标签。
    func photoTagTitles(for photo: PhotoItem) -> [String] {
        guard let analysis = analysisIndex[photo.id]
                ?? cloudModel.analysis[photo.id]
                ?? systemAnalysisIndex[photo.id] else { return [] }
        return SigLIPEngine.shared.canonicalTitles(from: analysis.labels)
    }

    /// 端侧分析出的场景中文名，用于信息面板的「智能标签」。
    /// 网盘与系统图库的识别结果只在内存里，这里一并读取。
    func sceneTitles(for photo: PhotoItem) -> [String] {
        guard let analysis = analysisIndex[photo.id]
                ?? cloudModel.analysis[photo.id]
                ?? systemAnalysisIndex[photo.id] else { return [] }
        return SceneCatalog.categories
            .filter { SceneCatalog.matches($0, analysis: analysis, photo: photo) }
            .map(\.title)
    }

    func ocrText(for photoID: UUID) -> String? {
        let text = (analysisIndex[photoID]
                    ?? cloudModel.analysis[photoID]
                    ?? systemAnalysisIndex[photoID])?.text
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// 内置地标表命中的地标名（坐标优先，其次 POI 文字），用于信息面板与场景判定。
    func landmarkName(for photo: PhotoItem) -> String? {
        SceneCatalog.landmarkName(for: photo)
    }

    /// 只分析当前这一张照片（例如在信息面板里点「分析此照片」）。
    func analyzeSinglePhoto(_ photoID: UUID) {
        guard canAnalyzeIntelligence, let store = metadataStore else {
            showToast("智能分析仅支持拾光本地图库")
            return
        }
        guard let photo = photos.first(where: { $0.id == photoID }) else {
            showToast("智能分析仅支持拾光本地图库中的照片与视频")
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let analyzed = await Task.detached(priority: .utility) {
                await MediaIntelligence.analyze(photo)
            }.value
            guard let result = analyzed else {
                self.showToast(photo.isVideo ? "无法分析这个视频" : "无法分析这张照片")
                return
            }
            let labels = Set(result.labels.split(separator: " ").map(String.init))
            self.analysisIndex[photoID] = PhotoAnalysis(
                labels: labels,
                text: result.text,
                searchBlob: (result.labels + " " + result.text).lowercased()
            )
            store.saveAnalysis([(photoID, result.labels, result.text, result.feature)])
            self.sceneCountsCacheKey = nil
            self.writeAutoKeywords([photoID: self.autoKeywordTitles(in: result.labels, ocrText: result.text)],
                                   before: [photoID: photo],
                                   indexByID: self.photoIndexByID(),
                                   managed: self.autoKeywordVocabulary(),
                                   recordUndo: true)
        }
    }

    // MARK: - 颜色 / 服饰写进关键词

    /// 分析标签里需要直接写进关键词的项。
    /// 颜色和服饰合成一个关键词（如「黑色丝袜」「酒红连衣裙」），不再各存一条；
    /// 只有颜色或只有服饰时，才单独记那一个。
    func autoKeywordTitles(in labels: String, ocrText: String? = nil) -> [String] {
        guard AppSettings.shared.visionAutoKeywords else { return [] }
        guard let catalog = PhotoTagCatalog.shared else { return [] }
        let limit = max(1, AppSettings.shared.visionAutoKeywordLimit)
        var colors: [String] = []
        var garments: [String] = []
        var seen: Set<String> = []
        // 保留识别结果的先后顺序：颜色是主色优先，服饰是得分高的优先。
        for token in labels.split(separator: " ") {
            let title = String(token)
            guard seen.insert(title).inserted,
                  let group = catalog.definition(for: title)?.group else { continue }
            if group == "color" {
                colors.append(title)
            } else if group == "garment" {
                garments.append(title)
            }
        }
        var titles: [String]
        if let primary = colors.first {
            titles = garments.isEmpty
                ? Array(colors.prefix(min(2, limit)))
                : Array(garments.prefix(limit)).map { primary + $0 }
        } else {
            titles = Array(garments.prefix(limit))
        }
        // 发票号、门票编码这类内容用 OCR 直接进关键词比标签更准。
        if AppSettings.shared.visionOCRToKeywords,
           let ocrText, titles.count < limit {
            let extras = Self.ocrKeywordCandidates(ocrText, limit: min(2, limit - titles.count))
            for extra in extras where !titles.contains(extra) {
                titles.append(extra)
            }
        }
        return Array(titles.prefix(limit))
    }

    /// 从 OCR 文本里挑短词：按行与标点切开，去掉过长过短的碎片。
    private static func ocrKeywordCandidates(_ text: String, limit: Int) -> [String] {
        let separators = CharacterSet.newlines
            .union(.punctuationCharacters)
            .union(.whitespaces)
        var seen: Set<String> = []
        return text
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { (2...16).contains($0.count) }
            .filter { seen.insert($0).inserted }
            .prefix(max(1, limit))
            .map { $0 }
    }

    /// 识别自动写过的关键词全集：颜色、服饰，以及两者的所有组合。
    /// 用来在重扫时把之前分开写的「红色」「丝袜」换成「红色丝袜」。
    func autoKeywordVocabulary() -> Set<String> {
        guard let catalog = PhotoTagCatalog.shared else { return [] }
        var colors: [String] = []
        var garments: [String] = []
        for tag in catalog.tags {
            switch tag.group {
            case "color": colors.append(tag.title)
            case "garment": garments.append(tag.title)
            default: break
            }
        }
        var vocabulary = Set(colors)
        vocabulary.formUnion(garments)
        for color in colors {
            for garment in garments { vocabulary.insert(color + garment) }
        }
        return vocabulary
    }

    /// 照片 ID → 数组下标。批量识别前取一次，避免每张照片都线性查找一遍。
    func photoIndexByID() -> [UUID: Int] {
        var index: [UUID: Int] = [:]
        index.reserveCapacity(photos.count)
        for (position, photo) in photos.enumerated() { index[photo.id] = position }
        return index
    }

    /// 把颜色 / 服饰关键词同步到照片上：先摘掉识别自动写过的旧关键词（分离的「红色」「丝袜」），
    /// 再补上这次的结果（「红色丝袜」），用户自己加的关键词不动。
    /// `before` 是写入前的照片快照；一次识别只记一步撤销，命中面过大时不记，
    /// 避免撤销栈里塞进几万份快照。
    func writeAutoKeywords(_ additions: [UUID: [String]],
                           before: [UUID: PhotoItem],
                           indexByID: [UUID: Int],
                           managed: Set<String>,
                           recordUndo: Bool) {
        guard !additions.isEmpty else { return }
        var beforePhotos: [UUID: PhotoItem] = [:]
        var changed = 0
        for (id, titles) in additions where !titles.isEmpty {
            guard let index = indexByID[id], photos.indices.contains(index),
                  photos[index].id == id else { continue }
            let original = photos[index].keywords ?? []
            var list = original.filter { keyword in
                !managed.contains(keyword) || titles.contains(keyword)
            }
            for title in titles where !list.contains(title) { list.append(title) }
            guard list != original else { continue }
            photos[index].keywords = list
            if let snapshot = before[id] { beforePhotos[id] = snapshot }
            changed += 1
        }
        guard changed > 0 else { return }
        save()
        guard recordUndo, beforePhotos.count <= 3000 else { return }
        self.recordUndo("写入颜色与服饰关键词", beforePhotos: beforePhotos)
    }

    /// 还没有分析，或分析结果来自旧版 Vision 标签（缺少 SigLIP 版本标记）。
    func needsReanalysis(_ id: UUID) -> Bool {
        guard let analysis = analysisIndex[id] else { return true }
        return !analysis.labels.contains(PhotoTagCatalog.sentinel)
    }

    var pendingAnalysisCount: Int {
        photos.lazy.filter { $0.deletedAt == nil && self.needsReanalysis($0.id) }.count
    }

    /// 逐张分析本地照片：场景分类 + OCR 文字 + 二维码 / 条码 + 特征向量，结果分批写入图库数据库。
    /// `force` 为真时对目标照片重跑一遍，让新增识别项（码、证件照）对历史照片也生效。
    /// `in` 限定范围（相簿 / 文件夹），为空时分析整库。
    func analyzeIntelligence(force: Bool = false, in scopeItem: SidebarItem? = nil) {
        guard canAnalyzeIntelligence, let store = metadataStore else {
            showToast("智能分析仅支持拾光本地图库")
            return
        }
        guard !isAnalyzingIntelligence else {
            showToast("正在进行内容分析，完成后再试")
            return
        }
        let pool = scopeItem.map { photos(for: $0) } ?? photos
        let scopeTitle = scopeItem.map { self.analysisScopeTitle(for: $0) }
        var targets = pool.filter {
            $0.deletedAt == nil && (force || self.needsReanalysis($0.id))
        }
        // 重跑时默认只补还没标签的照片；关掉这个开关才覆盖已有自动标签。
        if force, AppSettings.shared.visionOnlyUnlabeled {
            targets = targets.filter { (self.analysisIndex[$0.id]?.labels.isEmpty ?? true) }
        }
        guard !targets.isEmpty else {
            if let scopeTitle {
                showToast("「\(scopeTitle)」里没有可分析的照片或视频")
            } else {
                showToast(force ? "图库里没有可分析的照片或视频" : "所有照片与视频都已完成内容分析")
            }
            return
        }

        isAnalyzingIntelligence = true
        intelligenceCancelled = false
        intelligenceDone = 0
        intelligenceTotal = targets.count
        sceneCountsCacheKey = nil
        // 进统一任务中心：侧边栏底部任务条与详情浮层都能看到这次识别，也能从那里取消。
        let libraryPath = (LibraryPaths.containerLibraryURL ?? LibraryPaths.root)
            .standardizedFileURL.path
        let jobID = beginSourceJob(
            SourceJob(sourceID: .library(libraryPath),
                      kind: .analyze,
                      title: scopeTitle.map { "场景匹配：\($0)" } ?? "分析本地图库内容"),
            cancel: { [weak self] in
                Task { @MainActor in self?.cancelIntelligenceAnalysis() }
            }
        )
        // 一开始就带总数：任务卡立刻显示 0 / N 与百分比，而不是转圈等第一张结果。
        updateSourceJob(jobID,
                        completed: 0,
                        total: targets.count,
                        message: "准备分析 \(targets.count) 项")

        tasks.adopt(.intelligence, Task { [weak self] in
            guard let self else { return }
            var buffer: [(id: UUID, labels: String, text: String, feature: Data?)] = []
            buffer.reserveCapacity(16)
            let startedAt = Date()
            // 颜色 / 服饰边识别边写关键词：每 128 张落一次盘，长任务也能看到照片上陆续出现标签。
            let keywordIndex = self.photoIndexByID()
            let keywordVocabulary = self.autoKeywordVocabulary()
            var keywordAdds: [UUID: [String]] = [:]
            var keywordBefore: [UUID: PhotoItem] = [:]
            for (index, photo) in targets.enumerated() {
                if self.intelligenceCancelled || Task.isCancelled { break }
                let result = await Task.detached(priority: .utility) {
                    await MediaIntelligence.analyze(photo)
                }.value
                if let result {
                    let labels = Set(result.labels.split(separator: " ").map(String.init))
                    self.analysisIndex[photo.id] = PhotoAnalysis(
                        labels: labels,
                        text: result.text,
                        searchBlob: (result.labels + " " + result.text).lowercased()
                    )
                    buffer.append((photo.id, result.labels, result.text, result.feature))
                    if buffer.count >= 16 {
                        store.saveAnalysis(buffer)
                        buffer.removeAll(keepingCapacity: true)
                    }
                    let auto = self.autoKeywordTitles(in: result.labels, ocrText: result.text)
                    if !auto.isEmpty {
                        keywordAdds[photo.id] = auto
                        keywordBefore[photo.id] = photo
                    }
                }
                if keywordAdds.count >= 128 {
                    self.writeAutoKeywords(keywordAdds,
                                           before: keywordBefore,
                                           indexByID: keywordIndex,
                                           managed: keywordVocabulary,
                                           recordUndo: false)
                    keywordAdds.removeAll(keepingCapacity: true)
                    keywordBefore.removeAll(keepingCapacity: true)
                }
                self.intelligenceDone = index + 1
                if index % 8 == 0 {
                    self.sceneCountsCacheKey = nil
                }
                // 每张都上报：数量不多时也能马上看到 1 / N，并带上当前文件与预计剩余。
                self.updateSourceJob(jobID,
                                     completed: index + 1,
                                     total: targets.count,
                                     message: self.analysisJobMessage(done: index + 1,
                                                                      total: targets.count,
                                                                      filename: photo.filename,
                                                                      startedAt: startedAt))
            }
            if !buffer.isEmpty { store.saveAnalysis(buffer) }
            self.writeAutoKeywords(keywordAdds,
                                   before: keywordBefore,
                                   indexByID: keywordIndex,
                                   managed: keywordVocabulary,
                                   recordUndo: true)

            self.sceneCountsCacheKey = nil
            self.isAnalyzingIntelligence = false
            self.tasks.finish(.intelligence)
            let analysed = self.intelligenceDone
            self.intelligenceTotal = 0
            self.intelligenceDone = 0
            if self.intelligenceCancelled {
                self.cancelSourceJob(jobID)
                self.intelligenceCancelled = false
                self.showToast("已停止内容分析，已分析 \(analysed) 张")
            } else {
                self.finishSourceJob(jobID, message: "已分析 \(analysed) 张")
                if let scopeTitle {
                    self.showToast("「\(scopeTitle)」场景匹配完成，共 \(analysed) 张")
                } else {
                    self.showToast("内容分析完成，共分析 \(analysed) 张")
                }
            }
        })
    }

    func cancelIntelligenceAnalysis() {
        intelligenceCancelled = true
        tasks.cancel(.intelligence)
    }

    /// 侧边栏相簿 / 文件夹：只对范围内照片做场景匹配（场景标签 + 图内文字 + 特征向量），
    /// 已有结果的也会重跑一遍，方便按相簿核对内容。
    func analyzeSceneMatches(albumID: UUID? = nil, folderID: UUID? = nil) {
        if let albumID {
            analyzeIntelligence(force: true, in: .album(albumID))
        } else if let folderID {
            analyzeIntelligence(force: true, in: .folder(folderID))
        }
    }

    /// 分析任务与提示文案用的范围名。
    private func analysisScopeTitle(for item: SidebarItem) -> String {
        switch item {
        case .album(let id): return albums.first { $0.id == id }?.name ?? "相簿"
        case .folder(let id): return folders.first { $0.id == id }?.name ?? "文件夹"
        default: return sidebarTitle
        }
    }

    /// 重新分析全部照片：二维码 / 条码与证件照是新增识别项，历史分析结果需要覆盖更新。
    func reanalyzeIntelligence() {
        analyzeIntelligence(force: true)
    }

    /// 清空全部照片内容分析结果（标签 / 文字 / 特征向量）：内存索引与数据库一并删除，不会自动重新分析。
    /// 界面上先做二次确认；入口只在未分析时可见，这里再挡一道。
    func resetIntelligenceAnalysis() {
        guard canAnalyzeIntelligence, let store = metadataStore else {
            showToast("智能分析仅支持拾光本地图库")
            return
        }
        guard !isAnalyzingIntelligence else {
            showToast("请先停止正在进行的分析")
            return
        }
        guard !analysisIndex.isEmpty else {
            showToast("还没有照片内容分析结果")
            return
        }
        analysisIndex = [:]
        store.purgeAnalysis()
        sceneCountsCacheKey = nil
        sceneSummaryCacheKey = nil
        showToast("已清空照片内容分析结果")
    }

    // MARK: - 系统图库的端侧识别（内存 + 落库缓存）

    /// 系统图库同样支持端侧场景 / 文字识别，结果写入当前图库的 `system_analysis`，不写 Apple 的数据库。
    var canAnalyzeSystemContent: Bool {
        isSystemScope && !needsLibrarySetup
    }

    var systemAnalyzedCount: Int { systemAnalysisIndex.count }

    /// 当前系统图库里还没识别过的照片数（结果按索引签名、窗口与识别数量缓存）。
    var systemPendingAnalysisCount: Int {
        guard isSystemScope else { return 0 }
        let key = "\(systemIndexSignature)-\(systemPhotos.count)-\(systemAnalysisIndex.count)"
        if key == systemPendingAnalysisCacheKey { return systemPendingAnalysisCache }
        let total: Int
        if let index = systemIndex {
            // 索引模式：用一条 COUNT 查询拿到整库照片数，不把整库读进内存。
            var query = SystemQuery()
            query.scope = .all
            query.onlyPhotos = true
            total = index.summary(query).total
        } else {
            total = systemPhotos.lazy.filter { $0.deletedAt == nil && !$0.isVideo }.count
        }
        let value = max(0, total - systemAnalysisIndex.count)
        systemPendingAnalysisCacheKey = key
        systemPendingAnalysisCache = value
        return value
    }

    /// 系统图库重新载入或出现新照片后调用：只有用户本次运行中主动开启过识别，才继续处理新增照片。
    /// 打开图库默认不扫描场景，避免一进来就占满 CPU。
    func resumeSystemAnalysisIfNeeded() {
        guard systemAnalysisAutoResume,
              canAnalyzeSystemContent,
              !systemAnalysisIndex.isEmpty,
              !isAnalyzingSystemContent,
              systemPendingAnalysisCount > 0 else { return }
        analyzeSystemContent()
    }

    /// 单批解码数量：控制每次取多少张，避免长任务占满内存。
    static let systemAnalysisPageSize = 200

    /// 识别任务的进度文案：当前文件 + 预计剩余。
    /// 样本太少时不给剩余时间，避免数字来回跳。
    func analysisJobMessage(done: Int,
                            total: Int,
                            filename: String?,
                            startedAt: Date) -> String {
        let name = (filename ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var text = name.isEmpty ? "已识别 \(done) / \(total)" : "正在识别 \(name)"
        let elapsed = Date().timeIntervalSince(startedAt)
        if done >= 8, total > done, elapsed > 4 {
            let remaining = elapsed / Double(done) * Double(total - done)
            text += " · 预计还需 \(JobDurationText.format(remaining))"
        }
        return text
    }

    /// 在后台持续识别系统图库：结果逐张出现，增量刷新侧边栏与场景总览；
    /// 识别位置按图库记录，关库 / 切库 / 重启后会从断点继续，而不是从头扫描。
    /// 传入 `scopeItem`（系统相簿 / 文件夹）时只识别这个范围，不影响整库断点。
    func analyzeSystemContent(in scopeItem: SidebarItem? = nil) {
        guard canAnalyzeSystemContent else {
            showToast("内容识别仅在系统图库范围可用")
            return
        }
        guard !isAnalyzingSystemContent else {
            showToast("正在进行识别，完成后再试")
            return
        }
        // 先把落库结果读回内存，避免把已识别过的照片当成新照片重跑。
        hydrateSystemCacheIfNeeded()
        if let scopeItem {
            startScopedSystemAnalysis(for: scopeItem)
            return
        }
        let pending = systemPendingAnalysisCount
        guard pending > 0 else {
            showToast("当前系统图库的照片都已完成识别")
            return
        }
        systemAnalysisAutoResume = true
        persistSystemAnalysisAutoResume(true)
        isAnalyzingSystemContent = true
        systemAnalysisCancelled = false
        systemAnalysisDone = 0
        systemAnalysisTotal = pending
        // 与本地图库识别一致：进统一任务中心，任务条 / 详情浮层都能看到进度并取消。
        let libraryPath = systemLibraryPath
            ?? (LibraryPaths.containerLibraryURL ?? LibraryPaths.root).standardizedFileURL.path
        let jobID = beginSourceJob(
            SourceJob(sourceID: .library(libraryPath),
                      kind: .analyze,
                      title: "识别系统图库场景"),
            cancel: { [weak self] in
                Task { @MainActor in self?.cancelSystemContentAnalysis() }
            }
        )
        // 一开始就带总数：任务卡立刻显示 0 / N 与百分比，而不是转圈等第一批结果。
        updateSourceJob(jobID,
                        completed: 0,
                        total: max(1, systemAnalysisTotal),
                        message: "准备识别 \(systemAnalysisTotal) 张")

        let index = systemIndex
        // 只取照片，和本地图库的识别范围一致（视频不参与）。
        var indexQuery = SystemQuery()
        indexQuery.onlyPhotos = true
        let pageSize = Self.systemAnalysisPageSize

        tasks.adopt(.systemAnalysis, Task { [weak self] in
            guard let self else { return }
            // 等缓存读回后再开始：已识别的照片直接跳过。
            if let hydration = self.tasks.task(.systemAnalysisHydration) { await hydration.value }

            var cursor = self.systemAnalysisSavedOffset
            var wrappedToStart = false
            var idlePages = 0
            var pendingRows: [(id: UUID, labels: String, text: String, feature: Data?)] = []
            var keywordAdds: [UUID: [String]] = [:]
            var remaining = self.systemPendingAnalysisCount
            self.systemAnalysisTotal = max(1, remaining)
            let startedAt = Date()

            while !Task.isCancelled && !self.systemAnalysisCancelled {
                let pageStart = cursor
                let batch: [PhotoItem]
                let nextCursor: Int
                if let index {
                    let page = await Task.detached(priority: .utility) {
                        index.page(indexQuery, offset: cursor, limit: pageSize)
                    }.value
                    if page.isEmpty {
                        // 已经扫到队尾：回到开头再补一遍新照片，只绕一圈。
                        if wrappedToStart { break }
                        wrappedToStart = true
                        cursor = 0
                        self.saveSystemAnalysisOffset(0)
                        continue
                    }
                    nextCursor = cursor + page.count
                    batch = page.filter {
                        $0.deletedAt == nil && !$0.isVideo && self.systemAnalysisIndex[$0.id] == nil
                    }
                } else {
                    let candidates = self.systemPhotos.lazy.filter {
                        $0.deletedAt == nil && !$0.isVideo && self.systemAnalysisIndex[$0.id] == nil
                    }.prefix(pageSize)
                    batch = Array(candidates)
                    if batch.isEmpty { break }
                    nextCursor = cursor + batch.count
                }
                cursor = nextCursor

                var produced = 0
                for photo in batch {
                    if self.systemAnalysisCancelled || Task.isCancelled { break }
                    if let row = await self.analyzeSystemPhoto(photo) {
                        // 识别结果写入当前图库数据库，重开图库不必重新分析。
                        pendingRows.append(row)
                        let auto = self.autoKeywordTitles(in: row.labels, ocrText: row.text)
                        if !auto.isEmpty { keywordAdds[photo.id] = auto }
                        if pendingRows.count >= 16 {
                            self.persistSystemAnalysis(pendingRows)
                            pendingRows.removeAll(keepingCapacity: true)
                        }
                        produced += 1
                        remaining = max(0, remaining - 1)
                    }
                    self.systemAnalysisDone += 1
                    // 每张都上报：照片不多时也能立刻看到 1 / N，并带上当前文件与预计剩余。
                    let done = self.systemAnalysisDone
                    let total = max(1, self.systemAnalysisTotal)
                    self.updateSourceJob(jobID,
                                         completed: done,
                                         total: total,
                                         message: self.analysisJobMessage(done: done,
                                                                          total: total,
                                                                          filename: photo.filename,
                                                                          startedAt: startedAt))
                    // 让界面按张刷新：场景行与「包含文字」会随识别进度逐步出现。
                    await Task.yield()
                }
                if produced == 0 {
                    idlePages += 1
                    // 连续几页都没有产出（例如全部无法解码）就收工，避免原地打转。
                    if idlePages > 6 { break }
                } else {
                    idlePages = 0
                }
                // 处理完一页就落一次续跑位置；中途暂停保留本页起点，下次先补完这一页。
                if index != nil {
                    let interrupted = self.systemAnalysisCancelled || Task.isCancelled
                    self.saveSystemAnalysisOffset(interrupted ? pageStart : cursor)
                }
                self.systemAnalysisTotal = self.systemAnalysisDone + remaining
                if remaining <= 0 { break }
            }

            self.persistSystemAnalysis(pendingRows)
            self.applySystemAutoKeywords(keywordAdds)
            self.isAnalyzingSystemContent = false
            self.tasks.finish(.systemAnalysis)
            let analysed = self.systemAnalysisDone
            self.systemAnalysisTotal = 0
            self.systemAnalysisDone = 0
            if self.systemAnalysisCancelled {
                self.cancelSourceJob(jobID)
                self.systemAnalysisCancelled = false
                self.showToast("已停止识别，本次识别 \(analysed) 张（已缓存到图库）")
            } else {
                self.finishSourceJob(jobID, message: "已识别 \(analysed) 张")
                if self.systemPendingAnalysisCount == 0 {
                    // 全部完成：清掉断点与自动续跑标记，下次从最新的照片重新找增量。
                    self.saveSystemAnalysisOffset(0)
                    self.systemAnalysisAutoResume = false
                    self.persistSystemAnalysisAutoResume(false)
                }
                self.showToast("识别完成，共 \(self.systemAnalysisIndex.count) 张（已缓存到图库）")
            }
        })
    }

    func cancelSystemContentAnalysis() {
        // 用户明确停止后不再自动续跑；断点保留，下次点「继续识别」从原位置接着来。
        systemAnalysisAutoResume = false
        persistSystemAnalysisAutoResume(false)
        systemAnalysisCancelled = true
        tasks.cancel(.systemAnalysis)
    }

    // MARK: - 系统图库：按相簿 / 文件夹做场景匹配

    /// 侧边栏系统图库相簿 / 文件夹：只识别这个范围，结果写进当前图库的 `system_analysis`。
    func analyzeSystemSceneMatches(albumID: Int64? = nil, folderID: Int64? = nil) {
        if let albumID {
            analyzeSystemContent(in: .systemAlbum(albumID))
        } else if let folderID {
            analyzeSystemContent(in: .systemFolder(folderID))
        }
    }

    /// 范围识别：索引可用时按 `SystemQueryScope` 分页取。
    /// 大图库（索引模式）里 `SystemAlbumInfo.assetIDs` 是空的，成员只能走索引查询；
    /// 内存模式才退回 `photos(for:)` 的本地列表。
    private func startScopedSystemAnalysis(for item: SidebarItem) {
        let title = systemScopeTitle(for: item)
        let index = systemIndex
        let scope = item.systemQueryScope

        var query = SystemQuery()
        if let scope { query.scope = scope }
        query.onlyPhotos = true

        let memoryTargets: [PhotoItem] = (index == nil || scope == nil)
            ? photos(for: item).filter { $0.deletedAt == nil && !$0.isVideo }
            : []
        let total: Int
        if let index, scope != nil {
            total = index.summary(query).total
        } else {
            total = memoryTargets.count
        }
        guard total > 0 else {
            showToast("「\(title)」里没有可识别的照片")
            return
        }

        isAnalyzingSystemContent = true
        systemAnalysisCancelled = false
        systemAnalysisDone = 0
        systemAnalysisTotal = total
        let libraryPath = systemLibraryPath
            ?? (LibraryPaths.containerLibraryURL ?? LibraryPaths.root).standardizedFileURL.path
        let jobID = beginSourceJob(
            SourceJob(sourceID: .library(libraryPath),
                      kind: .analyze,
                      title: "场景匹配：\(title)"),
            cancel: { [weak self] in
                Task { @MainActor in self?.cancelSystemContentAnalysis() }
            }
        )
        updateSourceJob(jobID,
                        completed: 0,
                        total: max(1, total),
                        message: "准备识别 \(total) 张")

        tasks.adopt(.systemAnalysis, Task { [weak self] in
            guard let self else { return }
            if let hydration = self.tasks.task(.systemAnalysisHydration) { await hydration.value }

            var pendingRows: [(id: UUID, labels: String, text: String, feature: Data?)] = []
            var keywordAdds: [UUID: [String]] = [:]
            var done = 0
            let startedAt = Date()

            @MainActor func handle(_ photo: PhotoItem) async {
                if let row = await self.analyzeSystemPhoto(photo) {
                    pendingRows.append(row)
                    let auto = self.autoKeywordTitles(in: row.labels, ocrText: row.text)
                    if !auto.isEmpty { keywordAdds[photo.id] = auto }
                    if pendingRows.count >= 16 {
                        self.persistSystemAnalysis(pendingRows)
                        pendingRows.removeAll(keepingCapacity: true)
                    }
                }
                done += 1
                self.systemAnalysisDone = done
                self.updateSourceJob(jobID,
                                     completed: done,
                                     total: max(1, total),
                                     message: self.analysisJobMessage(done: done,
                                                                      total: max(1, total),
                                                                      filename: photo.filename,
                                                                      startedAt: startedAt))
                await Task.yield()
            }

            if let index, scope != nil {
                var offset = 0
                let pageSize = 200
                while !self.systemAnalysisCancelled && !Task.isCancelled {
                    let page = await Task.detached(priority: .utility) {
                        index.page(query, offset: offset, limit: pageSize)
                    }.value
                    if page.isEmpty { break }
                    for photo in page {
                        if self.systemAnalysisCancelled || Task.isCancelled { break }
                        await handle(photo)
                    }
                    offset += page.count
                    if page.count < pageSize { break }
                }
            } else {
                for photo in memoryTargets {
                    if self.systemAnalysisCancelled || Task.isCancelled { break }
                    await handle(photo)
                }
            }

            self.persistSystemAnalysis(pendingRows)
            self.applySystemAutoKeywords(keywordAdds)
            self.isAnalyzingSystemContent = false
            self.tasks.finish(.systemAnalysis)
            let analysed = self.systemAnalysisDone
            self.systemAnalysisTotal = 0
            self.systemAnalysisDone = 0
            if self.systemAnalysisCancelled {
                self.cancelSourceJob(jobID)
                self.systemAnalysisCancelled = false
                self.showToast("已停止识别，本次识别 \(analysed) 张（已缓存到图库）")
            } else {
                self.finishSourceJob(jobID, message: "已识别 \(analysed) 张")
                self.showToast("「\(title)」场景匹配完成，共 \(analysed) 张")
            }
        })
    }

    /// 单张系统图库照片的端侧识别：更新内存索引，返回待落库的一行。
    private func analyzeSystemPhoto(_ photo: PhotoItem) async
        -> (id: UUID, labels: String, text: String, feature: Data?)? {
        let result = await Task.detached(priority: .utility) {
            PhotoIntelligence.analyze(photo)
        }.value
        guard let result else { return nil }
        let labels = Set(result.labels.split(separator: " ").map(String.init))
        systemAnalysisIndex[photo.id] = PhotoAnalysis(
            labels: labels,
            text: result.text,
            searchBlob: (result.labels + " " + result.text).lowercased()
        )
        return (photo.id, result.labels, result.text, result.feature)
    }

    private func systemScopeTitle(for item: SidebarItem) -> String {
        switch item {
        case .systemAlbum(let id): return systemAlbum(id: id)?.name ?? "系统相簿"
        case .systemFolder(let id): return systemFolders.first { $0.id == id }?.name ?? "系统文件夹"
        default: return sidebarTitle
        }
    }

    /// 把自动标签批量写进系统照片的拾光叠加元数据。
    /// 逐张走 `setSystemKeywords` 会推进上百次 contentRevision，这里合成一次刷新。
    private func applySystemAutoKeywords(_ additions: [UUID: [String]]) {
        guard canEditNativeOverlay, let store = metadataStore, !additions.isEmpty else { return }
        var written: [UUID: [String]] = [:]
        for (id, titles) in additions where !titles.isEmpty {
            var overlay = systemOverlays[id] ?? AssetOverlay()
            var list = overlay.keywords ?? []
            let original = list
            for title in titles where !list.contains(title) { list.append(title) }
            guard list != original else { continue }
            overlay.keywords = list
            systemOverlays[id] = overlay
            store.saveOverlay(id, overlay)
            systemRecentPhotos[id] = nil
            written[id] = list
        }
        guard !written.isEmpty else { return }
        systemPhotos = systemPhotos.map(indexedKeywords(written))
        systemWindowPhotos = systemWindowPhotos.map(indexedKeywords(written))
        viewerStrip = viewerStrip.map(indexedKeywords(written))
        for (id, keywords) in written {
            guard var item = systemPhotoIndex[id] else { continue }
            item.keywords = keywords
            systemPhotoIndex[id] = item
        }
        systemQueryCacheSignature = nil
        systemFavoritesRevision &+= 1
        systemWindowRevision &+= 1
        contentRevision &+= 1
    }

    private func indexedKeywords(_ keywords: [UUID: [String]]) -> (PhotoItem) -> PhotoItem {
        { photo in
            guard let list = keywords[photo.id] else { return photo }
            var copy = photo
            copy.keywords = list
            return copy
        }
    }

    /// 清空系统图库的全部识别结果：内存索引、特征与 `system_analysis` 缓存一并删除，
    /// 断点与自动续跑标记同时作废；不会自动重新识别。界面上先做二次确认。
    func resetSystemAnalysis() {
        guard canAnalyzeSystemContent, let store = metadataStore, let path = systemLibraryPath else {
            showToast("内容识别仅在系统图库范围可用")
            return
        }
        guard !isAnalyzingSystemContent else {
            showToast("请先停止正在进行的识别")
            return
        }
        guard !systemAnalysisIndex.isEmpty else {
            showToast("还没有系统图库识别结果")
            return
        }
        systemAnalysisIndex = [:]
        systemFeatures = [:]
        systemAnalysisAutoResume = false
        systemPendingAnalysisCacheKey = nil
        sceneSummaryCacheKey = nil
        sceneCountsCacheKey = nil
        store.purgeSystemCache(libraryPath: path)
        contentRevision &+= 1
        showToast("已清空系统图库识别结果")
    }

    /// 从头重新识别系统图库全部照片：先清掉现有结果与断点，再立即开始（界面先做二次确认）。
    func restartSystemAnalysis() {
        guard canAnalyzeSystemContent else {
            showToast("内容识别仅在系统图库范围可用")
            return
        }
        resetSystemAnalysis()
        analyzeSystemContent()
    }

    // MARK: - 场景统计

    /// 场景总览（数量 + 封面）：各场景的照片数随照片内容与分析结果变化自动重算。
    /// 本地图库用落库的分析结果，系统图库用内存里的识别结果。
    var sceneSummary: SceneSummary {
        let key = sceneSummaryToken
        if key == sceneSummaryCacheKey { return sceneSummaryCache }
        // 启动分片补齐前整库还没齐，先不算：分片每提交一批都会让缓存失效。
        if !libraryIndexComplete, !isSystemScope { return sceneSummaryCache }
        let summary = Self.computeSceneSummary(
            system: isSystemScope,
            analysis: isSystemScope ? systemAnalysisIndex : analysisIndex,
            photosByID: systemPhotoIndex,
            windowPhotos: systemWindowPhotos,
            photos: photos,
            index: isSystemScope ? systemIndex : nil,
            overlays: systemOverlays,
            nativeKeywords: systemNativeKeywordIDMap,
            isNative: isNativeContainer
        )
        storeSceneSummary(summary, key: key)
        return summary
    }

    /// 汇总指纹：识别结果数量 / 图库内容版本 / 索引指纹变了就重算。
    var sceneSummaryToken: String {
        if isSystemScope {
            return "sys-\(systemPhotos.count)-\(systemAnalysisIndex.count)-\(systemIndexSignature)"
        }
        return "\(contentRevision)-\(analysisIndex.count)-\(libraryIndexComplete)"
    }

    /// 已经算好的场景汇总；冷启动时为 nil，界面据此先显示加载态再出卡片。
    var cachedSceneSummary: SceneSummary? {
        sceneSummaryToken == sceneSummaryCacheKey ? sceneSummaryCache : nil
    }

    /// 异步汇总：点开「场景」时逐条比对识别结果可能上万条，
    /// 放到后台算完再回到主线程写缓存，主线程不再被这段匹配卡住。
    func loadSceneSummary() async -> SceneSummary {
        let key = sceneSummaryToken
        if key == sceneSummaryCacheKey { return sceneSummaryCache }
        if !libraryIndexComplete, !isSystemScope { return sceneSummaryCache }
        let system = isSystemScope
        let analysis = system ? systemAnalysisIndex : analysisIndex
        guard !analysis.isEmpty else {
            let empty = SceneSummary()
            storeSceneSummary(empty, key: key)
            return empty
        }
        let photosByID = systemPhotoIndex
        let windowPhotos = systemWindowPhotos
        let snapshotPhotos = photos
        let index = system ? systemIndex : nil
        let overlays = systemOverlays
        let nativeKeywords = systemNativeKeywordIDMap
        let native = isNativeContainer
        let summary = await Task.detached(priority: .userInitiated) {
            Self.computeSceneSummary(system: system,
                                     analysis: analysis,
                                     photosByID: photosByID,
                                     windowPhotos: windowPhotos,
                                     photos: snapshotPhotos,
                                     index: index,
                                     overlays: overlays,
                                     nativeKeywords: nativeKeywords,
                                     isNative: native)
        }.value
        guard !Task.isCancelled else { return summary }
        storeSceneSummary(summary, key: key)
        return summary
    }

    private func storeSceneSummary(_ summary: SceneSummary, key: String) {
        sceneSummaryCacheKey = key
        sceneSummaryCache = summary
        sceneCountsCacheKey = key
        sceneCountsCache = summary.counts
    }

    /// 纯计算版本：可在后台线程跑（不读 Store 的可变状态，全部由调用方快照传入）。
    nonisolated static func computeSceneSummary(system: Bool,
                                                analysis: [UUID: PhotoAnalysis],
                                                photosByID: [UUID: PhotoItem],
                                                windowPhotos: [PhotoItem],
                                                photos: [PhotoItem],
                                                index: SystemIndex?,
                                                overlays: [UUID: AssetOverlay],
                                                nativeKeywords: [UUID: [String]],
                                                isNative: Bool) -> SceneSummary {
        var summary = SceneSummary()
        if system {
            // 系统图库只遍历已识别的照片，避免扫整库。
            // 索引模式下内存里只有当前窗口，这里绝不能逐张回查索引：
            // 十万级识别结果会变成十万次 SQL。
            var windowIndex: [UUID: PhotoItem] = [:]
            windowIndex.reserveCapacity(windowPhotos.count)
            for item in windowPhotos where windowIndex[item.id] == nil {
                windowIndex[item.id] = item
            }
            for (photoID, analysis) in analysis {
                let photo = photosByID[photoID] ?? windowIndex[photoID]
                if let photo, photo.deletedAt != nil || photo.isHidden { continue }
                for category in SceneCatalog.categories
                where SceneCatalog.matches(category, analysis: analysis, photo: photo) {
                    summary.counts[category.id, default: 0] += 1
                    if summary.coverIDs[category.id] == nil {
                        summary.coverIDs[category.id] = photoID
                    }
                    if summary.covers[category.id] == nil, let photo {
                        summary.covers[category.id] = photo
                    }
                }
            }
            // 索引模式下内存窗口通常不含封面照片，按候选 ID 从索引批量补齐。
            if let index {
                let missing = summary.coverIDs.filter { summary.covers[$0.key] == nil }
                if !missing.isEmpty {
                    let items = index.photos(ids: Array(missing.values))
                    let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    for (categoryID, photoID) in missing {
                        guard let item = byID[photoID] else { continue }
                        summary.covers[categoryID] = applyingOverlays(item,
                                                                      overlays: overlays,
                                                                      nativeKeywords: nativeKeywords,
                                                                      isNative: isNative)
                    }
                }
            }
        } else if !analysis.isEmpty {
            for photo in photos where photo.deletedAt == nil && !photo.isHidden {
                guard let item = analysis[photo.id] else { continue }
                for category in SceneCatalog.categories
                where SceneCatalog.matches(category, analysis: item, photo: photo) {
                    summary.counts[category.id, default: 0] += 1
                    if summary.covers[category.id] == nil {
                        summary.covers[category.id] = photo
                    }
                }
            }
        }
        return summary
    }

    /// 各场景的照片数；随照片内容与分析结果变化自动重算。
    var sceneCounts: [String: Int] { sceneSummary.counts }

    var hasAnyScene: Bool { sceneCounts.values.contains { $0 > 0 } }

    var ocrPhotoCount: Int {
        // 系统图库的识别结果只覆盖已识别照片，直接数索引即可。
        if isSystemScope {
            return systemAnalysisIndex.values.lazy.filter { !$0.text.isEmpty }.count
        }
        // 启动分片补齐前不计：这是 130 万级的整库扫描，会被每批提交反复触发。
        guard libraryIndexComplete else { return 0 }
        guard !analysisIndex.isEmpty else { return 0 }
        return photos.lazy.filter {
            $0.deletedAt == nil && !$0.isHidden && !(self.analysisIndex[$0.id]?.text.isEmpty ?? true)
        }.count
    }

    func photosMatchingScene(_ id: String) -> [PhotoItem] {
        guard let category = SceneCatalog.category(id: id) else { return [] }
        if isSystemScope {
            return systemAnalysisIndex.compactMap { photoID, analysis in
                guard let photo = systemPhoto(id: photoID),
                      photo.deletedAt == nil, !photo.isHidden,
                      SceneCatalog.matches(category, analysis: analysis, photo: photo) else { return nil }
                return photo
            }
        }
        return photos.filter { photo in
            guard photo.deletedAt == nil, !photo.isHidden,
                  let analysis = self.analysisIndex[photo.id] else { return false }
            return SceneCatalog.matches(category, analysis: analysis, photo: photo)
        }
    }

    /// 把已识别的场景生成为智能相簿，之后新照片分析完成会自动落入对应相簿。
    func createSceneSmartAlbums() {
        guard canAnalyzeIntelligence else {
            showToast("智能分析仅支持拾光本地图库")
            return
        }
        let counts = sceneCounts
        var created = 0
        for category in SceneCatalog.categories where (counts[category.id] ?? 0) > 0 {
            if smartAlbums.contains(where: { $0.name == category.title }) { continue }
            var album = SmartAlbum()
            album.name = category.title
            album.matchAll = true
            album.rules = [SmartRule(field: .scene, value: category.title)]
            smartAlbums.append(album)
            created += 1
        }
        guard created > 0 else {
            showToast(analyzedCount > 0 ? "场景智能相簿已是最新" : "请先分析照片内容")
            return
        }
        persistSmartAlbums()
        showToast("已生成 \(created) 个场景智能相簿")
    }

    // MARK: - 相似照片

    func findSimilarPhotos(to id: UUID) {
        // 网盘范围：用缩略图现算端侧特征，在内存里比较当前目录的照片。
        if isCloudScope {
            findSimilarCloudPhotos(to: id)
            return
        }
        // 系统图库：同样用缩略图现算特征，只在内存里比较已载入的照片。
        if isSystemScope {
            findSimilarSystemPhotos(to: id)
            return
        }
        guard !isReadOnlyScope, let store = metadataStore else {
            showToast("相似检索仅支持拾光本地图库")
            return
        }
        guard let photo = photos.first(where: { $0.id == id }) else { return }
        guard !photo.isVideo else {
            showToast("暂不支持视频相似检索")
            return
        }
        guard analysisIndex[id] != nil else {
            showToast("请先在侧边栏「场景」里分析照片内容")
            return
        }
        showToast("正在查找相似照片…")
        let title = photo.displayTitle
        Task { [weak self] in
            let ids = await Task.detached(priority: .userInitiated) { () -> [UUID] in
                guard let feature = store.feature(for: id) else { return [] }
                return store.similarPhotos(to: feature,
                                           excluding: id,
                                           limit: max(1, AppSettings.shared.visionSimilarCount),
                                           minimumScore: Float(AppSettings.shared.visionSimilarThreshold))
            }.value
            guard let self else { return }
            guard !ids.isEmpty else {
                self.showToast("没有找到足够相似的照片")
                return
            }
            self.navigate(to: .library)
            self.similarScope = SimilarityScope(sourceID: id, title: title, ids: Set(ids))
            self.showToast("找到 \(ids.count) 张相似照片")
        }
    }

    func clearSimilarScope() {
        similarScope = nil
        cloudVisibleCacheKey = nil
    }
}
