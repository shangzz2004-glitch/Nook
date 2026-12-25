import Foundation

@main struct MediaChecks {
    @MainActor static func main() async throws {
        let fixture = try TestFixture()
        defer { fixture.cleanup() }
        let root = try fixture.folder("media")
        let images: [(String, Int, Int, Int?, Int, Int)] = [
            ("landscape.jpg", 1920, 1080, 1, 1920, 1080),
            ("portrait.jpg", 1080, 1920, 1, 1080, 1920),
            ("rotated6.jpg", 1920, 1080, 6, 1080, 1920),
            ("rotated8.jpg", 3840, 2160, 8, 2160, 3840),
            ("rotated5.jpg", 1920, 1080, 5, 1080, 1920),
            ("rotated7.jpg", 1920, 1080, 7, 1080, 1920),
            ("mirrored.jpg", 1920, 1080, 2, 1920, 1080),
            ("square.png", 1024, 1024, nil, 1024, 1024)
        ]
        for (name, width, height, orientation, _, _) in images {
            try MediaFixtures.image(root.appendingPathComponent(name), width: width, height: height, orientation: orientation)
        }
        let videos: [(String, Int, Int, Int, Double, Int, Int)] = [
            ("landscape.mov", 1920, 1080, 0, 0.3, 1920, 1080),
            ("portrait.mov", 1080, 1920, 0, 0.3, 1080, 1920),
            ("rotated90.mov", 1920, 1080, 90, 0.3, 1080, 1920),
            ("rotated270.mov", 1920, 1080, 270, 0.3, 1080, 1920),
            ("square.mov", 320, 320, 0, 0.3, 320, 320),
            ("short.mov", 96, 64, 0, 14.9, 96, 64),
            ("mediumStart.mov", 96, 64, 0, 15, 96, 64),
            ("mediumEnd.mov", 96, 64, 0, 60, 96, 64),
            ("long.mov", 96, 64, 0, 60.1, 96, 64)
        ]
        for (name, width, height, rotation, duration, _, _) in videos {
            try await MediaFixtures.video(root.appendingPathComponent(name), width: width, height: height, duration: duration, rotation: rotation)
        }
        try MediaFixtures.audio(root.appendingPathComponent("sound.wav"), duration: 1.25)
        try fixture.file("damaged.jpg", in: root, bytes: Data([0xff, 0xd8, 0xff]))
        try fixture.file("truncated.mov", in: root, bytes: Data(try Data(contentsOf: root.appendingPathComponent("square.mov")).prefix(25)))
        try fixture.file("zero.jpg", in: root, bytes: Data())
        try fixture.file("plain.txt", in: root)
        let store = Store(directory: fixture.data, monitor: false)
        let project = Project(name: "media", originalPath: root.path, relativePath: "")
        store.projects = [project]; store.save(); store.selected = project.id
        try await waitFor("real media pipeline", timeout: .seconds(35)) { !store.scanning && !store.mediaAnalyzing && store.currentMedia.count == 21 }
        for (name, _, _, _, width, height) in images {
            let record = try require(store.currentMedia[name], name)
            assert(record.width == width && record.height == height, "\(name): \(record)")
        }
        for (name, _, _, _, duration, width, height) in videos {
            let record = try require(store.currentMedia[name], name)
            assert(record.width == width && record.height == height, "\(name): \(record)")
            assert(abs((record.durationSeconds ?? -1) - duration) < 0.002, "\(name): \(record)")
        }
        assert(store.currentMedia["short.mov"]?.duration == .short)
        assert(store.currentMedia["mediumStart.mov"]?.duration == .medium)
        assert(store.currentMedia["mediumEnd.mov"]?.duration == .medium)
        assert(store.currentMedia["long.mov"]?.duration == .long)
        assert(store.currentMedia["rotated8.jpg"]?.resolution == .uhd4K)
        let audio = try require(store.currentMedia["sound.wav"])
        assert(abs((audio.durationSeconds ?? 0) - 1.25) < 0.002 && audio.orientation == nil && audio.resolution == nil)
        assert(store.currentMedia["damaged.jpg"]?.status == .failed && store.currentMedia["zero.jpg"]?.status == .failed)
        assert(store.currentMedia["truncated.mov"]?.status == .failed && store.currentMedia["plain.txt"] == nil)
        store.filter = "视频"
        store.assetFilters.orientation = .portrait
        store.assetFilters.resolution = .fullHD
        store.assetFilters.duration = .short
        let expected = Set(["portrait.mov", "rotated90.mov", "rotated270.mov"])
        assert(Set(store.visible.map(\.path)) == expected)
        let changed = try require(store.assetsByPath["rotated90.mov"])
        let changedURL = root.appendingPathComponent(changed.path)
        let gate = CheckGate(), limits = ResourceSlots(1)
        let service = MediaMetadataService(videoSlots: limits, extract: { _, asset in
            await gate.pause()
            return MediaRecord(fingerprint: FileFingerprint(asset), width: 1080, height: 1920,
                               durationSeconds: 1, status: .ready, extractorVersion: MediaExtractor.version)
        })
        let changedRun = Task {
            await service.process([changed], root: root, cached: [:]) { _ in preconditionFailure("stale fingerprint published") }
        }
        await gate.waitForArrival()
        let original = try Data(contentsOf: changedURL)
        try Data(original.dropLast()).write(to: changedURL)
        await gate.release()
        await changedRun.value
        try original.write(to: changedURL)
        let cancel = CheckGate()
        let cancelling = MediaMetadataService(videoSlots: limits, extract: { _, asset in
            await cancel.pause()
            return MediaRecord(fingerprint: FileFingerprint(asset), status: .ready, extractorVersion: MediaExtractor.version)
        })
        let valid = try require(scanFolder(root).assets.first { $0.path == changed.path })
        let cancelled = Task {
            await cancelling.process([valid], root: root, cached: [:]) { _ in preconditionFailure("cancelled extraction published") }
        }
        await cancel.waitForArrival()
        cancelled.cancel()
        await cancel.release()
        await cancelled.value
        let mediaPeak = await service.slots.peak, videoPeak = await limits.peak
        assert(mediaPeak <= 2 && videoPeak == 1)
        await store.shutdownAndWait()
        try FileManager.default.moveItem(at: root, to: fixture.directory.appendingPathComponent("offline-media"))
        let restarted = Store(directory: fixture.data, monitor: false)
        try await waitFor("offline media cache") { !restarted.scanning }
        assert(restarted.root == nil && Set(restarted.visible.map(\.path)) == expected)
        await restarted.shutdownAndWait()
        print("PASS: native EXIF 1–8 variants, transformed videos, 14.9/15/60/60.1s, WAV, invalid inputs and offline media filtering")
    }
}
