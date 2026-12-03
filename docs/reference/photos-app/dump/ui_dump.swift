import Foundation
import ObjectiveC

let targets = [
    "/System/Library/PrivateFrameworks/PhotosUIPrivate.framework/Versions/A/PhotosUIPrivate",
    "/System/Library/PrivateFrameworks/PhotosUICore.framework/Versions/A/PhotosUICore"
]
for t in targets { _ = dlopen(t, RTLD_NOW) }

func allClasses() -> [String] {
    let count = objc_getClassList(nil, 0)
    let buffer = UnsafeMutablePointer<AnyClass?>.allocate(capacity: Int(count))
    defer { buffer.deallocate() }
    let n = objc_getClassList(AutoreleasingUnsafeMutablePointer<AnyClass>(buffer), count)
    return (0..<Int(n)).compactMap { i in buffer[i].map { String(cString: class_getName($0)) } }
}

func methods(_ cls: AnyClass, classMethod: Bool) -> [String] {
    let target: AnyClass? = classMethod ? object_getClass(cls) : cls
    guard let target else { return [] }
    var count: UInt32 = 0
    guard let list = class_copyMethodList(target, &count) else { return [] }
    defer { free(list) }
    return (0..<Int(count)).map { String(cString: sel_getName(method_getName(list[$0]))) }.sorted()
}

let match = ["PhotosGrid", "PXGView", "GridView", "GridLayout", "ZoomablePhotos",
             "GridInlinePlayback", "GridDecoration", "PhotosGridSettings", "AssetsCollection"]
let names = allClasses().filter { n in n.hasPrefix("PX") && match.contains { n.contains($0) } }.sorted()

var out = ""
for name in names {
    guard let cls = objc_getClass(name) as? AnyClass else { continue }
    let sup = class_getSuperclass(cls).map { String(cString: class_getName($0)) } ?? "-"
    out += "\n## \(name) : \(sup)\n"
    for m in methods(cls, classMethod: false) { out += "  - \(m)\n" }
}
let outPath = ProcessInfo.processInfo.environment["PXDUMP_OUT"] ?? "pxui_dump.txt"
try! out.write(toFile: outPath, atomically: true, encoding: .utf8)
print("classes=\(names.count)")
print(names.joined(separator: "\n"))