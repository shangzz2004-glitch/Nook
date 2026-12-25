import Foundation

@main struct ConcurrencyChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let a = try fixture.folder("A"), b = try fixture.folder("B")
        try fixture.file("A.txt", in: a)
        try fixture.file("B.txt", in: b)
        let first = Project(name: "A", originalPath: a.path, relativePath: "")
        let second = Project(name: "B", originalPath: b.path, relativePath: "")
        let store = Store(directory: fixture.data, monitor: false)
        let scanGate = CheckGate(), scanCompleted = CheckGate()
        store.scanOperation = { root, excluded, _, _ in
            if root.path == a.path { await scanGate.pause() }
            let result = scanFolder(root, excluding: excluded)
            if root.path == a.path { await scanCompleted.release() }
            return result
        }
        store.projects = [first, second]; store.selected = first.id
        await scanGate.waitForArrival()
        store.selected = second.id
        try await waitFor("B finishes while A paused") { !store.scanning && store.assets.map(\.path) == ["B.txt"] }
        await scanGate.release()
        // The gate confirms A has returned from its scanner. The old token may
        // never apply, even when the underlying scanner ignores cancellation.
        await scanCompleted.pause()
        assert(store.assets.map(\.path) == ["B.txt"])
        let journalRoot = try fixture.folder("journal")
        let persistence = PersistenceCoordinator(directory: journalRoot) { print($0) }
        try persistence.start()
        let obstruction = try fixture.file("blocked", in: journalRoot)
        do {
            try persistence.commit([.write(["first"], to: "completed.json"), .write(["second"], to: "blocked/next.json")])
            preconditionFailure("write failure was not injected")
        } catch {}
        try FileManager.default.removeItem(at: obstruction)
        let recovered = PersistenceCoordinator(directory: journalRoot) { print($0) }
        try recovered.start()
        try recovered.start()
        assert(recovered.read([String].self, from: "completed.json") == ["first"])
        assert(recovered.read([String].self, from: "blocked/next.json") == ["second"])
        recovered.save(["old"], to: "latest.json", delay: 4)
        recovered.save(["new"], to: "latest.json", delay: 2)
        recovered.flush()
        assert(recovered.read([String].self, from: "latest.json") == ["new"])
        recovered.save(["late"], to: "gone.json", delay: 4)
        recovered.remove("gone.json")
        recovered.flush()
        assert(recovered.read([String].self, from: "gone.json") == nil)
        let oldFile = a.appendingPathComponent("A.txt")
        let oldReference = try require(store.makeReference(oldFile))
        assert(oldReference.projectID == first.id)
        store.remove(first)
        store.recordDraggedPaths(["A.txt"], project: first.id, moved: true)
        store.recordUse([oldReference])
        store.flush()
        let savedActivity = try require(store.persistence.read(ActivityIndex.self, from: "activity.json"))
        assert(store.activity.used[first.id.uuidString] == nil && savedActivity.used[first.id.uuidString] == nil)
        print("PASS: B8 late drag and reference completion cannot revive activity for a removed project")
        await store.shutdownAndWait()
        assert(store.isShutDown && !store.scanning)
        print("PASS: deterministic late scan isolation, interrupted transaction replay, revision ordering and removal barrier")
    }
}
