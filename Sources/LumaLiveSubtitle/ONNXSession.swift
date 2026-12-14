import Foundation
import COnnxRuntime

/// ONNX Runtime 的最小封装：只覆盖 OPUS-MT 用到的「建会话 + 喂张量 + 取输出」。
///
/// 运行时不参与链接：dylib 由 `luma_onnx_open` 在运行时 `dlopen`，仓库里只保留头文件。
/// 这样 `make ios` / 全新克隆都不会因为缺 34MB 二进制而解析失败，字幕最多是「不可用」。
///
/// 这里刻意不查输入输出名、不读张量的输入形状：模型固定的名字在 `OpusMT` 里写死，
/// 少一层反射就少一类失败。输出元素个数由运行时自己报。
package enum ONNXError: LocalizedError {
    case failure(String)

    package var errorDescription: String? {
        if case .failure(let message) = self { return "ONNX 运行时：\(message)" }
        return nil
    }
}

package final class ONNXSession {
    /// 进程内共享一个运行时（内部带 OrtEnv，建一次就够）。
    /// 运行时可能在 App 启动后才下载好，所以这里允许「先失败、后重试」。
    private static var runtime: UnsafeMutableRawPointer?
    private static let runtimeLock = NSLock()

    private static func sharedRuntime() -> UnsafeMutableRawPointer? {
        runtimeLock.lock()
        defer { runtimeLock.unlock() }
        if let runtime { return runtime }
        guard let path = ONNXRuntimeLoader.resolve() else { return nil }
        let opened = luma_onnx_open(path)
        runtime = opened
        return opened
    }

    package static var isAvailable: Bool { sharedRuntime() != nil }

    private let handle: UnsafeMutableRawPointer
    private let session: UnsafeMutableRawPointer

    package init(modelPath: String, threads: Int = 2) throws {
        guard let runtime = Self.sharedRuntime() else {
            throw ONNXError.failure("缺少 \(ONNXRuntimeLoader.fileName)——\(ONNXRuntimeLoader.installHint)")
        }
        handle = runtime
        guard let session = luma_onnx_session(runtime, modelPath, Int32(threads)) else {
            throw ONNXError.failure(String(cString: luma_onnx_error()))
        }
        self.session = session
    }

    deinit {
        luma_onnx_session_release(session)
    }

    /// 喂一组张量，跑一次，返回指定输出的浮点数据。
    package func run(_ feeds: [(name: String, int64: [Int64]?, float: [Float]?, shape: [Int64])],
                     output: String) throws -> [Float] {
        var buffers: [UnsafeMutableRawPointer] = []
        var values: [UnsafeMutableRawPointer?] = []
        var names: [UnsafeMutablePointer<CChar>] = []
        defer {
            for value in values { luma_onnx_value_release(handle, value) }
            for buffer in buffers { buffer.deallocate() }
            for name in names { free(name) }
        }

        for feed in feeds {
            let value: UnsafeMutableRawPointer?
            if let int64 = feed.int64 {
                value = try makeTensor(int64, shape: feed.shape, buffers: &buffers) { buffer, dims in
                    luma_onnx_tensor_i64(handle, buffer, Int64(int64.count), dims, Int32(feed.shape.count))
                }
            } else if let float = feed.float {
                value = try makeTensor(float, shape: feed.shape, buffers: &buffers) { buffer, dims in
                    luma_onnx_tensor_f32(handle, buffer, Int64(float.count), dims, Int32(feed.shape.count))
                }
            } else {
                throw ONNXError.failure("喂给 \(feed.name) 的张量为空")
            }
            guard let value else { throw ONNXError.failure(String(cString: luma_onnx_error())) }
            values.append(value)
            names.append(strdup(feed.name))
        }

        let outputName = strdup(output)
        defer { free(outputName) }
        var produced: [UnsafeMutableRawPointer?] = [nil]
        var inputNames: [UnsafePointer<CChar>?] = names.map { UnsafePointer($0) }
        var outputNames: [UnsafePointer<CChar>?] = [UnsafePointer(outputName)]

        guard luma_onnx_run(handle, session,
                            Int32(names.count), &inputNames, &values,
                            1, &outputNames, &produced) == 1 else {
            throw ONNXError.failure(String(cString: luma_onnx_error()))
        }

        guard let result = produced[0] else { throw ONNXError.failure("输出 \(output) 为空") }
        defer { luma_onnx_value_release(handle, result) }

        var count: Int64 = 0
        guard let data = luma_onnx_float_data(handle, result, &count), count > 0 else {
            throw ONNXError.failure("输出 \(output) 没有数据")
        }
        return Array(UnsafeBufferPointer(start: data, count: Int(count)))
    }

    /// 分配一块外部内存交给运行时（Run 结束后才释放），形状数组只在调用期有效。
    private func makeTensor<T>(_ values: [T], shape: [Int64],
                               buffers: inout [UnsafeMutableRawPointer],
                               create: (UnsafeMutablePointer<T>, UnsafePointer<Int64>) -> UnsafeMutableRawPointer?)
        throws -> UnsafeMutableRawPointer? {
        let bytes = values.count * MemoryLayout<T>.stride
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: max(bytes, 1), alignment: MemoryLayout<T>.alignment)
        values.withUnsafeBytes { source in
            if !source.isEmpty { buffer.copyMemory(from: source.baseAddress!, byteCount: bytes) }
        }
        buffers.append(buffer)
        return shape.withUnsafeBufferPointer { dimensions in
            create(buffer.assumingMemoryBound(to: T.self), dimensions.baseAddress!)
        }
    }
}