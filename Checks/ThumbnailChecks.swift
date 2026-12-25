import CoreGraphics
import Foundation

@main struct ThumbnailChecks {
    static func pixel(_ image: CGImage) throws -> (UInt8, UInt8) {
        let rgba = try require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        rgba.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try require(rgba.data).assumingMemoryBound(to: UInt8.self)
        return (bytes[0], bytes[2])
    }

    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let root = try fixture.folder("media")
        try MediaFixtures.image(root.appendingPathComponent("red.jpg"), width: 600, height: 300)
        try MediaFixtures.image(root.appendingPathComponent("blue.jpg"), width: 300, height: 600, red: false)
        try await MediaFixtures.video(root.appendingPathComponent("video.mov"), width: 160, height: 96, duration: 0.3)
        let project = Project(name: "colors", originalPath: root.path, relativePath: "")
        let store = Store(directory: fixture.data, monitor: false)
        store.projects = [project]; store.save(); store.selected = project.id
        try await waitFor("thumbnail fixture scanned") { !store.scanning }
        func key(_ asset: Asset) -> ThumbnailKey { ThumbnailKey(project: project.id, path: asset.path, fingerprint: FileFingerprint(asset)) }
        let red = try require(store.assetsByPath["red.jpg"]), blue = try require(store.assetsByPath["blue.jpg"])
        let video = try require(store.assetsByPath["video.mov"])
        let service = store.thumbnails
        let redOnline = try require(await service.image(key: key(red), url: store.url(for: red), kind: red.kind))
        let blueOnline = try require(await service.image(key: key(blue), url: store.url(for: blue), kind: blue.kind))
        let film = try require(await service.image(key: key(video), url: store.url(for: video), kind: video.kind))
        assert(film.width == 160 && film.height == 96)
        assert(redOnline.width == 448 && blueOnline.height == 448)
        await service.clearMemory()
        let diskBlue = try require(await service.image(key: key(blue), url: nil, kind: blue.kind))
        let diskPixel = try pixel(diskBlue)
        assert(diskPixel.1 > diskPixel.0)
        store.collect([root.appendingPathComponent(red.path)])
        let reference = try require(store.basket.first)
        let basket = try require(store.thumbnailRequest(reference))
        assert(basket.0 == key(red))
        await store.shutdownAndWait()
        await service.shutdown()
        try FileManager.default.moveItem(at: root, to: fixture.directory.appendingPathComponent("offline"))
        let restarted = Store(directory: fixture.data, monitor: false)
        try await waitFor("thumbnail offline restart") { restarted.root == nil && !restarted.scanning }
        let offline = restarted.thumbnails
        let cachedRed = try require(await offline.image(key: key(red), url: nil, kind: red.kind))
        let cachedBlue = try require(await offline.image(key: key(blue), url: nil, kind: blue.kind))
        let rp = try pixel(cachedRed), bp = try pixel(cachedBlue)
        assert(rp.0 > rp.1 && bp.1 > bp.0)
        let wrong = ThumbnailKey(project: project.id, path: red.path, fingerprint: .init(size: red.size + 1, modified: red.modified))
        let stale = await offline.image(key: wrong, url: nil, kind: red.kind)
        assert(stale == nil)
        let new = ThumbnailKey(project: project.id, path: "new-blue.jpg", fingerprint: FileFingerprint(blue))
        try await offline.migrate(from: project.id, path: blue.path, to: project.id, destination: new.path)
        let moved = try require(await offline.image(key: new, url: nil, kind: blue.kind))
        let movedPixel = try pixel(moved)
        assert(movedPixel.1 > movedPixel.0)
        try await offline.clear()
        let usage = await offline.usage()
        assert(usage == 0 && FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("offline/red.jpg").path))
        var now = Date(timeIntervalSince1970: 1)
        let disk = ThumbnailDiskCache(directory: try fixture.folder("lru"), limit: .max / 10, clock: { now })
        try disk.insert(redOnline, key: key(red), fingerprint: FileFingerprint(red))
        now.addTimeInterval(1)
        try disk.insert(blueOnline, key: key(blue), fingerprint: FileFingerprint(blue))
        now.addTimeInterval(1)
        _ = disk.image(key(red))
        disk.limit = Int64(Double(disk.bytesUsed()) * 0.9)
        disk.enforceLimit()
        assert(disk.image(key(red)) != nil && disk.image(key(blue)) == nil)
        let previewURL = fixture.directory.appendingPathComponent("offline/red.jpg")
        let blueURL = previewURL.deletingLastPathComponent().appendingPathComponent(blue.path)
        var serviceClock = Date(timeIntervalSince1970: 10)
        let lru = ThumbnailService(directory: try fixture.folder("service-lru"), settings: CacheSettings(),
                                   videoSlots: ResourceSlots(1), clock: { serviceClock })
        _ = try require(await lru.image(key: key(red), url: previewURL, kind: red.kind))
        serviceClock.addTimeInterval(1)
        _ = try require(await lru.image(key: key(blue), url: blueURL, kind: blue.kind))
        let beforeMemoryHit = await lru.generations
        serviceClock.addTimeInterval(1)
        _ = try require(await lru.image(key: key(red), url: previewURL, kind: red.kind))
        let afterMemoryHit = await lru.generations
        assert(beforeMemoryHit == 2 && afterMemoryHit == beforeMemoryHit)
        let beforeLimit = await lru.usage()
        await lru.setLimit(Int64(Double(beforeLimit) * 0.9))
        await lru.clearMemory()
        let hot = try require(await lru.image(key: key(red), url: nil, kind: red.kind))
        let cold = await lru.image(key: key(blue), url: nil, kind: blue.kind)
        let hotColor = try pixel(hot)
        assert(hotColor.0 > hotColor.1 && cold == nil)
        await lru.shutdown()
        print("PASS: B9 service memory hits update disk LRU and the red pixels survive eviction")
        let requestGate = CheckGate()
        let shared = ThumbnailService(directory: try fixture.folder("shared"), settings: CacheSettings(), videoSlots: ResourceSlots(1), generate: { _, _ in
            await requestGate.pause()
            return redOnline
        })
        let requests = (0..<20).map { _ in Task { await shared.image(key: key(red), url: previewURL, kind: red.kind) } }
        await requestGate.waitForArrival()
        let deadline = ContinuousClock.now + .seconds(5)
        while await shared.joins < 19, ContinuousClock.now < deadline { await Task.yield() }
        let generations = await shared.generations
        let joins = await shared.joins
        assert(generations == 1 && joins == 19)
        await requestGate.release()
        for request in requests {
            let output = await request.value
            assert(output != nil)
        }
        let lateGate = CheckGate()
        let delayed = ThumbnailService(directory: try fixture.folder("late"), settings: CacheSettings(), videoSlots: ResourceSlots(1), generate: { _, _ in
            await lateGate.pause()
            return redOnline
        })
        let late = Task { await delayed.image(key: key(red), url: previewURL, kind: red.kind) }
        await lateGate.waitForArrival()
        try await delayed.clear()
        await lateGate.release()
        let lateResult = await late.value
        let lateUsage = await delayed.usage()
        assert(lateResult == nil && lateUsage == 0)
        await delayed.shutdown()
        await shared.shutdown()
        await restarted.shutdownAndWait()
        await offline.shutdown()
        try await basketOfflineAndPrewarmClear()
        print("PASS: native JPEG/video previews, disk reload, independent offline pixels, shared basket key, fingerprints, rename and deterministic LRU")
    }
    @MainActor private static func basketOfflineAndPrewarmClear() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let a = try fixture.folder("A"), b = try fixture.folder("B")
        let red = a.appendingPathComponent("red.jpg"), blue = b.appendingPathComponent("blue.jpg")
        try MediaFixtures.image(red, width: 600, height: 300)
        try MediaFixtures.image(blue, width: 300, height: 600, red: false)
        let first = Project(name: "A", originalPath: a.path, relativePath: "")
        let second = Project(name: "B", originalPath: b.path, relativePath: "")
        let initial = Store(directory: fixture.data, monitor: false)
        initial.projects = [first, second]; initial.save(); initial.selected = first.id
        try await waitFor("A indexed") { !initial.scanning && initial.root?.path == a.path }
        initial.collect([red])
        let reference = try require(initial.basket.first)
        let request = try require(initial.thumbnailRequest(reference))
        _ = try require(await initial.thumbnails.image(key: request.0, url: red, kind: request.1.kind))
        initial.selected = second.id
        try await waitFor("B selected for restart") { !initial.scanning && initial.root?.path == b.path }
        await initial.shutdownAndWait()
        try FileManager.default.moveItem(at: a, to: fixture.directory.appendingPathComponent("disconnected-A"))

        let store = Store(directory: fixture.data, monitor: false)
        try await waitFor("restart selected B") { !store.scanning && store.root?.path == b.path }
        await store.waitForConnections()
        assert(store.selected == second.id && store.media[first.id] == nil)
        let savedReference = try require(store.basket.first)
        let offlineRequest = try require(store.thumbnailRequest(savedReference))
        assert(offlineRequest.0.project == first.id && offlineRequest.0.path == "red.jpg" && offlineRequest.2 == nil)
        let restored = try require(await store.thumbnails.image(key: offlineRequest.0, url: offlineRequest.2, kind: offlineRequest.1.kind))
        let color = try pixel(restored)
        assert(color.0 > color.1)
        print("PASS: B6 a non-selected offline project serves its persisted red preview through the basket")

        let onlineAsset = try require(store.assetsByPath["blue.jpg"])
        let blueKey = ThumbnailKey(project: second.id, path: onlineAsset.path, fingerprint: FileFingerprint(onlineAsset))
        let priorGeneration = await store.thumbnails.cacheGeneration
        let priorUsage = await store.thumbnails.usage()
        assert(priorUsage > 0)
        store.cacheSettings.prewarmEnabled = true
        store.schedulePrewarm()
        try await store.clearThumbnailCache()
        let clearedGeneration = await store.thumbnails.cacheGeneration
        assert(clearedGeneration > priorGeneration)
        let rejected = await store.thumbnails.image(key: blueKey, url: blue, kind: onlineAsset.kind, expectedGeneration: priorGeneration)
        assert(rejected == nil)
        try await Task.sleep(for: .milliseconds(3250))
        let clearedUsage = await store.thumbnails.usage()
        assert(clearedUsage == 0)

        _ = try require(await store.thumbnails.image(key: blueKey, url: blue, kind: onlineAsset.kind))
        store.schedulePrewarm()
        try await store.clearThumbnailCache(second.id)
        try await Task.sleep(for: .milliseconds(3250))
        let projectClearedUsage = await store.thumbnails.usage()
        assert(projectClearedUsage == 0)
        await store.shutdownAndWait()
        print("PASS: B7 both clear paths cancel scheduled prewarm and leave disk usage at exactly zero")
    }

}
