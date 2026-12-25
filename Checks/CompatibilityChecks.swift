import AppKit
import Foundation

@main struct CompatibilityChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let root = try fixture.folder("工作 A-中文/深层")
        let source = try fixture.file("样片.txt", in: root)
        let online = Project(name: "工作 A-中文", originalPath: root.path, relativePath: "",
                             bookmark: try root.bookmarkData())
        let offline = Project(name: "离线", originalPath: fixture.directory.appendingPathComponent("missing").path,
                              volumeID: "unmounted-volume", relativePath: "离线")
        let reference = FileReference(originalPath: source.path, bookmark: try source.bookmarkData(),
                                      projectID: online.id, projectPath: "样片.txt", volumeID: nil, volumePath: nil)
        let old = PersistenceCoordinator(directory: fixture.data) { print($0) }
        try old.start()
        let appearance = AppearanceOptions(palette: .rose, material: .liquidGlass)
        let behavior = BehaviorSettings(shortcut: .optionSpace, nearCursor: false)
        let state = [online.id.uuidString: ["folder": "", "query": "样片", "filter": "全部", "allFiles": true] as [String: Any]]
        try JSONSerialization.data(withJSONObject: state).write(to: fixture.data.appendingPathComponent("browsing.json"))
        try old.commit([
            .write([online, offline], to: "projects.json"),
            .write([reference], to: "basket.json"),
            .write(appearance, to: "appearance.json"),
            .write(behavior, to: "behavior.json")
        ])
        let session = Data("{\"selected\":\"\(online.id)\",\"compact\":true,\"floating\":false}".utf8)
        try session.write(to: fixture.data.appendingPathComponent("session.json"))
        let corruptBytes = Data("broken JSON".utf8)
        try corruptBytes.write(to: fixture.data.appendingPathComponent("favorites.json"))
        try corruptBytes.write(to: fixture.data.appendingPathComponent("\(online.id).json"))
        let store = Store(directory: fixture.data, monitor: false)
        try await waitFor("1.3 fixture loaded") { !store.scanning }
        assert(store.projects.map(\.id) == [online.id, offline.id])
        assert(store.basket == [reference] && store.resolveReference(reference)?.path == source.path)
        assert(store.appearance == appearance && store.behavior == behavior)
        assert(store.compact && !store.floating && store.display.previews && store.query == "样片")
        let key = store.scrollKey
        store.assetFilters.starredOnly = true
        assert(store.scrollKey != key)
        store.toggleFavorite("")
        store.flush()
        let preserved = try Data(contentsOf: fixture.data.appendingPathComponent("favorites.json"))
        assert(preserved == corruptBytes)
        await store.shutdownAndWait()
        let restarted = Store(directory: fixture.data, monitor: false)
        try await waitFor("restarted 1.3 fixture") { !restarted.scanning }
        assert(restarted.assetFilters.starredOnly && restarted.query == "样片")
        assert(restarted.projects[0].bookmark == online.bookmark)
        assert(restarted.basket[0].id == reference.id)
        await restarted.shutdownAndWait()
        // The earlier assertions cover corrupted favorites. Restore that fixture
        // before checking the browsing warning shown by the separate restart.
        try Data("[]".utf8).write(to: fixture.data.appendingPathComponent("favorites.json"))
        let browsingURL = fixture.data.appendingPathComponent("browsing.json")
        let badBrowse = Data("{\"\(online.id)\":{\"query\":123},\"\(offline.id)\":{\"query\":\"仍可读取\"}}".utf8)
        try badBrowse.write(to: browsingURL)
        let damaged = Store(directory: fixture.data, monitor: false)
        try await waitFor("corrupt browsing warning") { damaged.alert?.contains("browsing.json") == true && !damaged.scanning }
        assert(damaged.browsing[offline.id.uuidString]?.query == "仍可读取")
        damaged.filter = "图片"
        damaged.flush()
        let unchangedBrowse = try Data(contentsOf: browsingURL)
        assert(unchangedBrowse == badBrowse && damaged.alert != nil)
        await damaged.shutdownAndWait()
        let future = try JSONDecoder().decode(BrowseState.self, from: Data("""
        {"activity":"futureMode","assetFilters":{"orientation":"futureOrientation","starredOnly":true}}
        """.utf8))
        assert(future.activity == nil && future.assetFilters?.orientation == nil && future.assetFilters?.starredOnly == true)
        print("PASS: B1 rejects typed browsing corruption, preserves exact bytes, retains healthy projects and tolerates future enum values")
        print("PASS: 1.3 session, references, old browse/display fields, protected user JSON and rebuilt index")
    }
}
