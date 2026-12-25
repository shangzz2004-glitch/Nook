import CoreServices
import Foundation

@main struct IncrementalChecks {
    static func event(_ url: URL, flags: Int = kFSEventStreamEventFlagItemCreated) -> DirectoryChange {
        DirectoryChange(path: url.path, flags: FSEventStreamEventFlags(flags), eventID: 1)
    }
    static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let root = try fixture.folder("root")
        let excluded = try fixture.folder("root/private-cache")
        try fixture.file("user.json", in: excluded)
        let a = try fixture.file("a/one.txt", in: root)
        try fixture.file("b/sibling.txt", in: root)
        let coordinator = ScanCoordinator()
        var snapshot = scanFolder(root, excluding: excluded).assets
        assert(snapshot.allSatisfy { !$0.path.hasPrefix("private-cache") })
        func run(_ changes: [DirectoryChange]) async {
            let incremental = await coordinator.run(root: root, excluding: excluded, previous: snapshot, events: changes)
            let full = scanFolder(root, excluding: excluded)
            assert(incremental.error == nil && full.error == nil && incremental.assets == full.assets,
                   "incremental \(incremental.assets) vs full \(full.assets)")
            snapshot = incremental.assets
        }
        let rootChange = try fixture.file("flat.txt", in: root)
        assert(IncrementalScanner.directories(for: [event(rootChange)], root: root, excluding: excluded, assets: snapshot) == [""])
        await run([event(rootChange), event(rootChange)])
        try Data(repeating: 2, count: 250).write(to: a)
        await run([event(a, flags: kFSEventStreamEventFlagItemModified)])
        try FileManager.default.removeItem(at: a)
        await run([event(a, flags: kFSEventStreamEventFlagItemRemoved)])
        let nested = try fixture.file("a/deep/tree/leaf.txt", in: root)
        await run([event(nested), event(root.appendingPathComponent("a/deep"))])
        let before = root.appendingPathComponent("a/deep"), after = root.appendingPathComponent("a/moved")
        try FileManager.default.moveItem(at: before, to: after)
        await run([event(before, flags: kFSEventStreamEventFlagItemRenamed), event(after, flags: kFSEventStreamEventFlagItemRenamed)])
        try FileManager.default.removeItem(at: after)
        await run([event(after, flags: kFSEventStreamEventFlagItemRemoved)])
        let hidden = try fixture.file(".hidden", in: root)
        let package = try fixture.file("Package.app/Contents/hidden.txt", in: root)
        let link = root.appendingPathComponent("symlink")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: excluded)
        await run([event(hidden), event(package), event(link)])
        let paths = (0..<257).map { event(root.appendingPathComponent("one/path\($0)")) }
        assert(IncrementalScanner.directories(for: Array(paths.prefix(256)), root: root, excluding: excluded, assets: snapshot) != nil)
        assert(IncrementalScanner.directories(for: paths, root: root, excluding: excluded, assets: snapshot) == nil)
        let dirs = (0..<33).map { event(root.appendingPathComponent("dir\($0)/path")) }
        assert(IncrementalScanner.directories(for: Array(dirs.prefix(32)), root: root, excluding: excluded, assets: snapshot)?.count == 32)
        assert(IncrementalScanner.directories(for: dirs, root: root, excluding: excluded, assets: snapshot) == nil)
        let dropped = event(root, flags: kFSEventStreamEventFlagKernelDropped)
        assert(IncrementalScanner.directories(for: [dropped], root: root, excluding: excluded, assets: snapshot) == nil)
        await run([dropped])
        let replacement = try fixture.folder("replacement")
        let previousFile = try fixture.file("same/old.txt", in: replacement)
        let originalDirectory = previousFile.deletingLastPathComponent()
        let previous = scanFolder(replacement).assets
        let previousDate = try require(previous.first(where: { $0.path == "same" })).modified
        let incoming = try fixture.folder("incoming")
        try fixture.file("new.txt", in: incoming)
        try FileManager.default.moveItem(at: originalDirectory, to: fixture.directory.appendingPathComponent("old-same"))
        try FileManager.default.moveItem(at: incoming, to: originalDirectory)
        try FileManager.default.setAttributes([.modificationDate: previousDate], ofItemAtPath: originalDirectory.path)
        let renamedDirectory = event(originalDirectory, flags: kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsDir)
        let replaced = await coordinator.run(root: replacement, excluding: excluded, previous: previous, events: [renamedDirectory])
        assert(replaced.error == nil && replaced.assets.map(\.path) == ["same", "same/new.txt"])
        assert(replaced.assets == scanFolder(replacement).assets)
        print("PASS: B4 same-path directory replacement with only a rename event and the original modification time")
        print("PASS: incremental/full item equality, root-file and nested variations, rename/delete, exclusions and 256/257, 32/33 fallback")
    }
}
