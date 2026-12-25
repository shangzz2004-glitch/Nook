import Foundation

@main struct AnnotationChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let aRoot = try fixture.folder("A"), bRoot = try fixture.folder("B")
        try fixture.file("甲.txt", in: aRoot)
        try fixture.file("乙.jpg", in: aRoot)
        _ = try fixture.folder("A/目录")
        try fixture.file("乙.jpg", in: bRoot)
        let a = Project(name: "A", originalPath: aRoot.path, relativePath: "")
        let b = Project(name: "B", originalPath: bRoot.path, relativePath: "")
        let store = Store(directory: fixture.data, monitor: false)
        assert(store.tagCatalog.tags == TagCatalog.presets.tags)
        do { try store.saveTag(name: " Bgm ", color: .sand); preconditionFailure("duplicate accepted") } catch {}
        do { try store.saveTag(name: " ", color: .sand); preconditionFailure("empty accepted") } catch {}
        do { try store.saveTag(name: String(repeating: "好", count: 21), color: .sand); preconditionFailure("long name accepted") } catch {}
        let tag = store.tagCatalog.tags[0].id
        try store.saveTag(id: tag, name: "已改名", color: .graphite)
        assert(store.tagCatalog.tags[0].id == tag && store.tagCatalog.tags[0].color == .graphite)
        store.projects = [a,b]; store.save(); store.selected = b.id
        try await waitFor("B scanned") { !store.scanning }
        store.toggleTag(tag, on: store.assets)
        store.assetFilters.tagIDs = [tag]
        store.selected = a.id
        try await waitFor("A scanned") { !store.scanning }
        let files = store.assets.filter { !$0.isDirectory }
        store.toggleStar([files[0]])
        assert(store.markState(files, matching: \.starred) == .mixed)
        store.toggleStar(store.assets)
        assert(store.markState(files, matching: \.starred) == .present)
        assert(store.currentAnnotations.count == 2)
        store.toggleStar(files)
        assert(store.currentAnnotations.isEmpty)
        store.toggleTag(tag, on: store.assets)
        store.toggleStar(files)
        store.assetFilters.starredOnly = true
        store.assetFilters.tagIDs = [tag]
        store.query = "乙"
        store.filter = "图片"
        assert(store.visible.map(\.path) == ["乙.jpg"])
        let off = fixture.directory.appendingPathComponent("B-off")
        try FileManager.default.moveItem(at: bRoot, to: off)
        store.selected = b.id
        try await waitFor("B offline") { !store.scanning && store.root == nil }
        assert(store.visible.map(\.path) == ["乙.jpg"])
        store.toggleStar(store.assets)
        assert(store.currentAnnotations["乙.jpg"]?.starred == true)
        try store.deleteTag(tag)
        assert(store.annotations[a.id]?.values.allSatisfy { !$0.tagIDs.contains(tag) } == true)
        assert(store.currentAnnotations["乙.jpg"]?.starred == true && store.assetFilters.tagIDs.isEmpty)
        store.selected = a.id
        try await waitFor("A selected with marked original") { !store.scanning && store.root?.path == aRoot.path }
        let marked = try require(store.assetsByPath["乙.jpg"])
        let original = aRoot.appendingPathComponent(marked.path)
        let originalIdentity = try FileIdentity.read(original)
        let replacementTag = try require(store.tagCatalog.tags.first?.id)
        store.toggleTag(replacementTag, on: [marked])
        store.assetFilters.tagIDs = [replacementTag]
        assert(store.currentAnnotations[marked.path]?.starred == true)
        assert(store.currentAnnotations[marked.path]?.tagIDs == [replacementTag])
        assert(store.visible.map(\.path) == [marked.path])
        try FileManager.default.moveItem(at: original, to: fixture.directory.appendingPathComponent("removed-photo.jpg"))
        store.refresh()
        try await waitFor("full scan confirms old photo missing") { !store.scanning && store.assetsByPath[marked.path] == nil }
        try fixture.file(marked.path, in: aRoot, bytes: Data("different inode".utf8))
        let replacementIdentity = try FileIdentity.read(original)
        assert(replacementIdentity != originalIdentity)
        store.refresh()
        try await waitFor("replacement photo scanned") { !store.scanning && store.assetsByPath[marked.path] != nil }
        assert(store.currentAnnotations[marked.path] == nil && !store.visible.contains(where: { $0.path == marked.path }))
        store.assetFilters.starredOnly = false
        store.assetFilters.tagIDs = [replacementTag]
        assert(!store.visible.contains(where: { $0.path == marked.path }))
        store.selected = b.id
        try await waitFor("B remains offline") { !store.scanning && store.root == nil }
        assert(store.currentAnnotations["乙.jpg"]?.starred == true)
        print("PASS: B5 a confirmed deletion prevents same-path star/tag inheritance and preserves offline marks")
        for tag in store.tagCatalog.tags { try store.deleteTag(tag.id) }
        await store.shutdownAndWait()
        let restored = Store(directory: fixture.data, monitor: false)
        try await waitFor("empty catalog restored") { !restored.scanning }
        assert(restored.tagCatalog.tags.isEmpty && restored.currentAnnotations["乙.jpg"]?.starred == true)
        await restored.shutdownAndWait()
        print("PASS: fixed presets, validated CRUD, mixed selection, independent filters, offline marking and cross-project tag deletion")
    }
}
