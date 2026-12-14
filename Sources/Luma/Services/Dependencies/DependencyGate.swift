import Foundation
import Observation
import LumaContentCore

/// 功能依赖的统一入口：缺什么就提示、下载、自动开启，然后把原动作接着做完。
///
/// 只有 ffmpeg 随包；rqbit / onnxruntime / whisper 与各类模型都在这里按需安装。
@MainActor
@Observable
final class DependencyGate {
    enum Feature: String {
        case subtitles
        case torrent

        var components: [ModelComponentID] {
            switch self {
            case .subtitles: return [.onnxRuntime, .whisperRuntime, .liveSubtitle]
            case .torrent: return [.torrentEngine]
            }
        }

        var title: String {
            switch self {
            case .subtitles: return "自动字幕"
            case .torrent: return "磁力引擎"
            }
        }
    }

    struct Requirement: Identifiable {
        let id = UUID()
        let feature: Feature
        let title: String
        let components: [ModelComponentID]
        let bytes: Int64
        let action: () -> Void
    }

    private(set) var pending: Requirement?

    /// 缺依赖时挂起一个提示，不缺就直接执行。
    func ensure(_ feature: Feature, action: @escaping () -> Void) {
        let missing = feature.components.filter { !ModelRegistry.isInstalled($0) }
        guard !missing.isEmpty else {
            action()
            return
        }
        let bytes = missing.reduce(Int64(0)) { $0 + ModelRegistry.expectedBytes($1) }
        pending = Requirement(feature: feature,
                              title: feature.title,
                              components: missing,
                              bytes: bytes,
                              action: action)
    }

    func cancel() {
        pending = nil
    }

    /// 用户确认后：逐个安装、把进度写进左下角任务中心，完成后自动开启并继续原动作。
    func confirm(store: LibraryStore) {
        guard let requirement = pending else { return }
        pending = nil
        install(requirement.components, title: requirement.title, store: store, completion: requirement.action)
    }

    /// 设置页里的开关 / 安装按钮：用户已经明确点过，不再二次确认，直接下载并开启。
    func install(_ components: [ModelComponentID],
                 title: String,
                 store: LibraryStore,
                 completion: (() -> Void)? = nil) {
        let missing = components.filter { !ModelRegistry.isInstalled($0) }
        guard !missing.isEmpty else {
            completion?()
            return
        }
        Task { @MainActor in
            let jobID = store.beginSourceJob(
                SourceJob(sourceID: .library((LibraryPaths.containerLibraryURL ?? LibraryPaths.root)
                    .standardizedFileURL.path),
                          kind: .download,
                          title: "下载 \(title)"),
                cancel: {
                    for id in missing {
                        ModelInstaller.shared.cancel(id)
                    }
                }
            )
            var failure: String?
            for (index, id) in missing.enumerated() {
                ModelInstaller.shared.install(id)
                let base = Double(index) / Double(missing.count)
                let span = 1.0 / Double(missing.count)
                while true {
                    let state = ModelInstaller.shared.state(for: id)
                    switch state.phase {
                    case .preparing, .downloading, .verifying, .installing:
                        store.updateSourceJob(jobID,
                                              message: "\(title) · \(Int((state.progress * 100).rounded()))%",
                                              fraction: base + span * state.progress)
                    case .failed(let message):
                        failure = message
                    case .idle:
                        break
                    }
                    if case .failed = state.phase { break }
                    if !ModelInstaller.shared.isBusy(id) {
                        if ModelRegistry.isInstalled(id) { break }
                        failure = "已取消"
                        break
                    }
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
                if failure != nil { break }
            }
            if let failure {
                store.failSourceJob(jobID, message: failure)
                store.showToast("\(title) 下载失败：\(failure)")
                return
            }
            for id in missing { ModelRegistry.setEnabled(true, for: id) }
            store.finishSourceJob(jobID, message: "已安装并开启")
            store.showToast("\(title) 已就绪")
            completion?()
        }
    }
}