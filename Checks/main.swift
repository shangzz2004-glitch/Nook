import Foundation
import CoreGraphics

struct ProjectShelfChecks {
    func testDiskReconnectionUsesIdentityAndNewMountPath() {
        let project = Project(name: "项目", originalPath: "/Volumes/旧名字/客户/宣传片", volumeID: "disk-A", relativePath: "客户/宣传片")
        checkNil(Paths.root(for: project, volumes: [(URL(fileURLWithPath: "/Volumes/旧名字"), "disk-B")]))
        checkEqual(Paths.root(for: project, volumes: [(URL(fileURLWithPath: "/Volumes/新名字"), "disk-A")])?.path, "/Volumes/新名字/客户/宣传片")
        checkNil(Paths.root(for: project, volumes: []))
    }
    func testScannerIsRecursiveAndLeavesOriginalsUntouched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let deep = root.appendingPathComponent("素材/深层")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let file = deep.appendingPathComponent("夜景.mp4")
        let original = Data([1, 2, 3, 4])
        try original.write(to: file)
        try Data().write(to: root.appendingPathComponent(".hidden"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("外部链接"), withDestinationURL: URL(fileURLWithPath: "/Users"))
        let result = scanFolder(root)
        checkNil(result.error)
        checkEqual(result.assets.filter { !$0.isDirectory }.count, 1)
        checkEqual(result.assets.first { !$0.isDirectory }?.path, "素材/深层/夜景.mp4")
        checkEqual(result.assets.first { !$0.isDirectory }?.kind, "视频")
        checkEqual(try Data(contentsOf: file), original)
        checkFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".ProjectShelf").path))
        checkNil(Paths.relative(URL(fileURLWithPath: "/Volumes/Media2/project"), to: URL(fileURLWithPath: "/Volumes/Media")))
    }
}

