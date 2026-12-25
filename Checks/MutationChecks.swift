import AppKit
import Foundation

@main struct MutationChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let aRoot = try fixture.folder("A"), bRoot = try fixture.folder("B")
        let file = try fixture.file("one.txt", in: aRoot)
        let a = Project(name: "A", originalPath: aRoot.path, relativePath: "")
        let b = Project(name: "B", originalPath: bRoot.path, relativePath: "")
        let store = Store(directory: fixture.data, monitor: false)
        store.projects = [a, b]; store.save(); store.selected = a.id
        try await waitFor("mutation seed scan") { !store.scanning }
        let asset = try require(store.assetsByPath["one.txt"])
        store.toggleStar([asset])
        store.toggleTag(store.tagCatalog.tags[0].id, on: [asset])
        store.query = "one"
        store.assetFilters.starredOnly = true
        store.collect([file])
        let alias = fixture.directory.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        store.collect([alias])
        assert(store.basket.count == 1)
        let id = store.basket[0].id
        store.renameFile(file, to: "new.txt")
        try await waitFor("rename") { !store.moving && !store.scanning }
        assert(store.query == "one" && store.assetFilters.starredOnly)
        assert(store.currentAnnotations["new.txt"]?.starred == true && store.currentAnnotations["one.txt"] == nil)
        store.undoLastOperation()
        try await waitFor("rename undo") { !store.moving && !store.scanning }
        let provider = NSItemProvider(item: file.dataRepresentation as NSData, typeIdentifier: "public.file-url")
        store.receiveDrop([provider], into: bRoot)
        store.selected = b.id
        store.remove(a)
        assert(store.selected == a.id && store.projects.count == 2)
        try await waitFor("cross-project move") { !store.moving && !store.scanning }
        assert(store.annotations[b.id]?["one.txt"]?.starred == true && store.annotations[a.id]?["one.txt"] == nil)
        assert(store.basket[0].id == id && store.basket[0].projectID == b.id)
        store.undoLastOperation()
        try await waitFor("cross-project undo") { !store.moving && !store.scanning }
        assert(store.annotations[a.id]?["one.txt"]?.starred == true && store.basket[0].projectID == a.id)
        let external = try fixture.folder("external")
        store.receiveDrop([provider], into: external)
        try await waitFor("external move") { !store.moving && !store.scanning }
        assert(store.currentAnnotations["one.txt"] == nil && store.basket[0].projectID == nil)
        store.undoLastOperation()
        try await waitFor("external undo") { !store.moving && !store.scanning }
        assert(store.currentAnnotations["one.txt"]?.starred == true)
        let outcome = try FileMoves.createFolderOutcome(named: "race", in: aRoot)
        let raced = try require(outcome.createdDirectory)
        var inserted = false
        let undo = FileMoves.undo(outcome.undoEntries) { directory in
            let write = try? fixture.file("keep.txt", in: directory)
            inserted = write != nil
        }
        assert(inserted && undo.remaining.count == 1 && FileManager.default.fileExists(atPath: raced.appendingPathComponent("keep.txt").path))
        let changed = try FileMoves.renameOutcome(file, to: "committed.txt") { _ in throw FileMoves.failure("injected identity failure") }
        assert(changed.committedMoves.count == 1 && changed.warnings.count == 1 && changed.undoEntries.isEmpty && changed.failures.isEmpty)
        store.remove(b); store.remove(a)
        await store.shutdownAndWait()
        let restarted = Store(directory: fixture.data, monitor: false)
        assert(restarted.projects.isEmpty && restarted.browsing.isEmpty)
        await restarted.shutdownAndWait()
        try await preserveUnopenedMetadata()
        try await isolateMovePersistence(.browsing)
        try await isolateMovePersistence(.targetMedia)
        try await isolateMovePersistence(.writeFailure)
        print("PASS: mutation lock, search preservation, canonical basket, cross-project/external undo, rmdir race and committed-warning separation")
    }
    @MainActor private static func preserveUnopenedMetadata() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let aRoot = try fixture.folder("never-selected"), bRoot = try fixture.folder("current")
        let jpeg = aRoot.appendingPathComponent("photo.jpg")
        try MediaFixtures.image(jpeg, width: 600, height: 300)
        let txt = try fixture.file("unrelated.txt", in: bRoot)
        let a = Project(name: "A", originalPath: aRoot.path, relativePath: "")
        let b = Project(name: "B", originalPath: bRoot.path, relativePath: "")
        let photo = try require(scanFolder(aRoot).assets.first)
        let media = await MediaExtractor().extract(url: jpeg, asset: photo)
        assert(media.width == 600 && media.height == 300)
        let mark = AssetAnnotation(starred: true, tagIDs: [TagCatalog.presets.tags[0].id])
        let persistence = PersistenceCoordinator(directory: fixture.data) { print($0) }
        try persistence.start()
        let aMedia = "media/\(a.id).json", aMarks = "annotations/\(a.id).json"
        try persistence.commit([
            .write([a, b], to: "projects.json"),
            .write(ProjectMediaIndex(projectID: a.id, entries: [photo.path: media]), to: aMedia),
            .write(ProjectAnnotations(projectID: a.id, entries: [photo.path: mark]), to: aMarks)
        ])
        try Data("{\"selected\":\"\(b.id)\",\"compact\":false,\"floating\":true}".utf8)
            .write(to: fixture.data.appendingPathComponent("session.json"))
        let store = Store(directory: fixture.data, monitor: false)
        try await waitFor("start on B only") { !store.scanning && store.selected == b.id && store.root?.path == bRoot.path }
        assert(store.media[a.id] == nil)
        let provider = NSItemProvider(item: txt.dataRepresentation as NSData, typeIdentifier: "public.file-url")
        store.receiveDrop([provider], into: aRoot)
        try await waitFor("metadata-safe move into unopened A") { !store.moving && !store.scanning }
        store.flush()
        assert(store.selected == b.id && !FileManager.default.fileExists(atPath: txt.path))
        assert(FileManager.default.fileExists(atPath: aRoot.appendingPathComponent(txt.lastPathComponent).path))
        assert(persistence.read(ProjectMediaIndex.self, from: aMedia)?.entries[photo.path] == media)
        assert(persistence.read(ProjectAnnotations.self, from: aMarks)?.entries[photo.path] == mark)
        await store.shutdownAndWait()

        let corruptMedia = Data("{\"entries\":123}".utf8)
        let corruptMarks = Data("{\"entries\":false}".utf8)
        let mediaURL = fixture.data.appendingPathComponent(aMedia), marksURL = fixture.data.appendingPathComponent(aMarks)
        try corruptMedia.write(to: mediaURL)
        try corruptMarks.write(to: marksURL)
        let another = try fixture.file("another.txt", in: bRoot)
        let protected = Store(directory: fixture.data, monitor: false)
        try await waitFor("restart with protected metadata") { !protected.scanning && protected.selected == b.id }
        protected.receiveDrop([NSItemProvider(item: another.dataRepresentation as NSData, typeIdentifier: "public.file-url")], into: aRoot)
        try await waitFor("protected metadata move") { !protected.moving && !protected.scanning }
        protected.flush()
        let mediaAfter = try Data(contentsOf: mediaURL), marksAfter = try Data(contentsOf: marksURL)
        assert(mediaAfter == corruptMedia && marksAfter == corruptMarks && protected.alert != nil)
        assert(FileManager.default.fileExists(atPath: aRoot.appendingPathComponent(another.lastPathComponent).path))
        await protected.shutdownAndWait()
        print("PASS: B2 preserves unopened project JPEG metadata and marks, including malformed files that require protection")
    }

    private enum MoveFault { case browsing, targetMedia, writeFailure }

    @MainActor private static func isolateMovePersistence(_ fault: MoveFault) async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let aRoot = try fixture.folder("never-selected"), bRoot = try fixture.folder("current")
        let source = try fixture.file("reference.txt", in: bRoot)
        let target = aRoot.appendingPathComponent(source.lastPathComponent)
        let a = Project(name: "A", originalPath: aRoot.path, relativePath: "")
        let b = Project(name: "B", originalPath: bRoot.path, relativePath: "")
        let aMedia = "media/\(a.id).json", bMedia = "media/\(b.id).json"
        let seed = Store(directory: fixture.data, monitor: false)
        seed.projects = [a, b]; seed.save(); seed.selected = b.id
        try await waitFor("seed on B") { !seed.scanning && seed.root?.path == bRoot.path }
        let asset = try require(seed.assetsByPath[source.lastPathComponent])
        let tag = try require(seed.tagCatalog.tags.first?.id)
        seed.toggleStar([asset])
        seed.toggleTag(tag, on: [asset])
        seed.collect([source])
        let previous = try require(seed.basket.first)
        seed.recordUse([previous])
        seed.query = "reference"
        seed.flush()
        let record = MediaRecord(fingerprint: FileFingerprint(asset), status: .unsupported, extractorVersion: 1)
        try seed.persistence.commit([.write(ProjectMediaIndex(projectID: b.id, entries: [asset.path: record]), to: bMedia)])
        await seed.shutdownAndWait()

        let protectedPath: String
        let corruptBytes: Data
        switch fault {
        case .browsing:
            protectedPath = "browsing.json"
            let original = try Data(contentsOf: fixture.data.appendingPathComponent(protectedPath))
            var browsing = try require(JSONSerialization.jsonObject(with: original) as? [String: [String: Any]])
            assert(browsing[b.id.uuidString]?["query"] as? String == "reference")
            browsing[b.id.uuidString]?["query"] = 123
            corruptBytes = try JSONSerialization.data(withJSONObject: browsing, options: .sortedKeys)
        case .targetMedia:
            protectedPath = aMedia
            corruptBytes = Data("{\"schemaVersion\":1,\"projectID\":\"\(a.id)\",\"entries\":123}".utf8)
        case .writeFailure:
            protectedPath = "favorites.json"
            corruptBytes = Data()
        }
        let protectedURL = fixture.data.appendingPathComponent(protectedPath)
        if fault != .writeFailure {
            try FileManager.default.createDirectory(at: protectedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try corruptBytes.write(to: protectedURL)
        }

        let moving = Store(directory: fixture.data, monitor: false)
        try await waitFor("restarted on B without selecting A") { !moving.scanning && moving.selected == b.id && moving.root?.path == bRoot.path }
        assert(moving.media[a.id] == nil && moving.resolveReference(previous)?.path == source.path)
        if fault == .writeFailure {
            // The path is healthy at startup. Replacing it with a directory
            // makes the journaled atomic write fail after the physical move.
            try FileManager.default.createDirectory(at: protectedURL, withIntermediateDirectories: false)
        }
        if fault == .browsing {
            assert(moving.alert?.contains(protectedPath) == true)
            do {
                try moving.persistence.commit([.write([previous], to: "strict-probe.json"), .write([String: String](), to: protectedPath)])
                preconditionFailure("strict transaction accepted a protected file")
            } catch let error as CocoaError {
                assert(error.code == .fileWriteNoPermission)
            }
            assert(!FileManager.default.fileExists(atPath: fixture.data.appendingPathComponent("strict-probe.json").path))
        }

        let provider = NSItemProvider(item: source.dataRepresentation as NSData, typeIdentifier: "public.file-url")
        moving.receiveDrop([provider], into: aRoot)
        try await waitFor("physical move completed") { !moving.moving && !moving.scanning }
        assert(!FileManager.default.fileExists(atPath: source.path) && FileManager.default.fileExists(atPath: target.path))
        moving.flush()

        if fault == .writeFailure {
            assert(moving.alert?.contains("保存关联记录时出错") == true)
            assert(moving.basket == [previous] && moving.annotations[b.id]?[asset.path]?.starred == true)
            assert(moving.annotations[a.id]?[asset.path] == nil && moving.media[b.id]?[asset.path] == record)
            assert(moving.persistence.read([FileReference].self, from: "basket.json") == [previous])
            await moving.shutdownAndWait()
            print("PASS: actual metadata write failure keeps the prior in-memory references and reports the error")
            return
        }

        let warning = try require(moving.alert)
        assert(warning.contains("原文件操作已完成，以下损坏文件已保护未覆盖") && warning.contains(protectedPath))
        let after = try Data(contentsOf: protectedURL)
        assert(after == corruptBytes && moving.basket.first?.projectID == a.id)
        if fault == .targetMedia { assert(moving.media[a.id] == nil) }
        await moving.shutdownAndWait()

        let restarted = Store(directory: fixture.data, monitor: false)
        try await waitFor("reopen committed references") { !restarted.scanning && restarted.selected == b.id }
        let migrated = try require(restarted.basket.first)
        assert(migrated.id == previous.id && migrated.projectID == a.id && migrated.projectPath == source.lastPathComponent)
        assert(restarted.resolveReference(migrated)?.path == target.path)
        assert(restarted.activity.used[a.id.uuidString]?[asset.path] != nil)
        assert(restarted.activity.used[b.id.uuidString]?[asset.path] == nil)
        assert(restarted.annotations[a.id]?[asset.path] == AssetAnnotation(starred: true, tagIDs: [tag]))
        assert(restarted.annotations[b.id]?[asset.path] == nil)
        assert(restarted.media[b.id]?[asset.path] == nil)
        let reopenedBytes = try Data(contentsOf: protectedURL)
        assert(reopenedBytes == corruptBytes)
        await restarted.shutdownAndWait()
        print("PASS: protected \(protectedPath) preserves original bytes and the restarted basket resolves the moved file")
    }

}
