import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Owned by ThumbnailService's actor. Object names and partition names are
/// generated internally. Source file paths are used only as manifest keys.
final class ThumbnailDiskCache {
    static let rendererVersion = 1
    let root: URL
    var limit: Int64
    private let clock: () -> Date
    private var manifests: [String: ThumbnailManifest] = [:]
    private var dirtyAccess: Set<String> = []
    private var lastAccessWrite = Date.distantPast
    private let fm = FileManager.default

    init(directory: URL, limit: Int64, clock: @escaping () -> Date = Date.init) {
        root = directory.appendingPathComponent("thumbnails", isDirectory: true)
        self.limit = limit
        self.clock = clock
    }

    private func folder(_ partition: String) throws -> URL {
        let partitionURL = root.appendingPathComponent(partition, isDirectory: true)
        for url in [root, partitionURL, partitionURL.appendingPathComponent("objects")] {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        return partitionURL
    }

    private func read(_ partition: String) -> ThumbnailManifest {
        if let manifest = manifests[partition] { return manifest }
        let result: ThumbnailManifest
        if let directory = try? folder(partition),
           let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
           let decoded = try? JSONDecoder().decode(ThumbnailManifest.self, from: data), decoded.schemaVersion == 1 {
            result = decoded
        } else { result = ThumbnailManifest() }
        manifests[partition] = result
        if let directory = try? folder(partition).appendingPathComponent("objects", isDirectory: true) {
            let keep = Set(result.entries.values.map { $0.objectID.uuidString })
            for object in (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
            where UUID(uuidString: object) != nil && !keep.contains(object) {
                let url = directory.appendingPathComponent(object, isDirectory: false)
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { try? fm.removeItem(at: url) }
            }
        }
        return result
    }

    private func save(_ partition: String, _ manifest: ThumbnailManifest) throws {
        let directory = try folder(partition)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
        manifests[partition] = manifest
        dirtyAccess.remove(partition)
    }

    private func object(_ id: UUID, in partition: String) throws -> URL {
        try folder(partition).appendingPathComponent("objects/\(id.uuidString)")
    }

    private func partitions() -> Set<String> {
        var result = Set(manifests.keys)
        if (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true {
            for path in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where path == "external" || UUID(uuidString: path) != nil {
                result.insert(path)
            }
        }
        return result
    }

    func latestFingerprint(for key: ThumbnailKey) -> FileFingerprint? {
        guard let entry = read(key.partition).entries[key.path],
              entry.rendererVersion == Self.rendererVersion else { return nil }
        return entry.fingerprint
    }

    func image(_ key: ThumbnailKey) -> CGImage? {
        guard let entry = read(key.partition).entries[key.path], entry.rendererVersion == Self.rendererVersion,
              key.fingerprint == entry.fingerprint || key.fingerprint == nil,
              let url = try? object(entry.objectID, in: key.partition) else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            try? remove(key.path, in: key.partition)
            return nil
        }
        touch(key)
        return image
    }

    func touch(_ key: ThumbnailKey) {
        var manifest = read(key.partition)
        guard var entry = manifest.entries[key.path], entry.rendererVersion == Self.rendererVersion,
              key.fingerprint == entry.fingerprint || key.fingerprint == nil else { return }
        let now = clock()
        entry.lastAccess = now
        manifest.entries[key.path] = entry
        manifests[key.partition] = manifest
        dirtyAccess.insert(key.partition)
        if now.timeIntervalSince(lastAccessWrite) >= 30 { flush(); lastAccessWrite = now }
    }

    func insert(_ image: CGImage, key: ThumbnailKey, fingerprint: FileFingerprint) throws {
        let directory = try folder(key.partition).appendingPathComponent("objects", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var manifest = read(key.partition)
        let id = UUID(), data = NSMutableData()
        let alpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: alpha = false
        default: alpha = true
        }
        let type = alpha ? UTType.png : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }
        let objectURL = try object(id, in: key.partition)
        try (data as Data).write(to: objectURL, options: .atomic)
        let old = manifest.entries.updateValue(ThumbnailEntry(objectID: id, fingerprint: fingerprint, byteCount: Int64(data.length),
                                                              lastAccess: clock(), pixelWidth: image.width, pixelHeight: image.height,
                                                              rendererVersion: Self.rendererVersion), forKey: key.path)
        do { try save(key.partition, manifest) }
        catch { try? fm.removeItem(at: objectURL); throw error }
        if let old, let url = try? object(old.objectID, in: key.partition) { try? fm.removeItem(at: url) }
        enforceLimit()
    }

    private func remove(_ path: String, in partition: String) throws {
        var manifest = read(partition)
        guard let old = manifest.entries.removeValue(forKey: path) else { return }
        try save(partition, manifest)
        try? fm.removeItem(at: object(old.objectID, in: partition))
    }

    func bytesUsed() -> Int64 {
        partitions().reduce(0) { sum, partition in sum + read(partition).entries.values.reduce(0) { $0 + $1.byteCount } }
    }

    func enforceLimit() {
        var used = bytesUsed()
        guard used > limit else { return }
        let candidates = partitions().flatMap { partition in read(partition).entries.map { (partition, $0.key, $0.value) } }
            .sorted { lhs, rhs in
                if lhs.2.lastAccess == rhs.2.lastAccess { return (lhs.0, lhs.1) < (rhs.0, rhs.1) }
                return lhs.2.lastAccess < rhs.2.lastAccess
            }
        for (partition, path, entry) in candidates where used > limit * 9 / 10 {
            do { try remove(path, in: partition); used -= entry.byteCount }
            catch { continue }
        }
    }

    func migrate(from oldProject: UUID, oldPath: String, to newProject: UUID, newPath: String) throws {
        let oldPartition = oldProject.uuidString, newPartition = newProject.uuidString
        var oldManifest = read(oldPartition)
        for (path, entry) in oldManifest.entries {
            guard let newKey = PathRewriter.rewrite(path, from: oldPath, to: newPath), newKey != path || oldProject != newProject else { continue }
            if oldProject == newProject {
                oldManifest.entries.removeValue(forKey: path)
                let displaced = oldManifest.entries.updateValue(entry, forKey: newKey)
                try save(oldPartition, oldManifest)
                if let displaced { try? fm.removeItem(at: object(displaced.objectID, in: oldPartition)) }
            } else {
                let target = try object(entry.objectID, in: newPartition)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                var newManifest = read(newPartition)
                try fm.copyItem(at: object(entry.objectID, in: oldPartition), to: target)
                let displaced = newManifest.entries.updateValue(entry, forKey: newKey)
                do { try save(newPartition, newManifest) }
                catch { try? fm.removeItem(at: target); throw error }
                try remove(path, in: oldPartition)
                oldManifest = read(oldPartition)
                if let displaced { try? fm.removeItem(at: object(displaced.objectID, in: newPartition)) }
            }
        }
    }

    func flush() {
        for partition in dirtyAccess.sorted() {
            if let manifest = manifests[partition] { try? save(partition, manifest) }
        }
    }

    func clear(_ project: UUID? = nil) throws {
        let targets = project.map { Set([$0.uuidString]) } ?? partitions()
        for partition in targets {
            let url = try folder(partition)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            manifests.removeValue(forKey: partition)
            dirtyAccess.remove(partition)
        }
    }
}