func checkNil<T>(_ value: T?, file: StaticString = #file, line: UInt = #line) { assert(value == nil, "Expected nil", file: file, line: line) }
func checkEqual<T: Equatable>(_ a: T, _ b: T, file: StaticString = #file, line: UInt = #line) { assert(a == b, "Values differ", file: file, line: line) }
func checkFalse(_ value: Bool, file: StaticString = #file, line: UInt = #line) { assert(!value, "Expected false", file: file, line: line) }
let checks = ProjectShelfChecks()
checks.testDiskReconnectionUsesIdentityAndNewMountPath()
try checks.testScannerIsRecursiveAndLeavesOriginalsUntouched()
print("PASS: disk identity, remount path, disconnected disk, recursive scan, unchanged originals, hidden files and symlink exclusion")
let sortingFiles = [
    Asset(path: "b/clip10.mp4", size: 20, modified: Date(timeIntervalSince1970: 20)),
    Asset(path: "a/clip2.mp4", size: 10, modified: Date(timeIntervalSince1970: 10)),
    Asset(path: "c/clip2.mp4", size: 10, modified: Date(timeIntervalSince1970: 10))
]
checkEqual(sortedAssets(sortingFiles, by: "名称", descending: false).map(\.path), ["a/clip2.mp4", "c/clip2.mp4", "b/clip10.mp4"])
checkEqual(sortedAssets(sortingFiles, by: "大小", descending: true).map(\.path), ["b/clip10.mp4", "c/clip2.mp4", "a/clip2.mp4"])
checkEqual(sortedAssets(sortingFiles, by: "修改时间", descending: false).first?.size, 10)
checkEqual(sortedAssets(sortingFiles, by: "类型", descending: false).count, 3)
print("PASS: natural filename order, size/date sorting, descending order and deterministic ties")
let tree = [
    Asset(path: "片段", size: 0, modified: .distantPast, directory: true),
    Asset(path: "片段/空文件夹", size: 0, modified: .distantPast, directory: true),
    Asset(path: "片段/镜头.mp4", size: 1, modified: .distantPast),
    Asset(path: "片段2/其他.mp4", size: 1, modified: .distantPast),
    Asset(path: "项目说明.txt", size: 1, modified: .distantPast)
]
func browse(_ folder: String, _ all: Bool = false, _ query: String = "", _ filter: String = "全部") -> [String] {
    browseAssets(tree, folder: folder, allFiles: all, query: query, filter: filter, sort: "名称", descending: false).map(\.path)
}
checkEqual(browse(""), ["片段", "项目说明.txt"])
checkEqual(Set(browse("片段")), Set(["片段/空文件夹", "片段/镜头.mp4"]))
checkEqual(browse("片段/空文件夹"), [])
checkEqual(browse("片段", false, "镜头"), ["片段/镜头.mp4"])
checkEqual(browse("片段", false, "其他"), [])
checkEqual(browse("", true).count, 3)
checkEqual(browse("", false, "", "视频"), ["片段"])
let legacy = try JSONDecoder().decode(Asset.self, from: JSONEncoder().encode(sortingFiles[0]))
checkFalse(legacy.isDirectory)
print("PASS: folder navigation, empty folders, all-files mode and scoped search boundaries")

func testMoves() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: base) }
    let source = base.appendingPathComponent("来源")
    let target = base.appendingPathComponent("目标")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    let original = Data("真实移动测试".utf8)
    let file = source.appendingPathComponent("素材.txt")
    try original.write(to: file)
    try Data("已有内容".utf8).write(to: target.appendingPathComponent("素材.txt"))
    let result = FileMoves.move([file], into: target)
    checkEqual(result.moved.count, 1)
    checkEqual(result.failures.count, 0)
    checkFalse(fm.fileExists(atPath: file.path))
    checkEqual(try Data(contentsOf: target.appendingPathComponent("素材 (2).txt")), original)
    checkEqual(try Data(contentsOf: target.appendingPathComponent("素材.txt")), Data("已有内容".utf8))
    let same = FileMoves.move([target.appendingPathComponent("素材.txt")], into: target)
    checkEqual(same.moved.count, 0)
    checkEqual(same.failures.count, 0)
    let folder = source.appendingPathComponent("文件夹")
    try fm.createDirectory(at: folder.appendingPathComponent("空目录"), withIntermediateDirectories: true)
    let child = folder.appendingPathComponent("视频.mp4")
    try original.write(to: child)
    let invalid = FileMoves.move([target.appendingPathComponent("素材.txt"), folder], into: folder.appendingPathComponent("空目录"))
    checkEqual(invalid.moved.count, 0)
    checkFalse(invalid.failures.isEmpty)
    checkEqual(try Data(contentsOf: target.appendingPathComponent("素材.txt")), Data("已有内容".utf8))
    let nested = FileMoves.move([child, folder], into: target)
    checkEqual(nested.moved.count, 1)
    checkEqual(nested.failures.count, 0)
    checkFalse(fm.fileExists(atPath: folder.path))
    checkEqual(try Data(contentsOf: target.appendingPathComponent("文件夹/视频.mp4")), original)
    assert(fm.fileExists(atPath: target.appendingPathComponent("文件夹/空目录").path))
    let absent = FileMoves.move([target.appendingPathComponent("素材.txt")], into: base.appendingPathComponent("离线目标"))
    checkFalse(absent.failures.isEmpty)
    assert(fm.fileExists(atPath: target.appendingPathComponent("素材.txt").path))
    print("PASS: actual moves, original removed only on success, collision preservation, folder moves, same-parent no-op and invalid destination rejection")
}
try testMoves()

