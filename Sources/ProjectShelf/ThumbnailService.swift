import AVFoundation
import Foundation
import ImageIO
import QuickLookThumbnailing

actor ThumbnailService {
    private final class Key: NSObject {
        let value: ThumbnailKey
        init(_ value: ThumbnailKey) { self.value = value }
        override var hash: Int { value.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? Key)?.value == value }
    }

    private struct Request {
        let id: UUID
        let task: Task<Void, Never>
        var subscribers: [UUID: CheckedContinuation<CGImage?, Never>]
    }

    private let memory = NSCache<Key, CGImage>()
    private var pending: [ThumbnailKey: Request] = [:]
    private let disk: ThumbnailDiskCache
    private var shuttingDown = false
    private(set) var cacheGeneration: UInt64 = 0
    private var lastFullClear: UInt64 = 0
    private var lastProjectClear: [UUID: UInt64] = [:]
    private(set) var joins = 0
    private let slots = ResourceSlots(2)
    private let videoSlots: ResourceSlots
    private let generate: (URL, String) async -> CGImage?
    private(set) var generations = 0

    init(directory: URL, settings: CacheSettings, videoSlots: ResourceSlots, clock: @escaping () -> Date = Date.init,
         generate: @escaping (URL, String) async -> CGImage? = ThumbnailService.render) {
        disk = ThumbnailDiskCache(directory: directory, limit: settings.diskLimitBytes, clock: clock)
        self.videoSlots = videoSlots
        self.generate = generate
        memory.countLimit = 800
        memory.totalCostLimit = 128 * 1024 * 1024
    }

    func image(key original: ThumbnailKey, url: URL?, kind: String, expectedGeneration: UInt64? = nil) async -> CGImage? {
        let generation = cacheGeneration
        guard !Task.isCancelled, !shuttingDown, expectedGeneration == nil || expectedGeneration == generation else { return nil }
        let key: ThumbnailKey
        if original.fingerprint != nil {
            key = original
        } else {
            let fingerprint: FileFingerprint?
            if let url {
                fingerprint = await Task.detached(priority: .utility) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try? FileFingerprint.read(url)
                }.value
            } else {
                fingerprint = disk.latestFingerprint(for: original)
            }
            guard let fingerprint, !Task.isCancelled, !shuttingDown,
                  isCurrent(generation, for: original),
                  expectedGeneration == nil || expectedGeneration == cacheGeneration else { return nil }
            key = ThumbnailKey(project: original.project, path: original.path, fingerprint: fingerprint)
        }
        if let hit = memory.object(forKey: Key(key)) {
            disk.touch(key)
            return hit
        }
        if let hit = disk.image(key) { cache(hit, key: key); return hit }
        guard let url else { return nil }
        let subscriber = UUID()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                if pending[key] != nil {
                    joins += 1
                    pending[key]?.subscribers[subscriber] = continuation
                    return
                }
                let id = UUID(), generate = generate, slots = slots, videoSlots = videoSlots
                let work = Task.detached(priority: .utility) { [weak self] in
                    guard await slots.acquire() else { return }
                    let video = kind == "视频"
                    if video, !(await videoSlots.acquire()) { await slots.release(); return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    let start = try? FileFingerprint.read(url)
                    var image: CGImage?
                    if !Task.isCancelled, let start, key.fingerprint == nil || key.fingerprint == start {
                        image = await generate(url, kind)
                    }
                    let finish = try? FileFingerprint.read(url)
                    if scoped { url.stopAccessingSecurityScopedResource() }
                    if video { await videoSlots.release() }
                    await slots.release()
                    await self?.complete(key, id: id, generation: generation, image: start == finish && !Task.isCancelled ? image : nil, fingerprint: finish)
                }
                generations += 1
                pending[key] = Request(id: id, task: work, subscribers: [subscriber: continuation])
            }
        }, onCancel: { Task { await self.cancel(key, subscriber: subscriber) } })
    }

    private func cache(_ image: CGImage, key: ThumbnailKey) {
        memory.setObject(image, forKey: Key(key), cost: image.bytesPerRow * image.height)
    }

    private func isCurrent(_ generation: UInt64, for key: ThumbnailKey) -> Bool {
        generation >= lastFullClear && generation >= (key.project.flatMap { lastProjectClear[$0] } ?? 0)
    }

    private func complete(_ key: ThumbnailKey, id: UUID, generation: UInt64, image: CGImage?, fingerprint: FileFingerprint?) {
        guard isCurrent(generation, for: key), let request = pending[key], request.id == id else { return }
        pending.removeValue(forKey: key)
        if let image, let fingerprint {
            cache(image, key: key)
            try? disk.insert(image, key: key, fingerprint: fingerprint)
        }
        for subscriber in request.subscribers.values { subscriber.resume(returning: image) }
    }

    private func cancel(_ key: ThumbnailKey, subscriber: UUID) {
        guard var request = pending[key], let continuation = request.subscribers.removeValue(forKey: subscriber) else { return }
        continuation.resume(returning: nil)
        if request.subscribers.isEmpty {
            pending.removeValue(forKey: key)
            request.task.cancel()
        } else { pending[key] = request }
    }

    private func cancelAll(where matches: (ThumbnailKey) -> Bool) {
        for key in pending.keys.filter(matches) {
            if let request = pending.removeValue(forKey: key) {
                request.task.cancel()
                for subscriber in request.subscribers.values { subscriber.resume(returning: nil) }
            }
        }
    }

    func clearMemory() { memory.removeAllObjects() }
    func usage() -> Int64 { disk.bytesUsed() }
    func setLimit(_ limit: Int64) { disk.limit = limit; disk.enforceLimit() }
    func migrate(from old: UUID, path: String, to new: UUID, destination: String) throws {
        cancelAll { $0.project == old || $0.project == new }
        clearMemory()
        try disk.migrate(from: old, oldPath: path, to: new, newPath: destination)
    }
    func clear(_ project: UUID? = nil) throws {
        cacheGeneration += 1
        if let project { lastProjectClear[project] = cacheGeneration }
        else { lastFullClear = cacheGeneration; lastProjectClear.removeAll() }
        cancelAll { project == nil || $0.project == project }
        clearMemory()
        try disk.clear(project)
    }
    func shutdown() async {
        shuttingDown = true
        let work = pending.values.map(\.task)
        cancelAll { _ in true }
        for task in work { await task.value }
        disk.flush()
    }

    static func render(url: URL, kind: String) async -> CGImage? {
        switch kind {
        case "图片":
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 448]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        case "视频":
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 448, height: 448)
            return await withTaskCancellationHandler(operation: {
                try? await generator.image(at: .zero).image
            }, onCancel: { generator.cancelAllCGImageGeneration() })
        case "音频":
            let audio = AVURLAsset(url: url)
            guard let metadata = try? await audio.load(.commonMetadata) else { return nil }
            let artwork = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork)
            for item in artwork {
                guard let bytes = try? await item.load(.dataValue),
                      let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { continue }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 448]
                if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return image }
            }
            return nil
        default:
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 448, height: 448), scale: 1, representationTypes: .thumbnail)
            return await withTaskCancellationHandler(operation: {
                try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
            }, onCancel: { QLThumbnailGenerator.shared.cancel(request) })
        }
    }
}
