import Foundation
import Network

/// 断网恢复：只在「真的丢过网」之后的第一次恢复回调一次。
///
/// 直播流在断网那一刻就停住 / 报错了，AVPlayer 不会自己重新发请求，用户只能手动点重试。
/// 电视端用 `ConnectivityManager` 做了同一件事（网络恢复 → 重试当前线路），这里给
/// Mac / iPhone / iPad 共用一份。
public final class NetworkRecoveryMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "ai.luma.network-recovery")
    private let onRecover: @MainActor () -> Void
    // pathUpdateHandler 在自己的串行队列上回调，这两个标记不需要额外加锁。
    private var lost = false
    private var fired = false

    public init(onRecover: @escaping @MainActor () -> Void) {
        self.onRecover = onRecover
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            guard path.status == .satisfied else {
                self.lost = true
                self.fired = false
                return
            }
            guard self.lost, !self.fired else { return }
            self.lost = false
            self.fired = true
            Task { @MainActor in self.onRecover() }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    public func stop() {
        monitor.cancel()
    }
}