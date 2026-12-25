import Foundation

actor ResourceSlots {
    private var available: Int
    private var waiters: [(UUID, CheckedContinuation<Bool, Never>)] = []
    private(set) var peak = 0
    private var active = 0

    init(_ limit: Int) { available = limit }

    func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if available > 0 {
            available -= 1
            active += 1
            peak = max(peak, active)
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: false) }
                else { waiters.append((id, continuation)) }
            }
        }, onCancel: { Task { await self.cancel(id) } })
    }

    private func cancel(_ id: UUID) {
        if let index = waiters.firstIndex(where: { $0.0 == id }) {
            waiters.remove(at: index).1.resume(returning: false)
        }
    }

    func release() {
        if waiters.isEmpty { available += 1; active -= 1 }
        else { waiters.removeFirst().1.resume(returning: true) }
    }
}

struct MediaMetadataService {
    let videoSlots: ResourceSlots
    let slots = ResourceSlots(2)
    var extract: (URL, Asset) async -> MediaRecord = { url, asset in
        await MediaExtractor().extract(url: url, asset: asset)
    }

    func process(_ assets: [Asset], root: URL, cached: [String: MediaRecord],
                 publish: ([String: MediaRecord]) async -> Void) async {
        let now = Date()
        let candidates = assets.filter { asset in
            guard !asset.isDirectory, ["图片", "视频", "音频"].contains(asset.kind) else { return false }
            guard let record = cached[asset.path], record.fingerprint == FileFingerprint(asset),
                  record.extractorVersion == MediaExtractor.version else { return true }
            return record.retryAfter.map { $0 <= now } ?? false
        }
        await withTaskGroup(of: (String, MediaRecord)?.self) { group in
            var todo = candidates.makeIterator()
            var batch: [String: MediaRecord] = [:]
            var last = ContinuousClock.now
            for _ in 0..<2 {
                if let asset = todo.next() { group.addTask { await read(asset, root: root) } }
            }
            for await item in group {
                if Task.isCancelled { group.cancelAll(); break }
                if let (path, record) = item { batch[path] = record }
                if !batch.isEmpty && (batch.count >= 32 || last.duration(to: .now) >= .milliseconds(250)) {
                    await publish(batch)
                    batch.removeAll(keepingCapacity: true)
                    last = .now
                }
                if let asset = todo.next() { group.addTask { await read(asset, root: root) } }
            }
            if !batch.isEmpty && !Task.isCancelled { await publish(batch) }
        }
    }

    private func read(_ asset: Asset, root: URL) async -> (String, MediaRecord)? {
        guard await slots.acquire() else { return nil }
        let video = asset.kind == "视频"
        if video, !(await videoSlots.acquire()) {
            await slots.release()
            return nil
        }
        let url = root.appendingPathComponent(asset.path)
        let scoped = root.startAccessingSecurityScopedResource()
        let result = await extract(url, asset)
        let fingerprint = try? FileFingerprint.read(url)
        if scoped { root.stopAccessingSecurityScopedResource() }
        if video { await videoSlots.release() }
        await slots.release()
        guard !Task.isCancelled, fingerprint == result.fingerprint else { return nil }
        return (asset.path, result)
    }
}
