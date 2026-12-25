import Foundation

@main struct PerformanceChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let store = Store(directory: fixture.data, monitor: false)
        var seed: UInt64 = 0x4e6f6f6b
        for size in [10_000, 50_000, 100_000] {
            store.assets = (0..<size).map { index in
                seed = 2_862_933_555_777_941_757 &* seed &+ 3_037_000_493
                return Asset(path: "scene-\(index)-\(seed % 10000).jpg", size: Int64(seed % 100_000), modified: .distantPast)
            }
            try await waitFor("\(size) snapshot", timeout: .seconds(25)) { store.visible.count == size }
            let computations = store.browserComputations
            for _ in 0..<100 { assert(store.visible.count == size) }
            let first = try require(store.visible.first)
            for _ in 0..<100 { store.select(first.path) }
            store.appearance.palette = .sand
            assert(store.browserComputations == computations)
            let start = ContinuousClock.now
            store.query = "scene-123"
            try await waitFor("\(size) filtered snapshot", timeout: .seconds(25)) { store.visible.count < size }
            assert(store.visible.allSatisfy { $0.path.localizedStandardContains("scene-123") })
            print("Search \(size): \(start.duration(to: .now))")
            store.query = ""
            try await waitFor("\(size) reset", timeout: .seconds(25)) { store.visible.count == size }
        }
        let root = try fixture.folder("connection")
        try fixture.file("test.txt", in: root)
        let project = Project(name: "connection", originalPath: root.path, relativePath: "")
        store.projects = [project]; store.selected = project.id
        try await waitFor("connection baseline") { !store.scanning && store.connections.projects[project.id]?.url != nil }
        let before = store.connectionPublications
        let writes = store.indexWrites
        for _ in 0..<12 { store.checkConnection(); await store.waitForConnections() }
        assert(store.connectionPublications == before)
        store.refresh()
        try await waitFor("unchanged scan") { !store.scanning }
        assert(store.indexWrites == writes)
        await store.shutdownAndWait()
        print("PASS: 100 visible reads, 100 selection changes and palette changes cause zero recomputations; 12 unchanged connections and unchanged scan cause zero publications or writes")
    }
}