func testCreateAndRename() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let folder = try FileMoves.createFolder(named: "新建素材", in: root)
    let file = folder.appendingPathComponent("旧名称.txt")
    let bytes = Data("文件内容保持完整".utf8)
    try bytes.write(to: file)
    let renamedFile = try FileMoves.rename(file, to: "新名称.txt")
    checkEqual(try Data(contentsOf: renamedFile), bytes)
    checkFalse(fm.fileExists(atPath: file.path))
    let renamedFolder = try FileMoves.rename(folder, to: "成品目录")
    checkEqual(try Data(contentsOf: renamedFolder.appendingPathComponent("新名称.txt")), bytes)
    let other = try FileMoves.createFolder(named: "已有目录", in: root)
    do { _ = try FileMoves.rename(renamedFolder, to: "已有目录"); assertionFailure("Must refuse an existing destination") } catch {}
    assert(fm.fileExists(atPath: other.path))
    assert(fm.fileExists(atPath: renamedFolder.path))
    do { _ = try FileMoves.createFolder(named: "已有目录", in: root); assertionFailure("Must refuse an existing folder") } catch {}
    for invalid in ["", "..", ".", "../外面", "无效:名称"] {
        do { _ = try FileMoves.validName(invalid); assertionFailure("Must reject invalid names") } catch {}
    }
    let legacySettings = try JSONDecoder().decode(DisplaySettings.self, from: Data("{\"mode\":\"列表\",\"size\":\"大\",\"sort\":\"大小\",\"descending\":true}".utf8))
    assert(legacySettings.previews && legacySettings.mode == "列表" && legacySettings.descending)
    print("PASS: create/rename files and folders, unchanged bytes, collision rejection, invalid names and preview setting migration")
}
try testCreateAndRename()
let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
let external = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
let icon = CGRect(x: -400, y: 500, width: 60, height: 60)
checkEqual(IconPlacement.constrained(icon, screens: [primary, external]), icon)
checkEqual(IconPlacement.constrained(icon, screens: [primary]).origin.x, 0)
checkEqual(IconPlacement.constrained(CGRect(x: 1450, y: 1000, width: 60, height: 60), screens: [primary]), CGRect(x: 1380, y: 840, width: 60, height: 60))
checkEqual(IconPlacement.constrained(icon, screens: []), icon)
print("PASS: floating icon remains reachable across display edges and external-monitor removal")

let windowSize = CGSize(width: 740, height: 560)
for point in [CGPoint(x: 0, y: 0), CGPoint(x: 1380, y: 840), CGPoint(x: 30, y: 650), CGPoint(x: -1890, y: 20)] {
    let source = CGRect(origin: point, size: CGSize(width: 60, height: 60))
    let expanded = IconPlacement.expandedWindow(size: windowSize, icon: source, screens: [primary, external])
    let display = source.midX < 0 ? external : primary
    assert(display.contains(expanded))
    let attachment = IconPlacement.attachment(icon: source, window: expanded)
    let restored = IconPlacement.collapsedIcon(window: expanded, size: source.size, attachment: attachment)
    checkEqual(restored, source)
    let translated = expanded.offsetBy(dx: 25, dy: 15)
    checkEqual(IconPlacement.collapsedIcon(window: translated, size: source.size, attachment: attachment), source.offsetBy(dx: 25, dy: 15))
}
print("PASS: expansion stays on the icon display, edge-safe placement, collapse round trip and following window moves")

func testUndoSafety() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("来源"), target = root.appendingPathComponent("目标")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    let files = ["一.txt", "二.txt"].map { source.appendingPathComponent($0) }
    for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
    let result = FileMoves.move(files, into: target)
    assert(result.undoEntries.count == 2)
    try Data("保留冲突".utf8).write(to: files[0])
    let partial = FileMoves.undo(result.undoEntries)
    assert(partial.remaining.count == 1 && partial.failures.count == 1)
    assert(fm.fileExists(atPath: files[1].path))
    assert(tryReadCheck(files[0]) == Data("保留冲突".utf8))
    try fm.removeItem(at: files[0])
    assert(FileMoves.undo(partial.remaining).remaining.isEmpty)
    let empty = try FileMoves.createFolder(named: "新建", in: root)
    let entry = FileUndoEntry(current: empty, original: nil, identity: try FileIdentity.read(empty), originalParent: nil)
    let child = empty.appendingPathComponent("新增.txt")
    try Data("不删除".utf8).write(to: child)
    assert(FileMoves.undo([entry]).remaining.count == 1)
    try fm.removeItem(at: child)
    assert(FileMoves.undo([entry]).remaining.isEmpty && !fm.fileExists(atPath: empty.path))
    let moved = FileMoves.move([files[1]], into: target)
    let current = moved.undoEntries[0].current
    try fm.moveItem(at: current, to: root.appendingPathComponent("原件暂存.txt"))
    try Data("替换文件".utf8).write(to: current)
    assert(FileMoves.undo(moved.undoEntries).remaining.count == 1)
    assert(tryReadCheck(current) == Data("替换文件".utf8))
    print("PASS: batch undo partial success, no overwrite, file identity replacement guard and empty-folder-only undo")
}
func tryReadCheck(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }
try testUndoSafety()
