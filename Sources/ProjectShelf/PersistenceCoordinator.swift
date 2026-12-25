import Foundation

/// Serializes changes to one data directory. User documents that fail to load
/// stay protected until the user repairs them and restarts.
final class PersistenceCoordinator {
    struct Change: Codable {
        let path: String
        let contents: Data?

        static func write<Value: Encodable>(_ value: Value, to path: String) throws -> Self {
            .init(path: path, contents: try JSONEncoder().encode(value))
        }
    }

    private struct Pending {
        let started: DispatchTime
        let token: UUID
        let apply: () throws -> Void
    }

    let directory: URL
    private let queue = DispatchQueue(label: "local.projectshelf.persistence", qos: .utility)
    private let fileManager = FileManager.default
    private let report: (String) -> Void
    private var pending: [String: Pending] = [:]
    private var protectedPaths: Set<String> = []
    private var recoveryBlocked = false

    init(directory: URL, report: @escaping (String) -> Void) {
        self.directory = directory
        self.report = report
    }

    func start() throws {
        try queue.sync {
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                try recover()
            } catch {
                recoveryBlocked = true
                throw error
            }
        }
    }

    func read<Value: Decodable>(_ type: Value.Type, from path: String, userData: Bool = true, reportFailure: Bool = true,
                                validating isValid: (Value) -> Bool = { _ in true }) -> Value? {
        queue.sync {
            do {
                let url = try destination(path)
                let value = try JSONDecoder().decode(type, from: Data(contentsOf: url))
                guard isValid(value) else { throw CocoaError(.fileReadCorruptFile) }
                return value
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return nil
            } catch {
                if userData {
                    protectedPaths.insert(path)
                    if reportFailure { report("读取 \(path) 失败，原文件已保护。\(error.localizedDescription)") }
                }
                return nil
            }
        }
    }

    func readMap<Value: Decodable>(_ type: Value.Type, from path: String) -> [String: Value] {
        queue.sync {
            do {
                let data = try Data(contentsOf: destination(path))
                let object = try JSONSerialization.jsonObject(with: data)
                guard let entries = object as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
                var values: [String: Value] = [:]
                for (key, entry) in entries {
                    do {
                        let payload = try JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed)
                        values[key] = try JSONDecoder().decode(type, from: payload)
                    } catch {
                        protectedPaths.insert(path)
                    }
                }
                if protectedPaths.contains(path) { report("读取 \(path) 时发现损坏的项目记录，原文件已保护。") }
                return values
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return [:]
            } catch {
                protectedPaths.insert(path)
                report("读取 \(path) 失败，原文件已保护。\(error.localizedDescription)")
                return [:]
            }
        }
    }

    func save<Value: Encodable>(_ value: Value, to path: String, delay: Double = 0, maximumDelay: Double = 5) {
        queue.async {
            let now = DispatchTime.now()
            let item = Pending(started: self.pending[path]?.started ?? now, token: UUID()) {
                try self.apply(.write(value, to: path))
            }
            self.pending[path] = item
            let token = item.token
            self.queue.asyncAfter(deadline: min(now + delay, item.started + maximumDelay)) { [weak self] in
                guard let self, self.pending[path]?.token == token else { return }
                self.complete(path)
            }
        }
    }

    func flush() {
        queue.sync { flushPending() }
    }

    /// Call only for an operation whose entire metadata snapshot must survive a crash.
    /// Once the intent is durable, startup may replay it without repeating any source file operation.
    func commit(_ changes: [Change]) throws {
        try queue.sync { try commitOnQueue(changes) }
    }

    /// For metadata following a file operation that has already completed.
    func commitUnprotected(_ changes: [Change]) throws -> [String] {
        try queue.sync {
            let skipped = Set(changes.lazy.map(\.path).filter(protectedPaths.contains))
            try commitOnQueue(changes.filter { !skipped.contains($0.path) })
            return skipped.sorted()
        }
    }

    private func commitOnQueue(_ changes: [Change]) throws {
        guard !changes.isEmpty else { return }
        guard !recoveryBlocked else { throw CocoaError(.fileWriteUnknown) }
        let paths = Set(changes.map(\.path))
        for change in changes {
            guard !protectedPaths.contains(change.path) else { throw CocoaError(.fileWriteNoPermission) }
            _ = try destination(change.path)
        }
        for path in pending.keys.sorted() where !paths.contains(path) { complete(path) }
        let journal = "transactions/\(UUID().uuidString).json"
        try apply(.write(changes, to: journal))
        for path in paths { pending.removeValue(forKey: path) }
        do {
            for change in changes { try apply(change) }
            try apply(Change(path: journal, contents: nil))
        } catch {
            recoveryBlocked = true
            throw error
        }
    }

    func remove(_ path: String) {
        queue.sync {
            pending.removeValue(forKey: path)
            do { try apply(Change(path: path, contents: nil)) }
            catch { report("清理 \(path) 失败。\(error.localizedDescription)") }
        }
    }

    private func flushPending() {
        for path in pending.keys.sorted() { complete(path) }
    }

    private func complete(_ path: String) {
        guard let item = pending.removeValue(forKey: path) else { return }
        do { try item.apply() }
        catch { report("保存 \(path) 失败。\(error.localizedDescription)") }
    }

    private func destination(_ path: String) throws -> URL {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var url = directory
        for component in components {
            url.appendPathComponent(String(component))
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        return url
    }

    private func apply(_ change: Change) throws {
        guard !recoveryBlocked, !protectedPaths.contains(change.path) else { throw CocoaError(.fileWriteNoPermission) }
        let url = try destination(change.path)
        if let contents = change.contents {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, options: .atomic)
        } else {
            do { try fileManager.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
        }
    }

    private func recover() throws {
        let folder = try destination("transactions")
        guard fileManager.fileExists(atPath: folder.path) else { return }
        let files = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
            let journal = "transactions/" + file.lastPathComponent
            let changes = try JSONDecoder().decode([Change].self, from: Data(contentsOf: destination(journal)))
            for change in changes {
                guard !change.path.hasPrefix("transactions/") else { throw CocoaError(.fileReadCorruptFile) }
                _ = try destination(change.path)
            }
            for change in changes { try apply(change) }
            try apply(Change(path: journal, contents: nil))
        }
    }
}
