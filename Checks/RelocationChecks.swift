import Combine
import Foundation

@main struct RelocationChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let old = try fixture.folder("old"), new = try fixture.folder("new"), other = try fixture.folder("other")
        let oldFile = try fixture.file("找到.txt", in: old)
        let missing = try fixture.file("缺失.txt", in: old)
        let newFile = try fixture.file("找到.txt", in: new)
        try fixture.file("无关.txt", in: other)
        let a = Project(name: "keep", originalPath: old.path, relativePath: "")
        let b = Project(name: "other", originalPath: other.path, relativePath: "")
        let store = Store(directory: fixture.data, monitor: false)
        store.projects = [a, b]; store.save(); store.selected = a.id
        try await waitFor("old indexed") { !store.scanning }
        store.query = "找到"
        store.toggleStar([try require(store.assetsByPath["找到.txt"])])
        store.toggleFavorite("")
        store.collect([oldFile, missing])
        let beforeRefs = store.basket
        let original = try JSONEncoder().encode(store.projects.sorted { $0.name < $1.name })
        let alias = fixture.directory.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other)
        do {
            _ = try RelocationCandidate.check(alias, for: a, others: [b], excluded: fixture.data, previous: store.assets)
            preconditionFailure("alias accepted")
        } catch {}
        let lowMatch = RelocationMatch(old: store.assets, new: scanFolder(other).assets)
        assert(lowMatch.requiresConfirmation && lowMatch.strongWarning)
        var prompted = false
        store.relocateProject(a, to: new) { match in
            prompted = true
            assert(match.oldCount == 2 && match.matchingCount == 1 && match.coverage == 0.5 && match.jaccard == 0.5)
            return false
        }
        try await waitFor("cancel completed") { !store.moving }
        let unchanged = try JSONDecoder().decode([Project].self, from: original)
        assert(prompted && store.current?.originalPath == unchanged.first(where: { $0.id == a.id })?.originalPath && store.basket == beforeRefs)
        store.updateConnections()
        await store.waitForConnections()
        let oldReference = beforeRefs[1]
        assert(store.connections.references[oldReference.id]?.url?.path == missing.path)
        var committedBasketObserved = false
        let subscription = store.$basket.dropFirst().sink { references in
            guard let updated = references.first(where: { $0.id == oldReference.id }),
                  updated.originalPath != oldReference.originalPath else { return }
            committedBasketObserved = true
            assert(store.connections.references[updated.id] == .offline)
            assert(store.connections.references[updated.id]?.url == nil)
            assert(store.resolveReference(updated) == nil && store.resolveReference(oldReference) == nil)
        }
        store.relocateProject(a, to: new) { _ in true }
        try await waitFor("new root committed") { !store.moving && !store.scanning && store.root?.path == new.path }
        assert(committedBasketObserved)
        subscription.cancel()
        print("PASS: B3 basket publication and real-time resolution never expose the old Finder location")
        assert(store.selected == a.id && store.current?.name == "keep" && store.current?.added == a.added)
        assert(store.isFavorite("") && store.currentAnnotations["找到.txt"]?.starred == true && store.query == "找到")
        assert(store.activity.added[a.id.uuidString]?.isEmpty ?? true)
        assert(store.basket.map(\.id) == beforeRefs.map(\.id))
        assert(store.resolveReference(store.basket[0])?.path == newFile.path)
        assert(store.basket[1].bookmark == nil && store.resolveReference(store.basket[1]) == nil)
        assert(FileManager.default.fileExists(atPath: missing.path))
        await store.shutdownAndWait()
        let restart = Store(directory: fixture.data, monitor: false)
        try await waitFor("relocated project restarted") { !restart.scanning }
        assert(restart.root?.path == new.path && restart.resolveReference(restart.basket[1]) == nil)
        restart.selected = b.id
        try await waitFor("activate B") { !restart.scanning }
        restart.query = "无关"
        let move = fixture.directory.appendingPathComponent("new-er")
        try FileManager.default.moveItem(at: new, to: move)
        restart.relocateProject(a, to: move) { _ in true }
        try await waitFor("noncurrent move") { !restart.moving }
        assert(restart.selected == b.id && restart.query == "无关")
        let mount = try fixture.folder("mounted-fixture")
        let image = fixture.directory.appendingPathComponent("fixture.dmg")
        try disk(["create", "-size", "16m", "-fs", "HFS+", "-volname", "Nook test volume", image.path])
        try disk(["attach", "-nobrowse", "-mountpoint", mount.path, image.path])
        do {
            let cross = mount.appendingPathComponent("copied", isDirectory: true)
            try FileManager.default.copyItem(at: move, to: cross)
            let current = try require(restart.projects.first(where: { $0.id == a.id }))
            restart.relocateProject(current, to: cross) { _ in true }
            try await waitFor("cross-volume relocation") { !restart.moving }
            let relocated = try require(restart.projects.first(where: { $0.id == a.id }))
            assert(relocated.id == a.id && relocated.volumeID != current.volumeID)
            assert(relocated.relativePath == "copied")
            assert(restart.resolveReference(restart.basket[0])?.path == cross.appendingPathComponent("找到.txt").path)
            assert(restart.resolveReference(restart.basket[1]) == nil)
        } catch {
            try? disk(["detach", mount.path])
            throw error
        }
        try disk(["detach", mount.path])
        await restart.shutdownAndWait()
        print("PASS: relocation matching, duplicate symlink rejection, transactional cancel, stale basket rejection, same-volume, temporary cross-volume and restart")
    }
    private static func disk(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw FileMoves.failure("hdiutil failed: \(arguments[0])") }
    }

}
