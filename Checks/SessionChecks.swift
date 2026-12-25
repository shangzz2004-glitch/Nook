import AppKit
import SwiftUI

@main struct SessionChecks {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let project = Project(name: "离线项目", originalPath: directory.appendingPathComponent("未连接").path, volumeID: nil, relativePath: "")
        let first = Store(directory: directory, monitor: false)
        first.projects = [project]
        first.save()
        first.selected = project.id
        first.compact = true
        first.floating = false
        first.appearance = AppearanceOptions(palette: .sand, material: .liquidGlass)
        first.flush()
        let second = Store(directory: directory, monitor: false)
        assert(second.appearance == first.appearance)
        assert(second.selected == project.id)
        assert(second.compact && !second.floating)
        assert(second.root == nil)
        assert(second.windowSize == NSSize(width: 340, height: 430))
        print("PASS: restore project, compact window, pin preference and offline state")
        let sourceDirectory = directory.appendingPathComponent("拖入来源")
        let targetDirectory = directory.appendingPathComponent("拖入目标")
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        let dragged = sourceDirectory.appendingPathComponent("访达拖入.txt")
        let bytes = Data("NSItemProvider 文件路径解码与实际移动".utf8)
        try bytes.write(to: dragged)
        let dropStore = Store(directory: directory.appendingPathComponent("drop-settings"), monitor: false)
        dropStore.root = targetDirectory
        assert(dropStore.dropDestination() == targetDirectory)
        dropStore.allFiles = true
        assert(dropStore.dropDestination() == nil)
        dropStore.allFiles = false
        let provider = NSItemProvider(item: dragged.dataRepresentation as NSData, typeIdentifier: "public.file-url")
        dropStore.receiveDrop([provider], into: targetDirectory)
        for _ in 0..<500 {
            if !dropStore.moving { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        assert(!dropStore.moving)
        assert(dropStore.alert == nil)
        assert(!FileManager.default.fileExists(atPath: dragged.path))
        let movedBytes = try Data(contentsOf: targetDirectory.appendingPathComponent("访达拖入.txt"))
        assert(movedBytes == bytes)
        assert(dropStore.undoHistory.count == 1)
        dropStore.undoLastOperation()
        await waitForIdle(dropStore)
        assert(FileManager.default.fileExists(atPath: dragged.path))
        assert(!FileManager.default.fileExists(atPath: targetDirectory.appendingPathComponent("访达拖入.txt").path))
        dropStore.receiveDrop([provider], into: targetDirectory)
        await waitForIdle(dropStore)
        try Data("同名新文件".utf8).write(to: dragged)
        dropStore.undoLastOperation()
        await waitForIdle(dropStore)
        assert(dropStore.undoHistory.count == 1)
        assert(tryRead(dragged) == Data("同名新文件".utf8))
        assert(tryRead(targetDirectory.appendingPathComponent("访达拖入.txt")) == bytes)
        try FileManager.default.removeItem(at: dragged)
        dropStore.undoLastOperation()
        await waitForIdle(dropStore)
        assert(dropStore.undoHistory.isEmpty)
        dropStore.alert = nil
        dropStore.receiveDrop([provider], into: targetDirectory)
        await waitForIdle(dropStore)
        let beforeRename = targetDirectory.appendingPathComponent("访达拖入.txt")
        dropStore.renameFile(beforeRename, to: "重命名.txt")
        await waitForIdle(dropStore)
        assert(FileManager.default.fileExists(atPath: targetDirectory.appendingPathComponent("重命名.txt").path))
        dropStore.undoLastOperation()
        await waitForIdle(dropStore)
        assert(tryRead(beforeRename) == bytes)
        print("PASS: actual move/rename undo, collision refusal, retained failed undo and successful retry")
        let associated = Project(name: "待移除关联", originalPath: targetDirectory.path, volumeID: nil, relativePath: "")
        dropStore.projects = [associated]
        dropStore.selected = associated.id
        dropStore.save()
        dropStore.remove(associated)
        dropStore.flush()
        let restored = Store(directory: directory.appendingPathComponent("drop-settings"), monitor: false)
        assert(restored.projects.isEmpty)
        assert(FileManager.default.fileExists(atPath: targetDirectory.path))
        let preserved = try Data(contentsOf: targetDirectory.appendingPathComponent("访达拖入.txt"))
        assert(preserved == bytes)
        print("PASS: appearance persistence and unlink preserves original files")
        print("PASS: file-URL drop provider decoding, actual move, all-files destination guard")

        try await browsingChecks(in: directory)
        try await workflowChecks(in: directory)
        for store in [first, second, dropStore, restored] { await store.shutdownAndWait() }
    }
    @MainActor static func waitForIdle(_ store: Store) async {
        for _ in 0..<1000 {
            if !store.moving && !store.scanning { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        assert(!store.moving && !store.scanning)
    }
    static func tryRead(_ url: URL) -> Data { (try? Data(contentsOf: url)) ?? Data() }
    @MainActor static func browsingChecks(in directory: URL) async throws {
        let fm = FileManager.default
        let rootA = directory.appendingPathComponent("A")
        let rootB = directory.appendingPathComponent("B")
        for root in [rootA, rootB] {
            try fm.createDirectory(at: root.appendingPathComponent("深层"), withIntermediateDirectories: true)
            for n in 1...5 { try Data("内容".utf8).write(to: root.appendingPathComponent("深层/素材\(n).txt")) }
        }
        let a = Project(name: "A", originalPath: rootA.path, relativePath: "")
        let b = Project(name: "B", originalPath: rootB.path, relativePath: "")
        let settings = directory.appendingPathComponent("browse-settings")
        let store = Store(directory: settings, monitor: false)
        store.projects = [a,b]; store.save(); store.selected = a.id
        await waitForIdle(store)
        store.openFolder("深层"); store.display.mode = "文件图标"
        store.restoreScrollPending = false; store.rememberScroll("深层/素材3.txt", offset: 240)
        store.toggleFavorite("深层")
        let paths = store.visible.map(\.path)
        store.select(paths[0]); store.select(paths[2], modifiers: .command)
        assert(store.selection == Set([paths[0],paths[2]]))
        store.select(paths[4], modifiers: .shift)
        assert(store.selection == Set(paths[2...4]))
        store.selectAll(); assert(store.selection.count == 5)
        store.selected = b.id; await waitForIdle(store)
        assert(store.folder.isEmpty && store.selection.isEmpty && store.currentFavorites.isEmpty)
        store.display.mode = "列表"
        store.selected = a.id; await waitForIdle(store)
        assert(store.folder == "深层" && store.display.mode == "文件图标")
        assert(store.scrollAnchor == "深层/素材3.txt" && store.scrollOffset == 240 && store.isFavorite("深层"))
        store.flush()
        let restored = Store(directory: settings, monitor: false)
        await waitForIdle(restored)
        assert(restored.folder == "深层" && restored.scrollAnchor == "深层/素材3.txt" && restored.scrollOffset == 240)
        assert(restored.display.mode == "文件图标" && restored.isFavorite("深层"))
        restored.renameFile(rootA.appendingPathComponent("深层"), to: "改名目录")
        await waitForIdle(restored)
        assert(restored.folder == "改名目录" && restored.isFavorite("改名目录"))
        restored.undoLastOperation()
        await waitForIdle(restored)
        assert(restored.folder == "深层" && restored.isFavorite("深层"))
        restored.toggleFavorite("深层")
        assert(!restored.isFavorite("深层") && fm.fileExists(atPath: rootA.appendingPathComponent("深层").path))
        print("PASS: command/shift/all selection, isolated per-project folders/views/scroll anchors, restart and favorites persistence")
        await store.shutdownAndWait()
        await restored.shutdownAndWait()
    }

    @MainActor static func workflowChecks(in directory: URL) async throws {
        let fm = FileManager.default
        let aRoot = directory.appendingPathComponent("工作流A")
        let bRoot = directory.appendingPathComponent("工作流B")
        try fm.createDirectory(at: aRoot.appendingPathComponent("深层"), withIntermediateDirectories: true)
        try fm.createDirectory(at: bRoot, withIntermediateDirectories: true)
        let aFile = aRoot.appendingPathComponent("现有.txt"), bFile = bRoot.appendingPathComponent("跨项目.txt")
        let bytes = Data("引用不搬动原始内容".utf8)
        try bytes.write(to: aFile); try bytes.write(to: bFile)
        let a = Project(name: "工作流A", originalPath: aRoot.path, relativePath: "")
        let b = Project(name: "工作流B", originalPath: bRoot.path, relativePath: "")
        let settings = directory.appendingPathComponent("workflow-settings")
        let store = Store(directory: settings, monitor: false)
        store.projects = [a,b]; store.save(); store.selected = a.id
        await waitForIdle(store)
        assert(store.activity.added[a.id.uuidString, default: [:]].isEmpty)
        store.collect([aFile, bFile, aFile, directory.appendingPathComponent("不存在.txt")])
        assert(store.basket.count == 2)
        assert(tryRead(aFile) == bytes && tryRead(bFile) == bytes)
        let ids = store.basket.map { $0.id.uuidString }
        store.selectBasket(ids[0]); store.selectBasket(ids[1], modifiers: .command)
        assert(store.basketSelection == Set(ids))
        let recorded = store.basket[0]
        store.recordUse([recorded])
        store.activityFilter = .used
        assert(store.dropDestination() == nil)
        assert(store.visible.map(\.path) == ["现有.txt"])
        let newFile = aRoot.appendingPathComponent("深层/新素材.txt")
        try bytes.write(to: newFile)
        try fm.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: newFile.path)
        store.refresh(); await waitForIdle(store)
        store.activityFilter = .added
        assert(store.visible.map(\.path) == ["深层/新素材.txt"])
        store.activityFilter = .all
        store.renameFile(aFile, to: "改名.txt"); await waitForIdle(store)
        assert(store.basket[0].id == recorded.id && store.basket[0].name == "改名.txt")
        assert(store.resolveReference(store.basket[0])?.lastPathComponent == "改名.txt")
        store.activityFilter = .used
        assert(store.visible.map(\.path) == ["改名.txt"])
        store.undoLastOperation(); await waitForIdle(store)
        assert(store.resolveReference(store.basket[0])?.resolvingSymlinksInPath() == aFile.resolvingSymlinksInPath())
        store.behavior.shortcut = .optionSpace; store.behavior.nearCursor = false
        store.flush()
        let restored = Store(directory: settings, monitor: false)
        await waitForIdle(restored)
        assert(restored.basket.count == 2 && restored.behavior == store.behavior)
        assert(restored.activityFilter == .used && restored.visible.map(\.path) == ["现有.txt"])
        var wrongDisk = restored.basket[0]
        wrongDisk.bookmark = nil; wrongDisk.projectID = nil; wrongDisk.volumeID = "not-a-mounted-volume"
        assert(restored.resolveReference(wrongDisk) == nil)
        restored.remove(a)
        assert(restored.basket.count == 2 && restored.resolveReference(restored.basket[0])?.resolvingSymlinksInPath() == aFile.resolvingSymlinksInPath())
        restored.removeBasket(Set(ids))
        assert(restored.basket.isEmpty && tryRead(aFile) == bytes && tryRead(bFile) == bytes)
        let external = directory.appendingPathComponent("外部引用.txt")
        try bytes.write(to: external)
        let provider = NSItemProvider(item: external.dataRepresentation as NSData, typeIdentifier: "public.file-url")
        restored.collectDrop([provider])
        for _ in 0..<200 {
            if !restored.basket.isEmpty { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        assert(restored.basket.count == 1 && tryRead(external) == bytes)
        try fm.removeItem(at: external)
        assert(restored.resolveReference(restored.basket[0]) == nil && restored.basket.count == 1)
        print("PASS: basket reference-only collection/drop, deduplication, multi-selection, offline entries, remount identity guard, unlink fallback, rename/undo, clear preservation and persistence")
        print("PASS: recent activity baseline, discovered-time ordering, used files, project scope, renamed references and behavior persistence")

        let watched = Store(directory: directory.appendingPathComponent("watch-settings"), monitor: true)
        watched.projects = [a,b]; watched.selected = a.id
        await waitForIdle(watched)
        let nested = aRoot.appendingPathComponent("深层/实时新增.txt")
        let start = Date()
        try bytes.write(to: nested)
        for _ in 0..<700 {
            if watched.assets.contains(where: { $0.path == "深层/实时新增.txt" }) && !watched.scanning { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        assert(watched.assets.contains(where: { $0.path == "深层/实时新增.txt" }))
        assert(Date().timeIntervalSince(start) < 7)
        watched.activityFilter = .added
        assert(watched.visible.contains(where: { $0.path == "深层/实时新增.txt" }))
        try fm.removeItem(at: nested)
        for _ in 0..<700 {
            if !watched.assets.contains(where: { $0.path == "深层/实时新增.txt" }) && !watched.scanning { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        assert(!watched.assets.contains(where: { $0.path == "深层/实时新增.txt" }))
        watched.selected = b.id; await waitForIdle(watched)
        try bytes.write(to: aRoot.appendingPathComponent("旧项目变更.txt"))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        assert(!watched.assets.contains(where: { $0.path == "旧项目变更.txt" }))
        assert(watched.current?.id == b.id)
        print("PASS: recursive filesystem events detect nested additions/deletions without manual refresh, recent additions and project watcher replacement")
        for store in [store, restored, watched] { await store.shutdownAndWait() }
    }

}
