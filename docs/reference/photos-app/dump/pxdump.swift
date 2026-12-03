import Foundation
import ObjectiveC

let path = "/System/Library/PrivateFrameworks/PhotosUICore.framework/Versions/A/PhotosUICore"
guard let handle = dlopen(path, RTLD_NOW) else {
    print("dlopen failed: \(String(cString: dlerror()))")
    exit(1)
}

func allClassNames() -> [String] {
    let count = objc_getClassList(nil, 0)
    let buffer = UnsafeMutablePointer<AnyClass?>.allocate(capacity: Int(count))
    defer { buffer.deallocate() }
    let n = objc_getClassList(AutoreleasingUnsafeMutablePointer<AnyClass>(buffer), count)
    var out: [String] = []
    out.reserveCapacity(Int(n))
    for i in 0..<Int(n) {
        if let cls = buffer[i] { out.append(String(cString: class_getName(cls))) }
    }
    return out
}

func methods(_ cls: AnyClass, classMethod: Bool) -> [String] {
    let target: AnyClass? = classMethod ? object_getClass(cls) : cls
    guard let target else { return [] }
    var count: UInt32 = 0
    guard let list = class_copyMethodList(target, &count) else { return [] }
    defer { free(list) }
    return (0..<Int(count)).map { String(cString: sel_getName(method_getName(list[$0]))) }.sorted()
}

func protocols(_ cls: AnyClass) -> [String] {
    var count: UInt32 = 0
    guard let list = class_copyProtocolList(cls, &count) else { return [] }
    defer { free(UnsafeMutableRawPointer(list)) }
    return (0..<Int(count)).map { String(cString: protocol_getName(list[$0])) }.sorted()
}

let keywords = ["Grid", "Scroll", "Texture", "Sprite", "Layout", "Prefetch", "Preheat",
                "Thumbnail", "ImageRequest", "ImageManager", "Tile", "ViewEnvironment",
                "DisplayAsset", "Animation", "Animator", "Tiling", "DataSource", "AssetsDataSource"]

let names = allClassNames().filter { $0.hasPrefix("PX") }
var selected: [String] = []
for name in names.sorted() {
    if keywords.contains(where: { name.contains($0) }) { selected.append(name) }
}

var out = ""
out += "# PhotosUICore classes: \(names.count), selected: \(selected.count)\n"
for name in selected {
    guard let cls = objc_getClass(name) as? AnyClass else { continue }
    let superName = class_getSuperclass(cls).map { String(cString: class_getName($0)) } ?? "-"
    out += "\n## \(name) : \(superName)\n"
    let ps = protocols(cls)
    if !ps.isEmpty { out += "protocols: \(ps.joined(separator: ", "))\n" }
    let im = methods(cls, classMethod: false)
    let cm = methods(cls, classMethod: true)
    out += "instance(\(im.count)):\n"
    for m in im { out += "  - \(m)\n" }
    if !cm.isEmpty {
        out += "class(\(cm.count)):\n"
        for m in cm { out += "  + \(m)\n" }
    }
}

let outPath = ProcessInfo.processInfo.environment["PXDUMP_OUT"] ?? "pxg_dump.txt"
try! out.write(toFile: outPath, atomically: true, encoding: .utf8)
print("classes=\(names.count) selected=\(selected.count)")