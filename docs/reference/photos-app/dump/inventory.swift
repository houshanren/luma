import Foundation
import ObjectiveC

// 导出单个框架的类清单：类名、父类、实例方法数。
// 一次只处理一个框架（由 redump 脚本逐个调用），某个框架 dlopen 崩溃不影响其它框架。
// 用法：inventory <输出目录> <框架名> [--methods]
//
// 两个已知坑：
// 1. `objc_getClassList` 返回的是进程里所有类（约 7 万个），必须用 `class_getImageName`
//    过滤到目标框架，否则会碰到 WebKit 的 JSExport 代理之类，取元类时直接 NSForwarding abort。
// 2. 类方法（`+`）要遍历元类，同样会踩到上面的代理，这里只统计实例方法。

func log(_ text: String) {
    FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    log("usage: inventory <outDir> <FrameworkName> [--methods]")
    exit(2)
}
let outDir = args[1]
let name = args[2]
let dumpMethods = args.contains("--methods")
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let roots = ["/System/Library/PrivateFrameworks", "/System/Library/Frameworks"]
var opened: String?
for root in roots {
    for candidate in ["\(root)/\(name).framework/Versions/A/\(name)",
                      "\(root)/\(name).framework/\(name)"] {
        if dlopen(candidate, RTLD_NOW) != nil {
            opened = candidate
            break
        }
    }
    if opened != nil { break }
}
guard let opened else {
    log("\(name)\tmissing")
    try? "\(name)\tmissing\n".write(toFile: "\(outDir)/\(name).txt", atomically: true, encoding: .utf8)
    exit(0)
}

func methodNames(_ cls: AnyClass) -> [String] {
    var count: UInt32 = 0
    guard let list = class_copyMethodList(cls, &count) else { return [] }
    defer { free(list) }
    return (0..<Int(count)).map { String(cString: sel_getName(method_getName(list[$0]))) }.sorted()
}

func allClasses() -> [AnyClass] {
    let count = objc_getClassList(nil, 0)
    let buffer = UnsafeMutablePointer<AnyClass?>.allocate(capacity: Int(count))
    defer { buffer.deallocate() }
    let n = objc_getClassList(AutoreleasingUnsafeMutablePointer<AnyClass>(buffer), count)
    return (0..<Int(n)).compactMap { buffer[$0] }
}

var lines: [String] = []
var body: [String] = []
var matched = 0
for cls in allClasses() {
    guard let image = class_getImageName(cls).map({ String(cString: $0) }),
          image.contains("/\(name).framework/") else { continue }
    matched += 1
    let clsName = String(cString: class_getName(cls))
    let sup = class_getSuperclass(cls).map { String(cString: class_getName($0)) } ?? "-"
    let names = methodNames(cls)
    lines.append("\(clsName)\t: \(sup)\tinst=\(names.count)")
    if dumpMethods {
        body.append("## \(clsName) : \(sup)")
        for m in names { body.append("  - \(m)") }
    }
}

let inventory = lines.joined(separator: "\n") + "\n"
try? inventory.write(toFile: "\(outDir)/\(name).txt", atomically: true, encoding: .utf8)
if dumpMethods {
    try? body.joined(separator: "\n").write(toFile: "\(outDir)/\(name).methods.txt", atomically: true, encoding: .utf8)
}
log("\(name)\t\(matched)\tok\t\(opened)")