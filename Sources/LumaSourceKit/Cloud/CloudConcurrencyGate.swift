import Foundation
import LumaDomain

/// 同源并发闸门：网盘 / 站点抓取都按主机限制同时在途的请求数。
package actor CloudConcurrencyGate {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    package init(limit: Int) {
        self.limit = limit
    }

    package func acquire() async {
        if active < limit, waiters.isEmpty {
            active += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
        active += 1
    }

    package func release() {
        active = max(0, active - 1)
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        }
    }
}