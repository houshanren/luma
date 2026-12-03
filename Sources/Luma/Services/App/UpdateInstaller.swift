import AppKit
import Foundation

/// 应用内更新安装：解压 → 等当前进程退出 → 替换 App → 重新打开。
///
/// 正在运行的 App 不能覆盖自己的 bundle，所以替换交给一个独立 shell 脚本：
/// 它先等本进程退出，再用 `ditto` 拷贝新版本，最后 `open` 回来。
enum UpdateInstaller {
    static func install(zip: URL) async throws {
        let manager = FileManager.default
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else {
            throw UpdateError.targetNotWritable(target.path)
        }
        let parent = target.deletingLastPathComponent()
        guard manager.isWritableFile(atPath: parent.path) else {
            throw UpdateError.targetNotWritable(parent.path)
        }

        // 1. 解压到临时目录。
        let work = manager.temporaryDirectory
            .appendingPathComponent("LumaUpdateUnpack", isDirectory: true)
        try? manager.removeItem(at: work)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, work.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError.unzipFailed }

        let newApp = work.appendingPathComponent(target.lastPathComponent)
        guard manager.fileExists(atPath: newApp.path) else { throw UpdateError.appNotFound }

        // 2. 写替换脚本：等本进程退出后再动 bundle，避免“文件正在使用”。
        let script = manager.temporaryDirectory
            .appendingPathComponent("luma-update-\(UUID().uuidString).sh")
        let pid = ProcessInfo.processInfo.processIdentifier
        let body = """
        #!/bin/sh
        n=0
        while kill -0 \(pid) 2>/dev/null; do
            sleep 0.2
            n=$((n+1))
            [ $n -gt 300 ] && break
        done
        rm -rf "\(target.path)"
        /usr/bin/ditto "\(newApp.path)" "\(target.path)"
        /usr/bin/xattr -dr com.apple.quarantine "\(target.path)" 2>/dev/null
        rm -rf "\(work.path)"
        rm -f "\(zip.path)"
        /usr/bin/open "\(target.path)"
        rm -f "$0"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let runner = Process()
        runner.executableURL = URL(fileURLWithPath: "/bin/sh")
        runner.arguments = [script.path]
        runner.standardOutput = FileHandle.nullDevice
        runner.standardError = FileHandle.nullDevice
        try runner.run()

        // 脚本已经在等本进程退出，这里直接收尾，由脚本负责重开。
        await MainActor.run {
            NSApp.terminate(nil)
        }
    }
}
