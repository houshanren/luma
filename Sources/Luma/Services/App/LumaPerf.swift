import Foundation
import os

/// 性能打点：用 Instruments 的「Points of Interest」直接看启动与打开相簿的耗时。
/// 只做标记，不做统计与上传；Release 构建里同样保留，方便现场抓一次。
enum LumaPerf {
    static let log = OSSignposter(subsystem: "com.luma.app", category: "perf")
}