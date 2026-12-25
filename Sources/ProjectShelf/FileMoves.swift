import Darwin
import Foundation

struct MutationOutcome {
    var committedMoves: [PathMove] = []
    var moved: [PathMove] { committedMoves }
    var createdDirectory: URL?
    var undoEntries: [FileUndoEntry] = []
    var skipped = 0
    var failures: [String] = []
    var warnings: [String] = []
}

struct PlannedMove {
    let source: URL
    let destination: URL
}

enum FileMoves {
    static func validName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains(":"), !name.contains("\0") else {
            throw failure("名称不能为空，也不能包含 / 或 :，或使用 . 和 ..。")
        }
        return name
    }
    static func createFolder(named name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(try validName(name), isDirectory: true)
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) == nil else {
            throw failure("此名称已存在，请换一个名称。")
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }
    static func rename(_ source: URL, to name: String) throws -> URL {
        let destination = source.deletingLastPathComponent().appendingPathComponent(try validName(name))
        if destination.standardizedFileURL == source.standardizedFileURL { return source }
        // moveItem never replaces an existing name; keep both originals intact on conflict.
        try FileManager.default.moveItem(at: source, to: destination)
        return destination
    }
    static func plan(_ sources: [URL], into destination: URL) throws -> [PlannedMove] {
        let fm = FileManager.default
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: target.path, isDirectory: &directory), directory.boolValue else {
            throw failure("目标文件夹不可用，请检查硬盘连接。")
        }
        guard fm.isWritableFile(atPath: target.path) else { throw failure("目标文件夹没有写入权限。") }
        var unique: [URL] = []
        for source in sources {
            guard source.isFileURL else { throw failure("只支持移动本地文件和文件夹。") }
            // Resolve the parent, preserving a dragged symlink itself rather than moving its target.
            let url = PathRewriter.canonicalEntry(source)
            guard !unique.contains(url) else { continue }
            _ = try fm.attributesOfItem(atPath: url.path)
            unique.append(url)
        }
        let topLevel = unique.filter { child in
            !unique.contains { parent in
                parent != child && Paths.relative(child, to: parent) != nil
                    && (try? fm.attributesOfItem(atPath: parent.path)[.type] as? FileAttributeType) == .typeDirectory
            }
        }
        var reserved = Set<String>()
        var result: [PlannedMove] = []
        for source in topLevel {
            let type = try fm.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
            if type == .typeDirectory && Paths.relative(target, to: source) != nil {
                throw failure("不能将“\(source.lastPathComponent)”移到它自己或它的子文件夹里。")
            }
            if source.deletingLastPathComponent() == target { continue }
            let base = type == .typeDirectory ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            let ext = type == .typeDirectory || source.pathExtension.isEmpty ? "" : "." + source.pathExtension
            var output = target.appendingPathComponent(source.lastPathComponent)
            var number = 2
            while (try? fm.attributesOfItem(atPath: output.path)) != nil || reserved.contains(output.path) {
                output = target.appendingPathComponent("\(base) (\(number))\(ext)")
                number += 1
            }
            reserved.insert(output.path)
            result.append(PlannedMove(source: source, destination: output))
        }
        return result
    }

    static func move(_ sources: [URL], into destination: URL, expectedTarget: FileIdentity? = nil,
                     readUndoIdentity: (URL) throws -> FileIdentity = FileIdentity.read) -> MutationOutcome {
        var result = MutationOutcome()
        do {
            let fm = FileManager.default
            let target = destination.resolvingSymlinksInPath().standardizedFileURL
            let identity = try FileIdentity.read(target)
            guard expectedTarget == nil || expectedTarget == identity else {
                throw failure("目标硬盘或文件夹已改变，已停止移动。")
            }
            let planned = try plan(sources, into: target)
            result.skipped = max(0, sources.count - planned.count)
            for item in planned {
                do {
                    guard try FileIdentity.read(target) == identity else {
                        throw failure("目标硬盘或文件夹已改变，已停止移动。")
                    }
                    // Foundation performs the filesystem move; an existing destination is never overwritten.
                    let parent = try? FileIdentity.read(item.source.deletingLastPathComponent())
                    try fm.moveItem(at: item.source, to: item.destination)
                    result.committedMoves.append(PathMove(source: item.source, destination: item.destination))
                    appendUndo(to: &result, current: item.destination, original: item.source, parent: parent, readIdentity: readUndoIdentity)
                } catch { result.failures.append("\(item.source.lastPathComponent)：\(error.localizedDescription)") }
            }
        } catch { result.failures.append(error.localizedDescription) }
        return result
    }
    static func createFolderOutcome(named name: String, in parent: URL,
                                    readUndoIdentity: (URL) throws -> FileIdentity = FileIdentity.read) throws -> MutationOutcome {
        let created = try createFolder(named: name, in: parent)
        var result = MutationOutcome(createdDirectory: created)
        appendUndo(to: &result, current: created, original: nil, parent: nil, readIdentity: readUndoIdentity)
        return result
    }

    static func renameOutcome(_ source: URL, to name: String,
                              readUndoIdentity: (URL) throws -> FileIdentity = FileIdentity.read) throws -> MutationOutcome {
        let source = PathRewriter.canonicalEntry(source)
        let parent = try? FileIdentity.read(source.deletingLastPathComponent())
        let renamed = try rename(source, to: name)
        guard renamed != source else { return MutationOutcome() }
        var result = MutationOutcome(committedMoves: [PathMove(source: source, destination: renamed)])
        appendUndo(to: &result, current: renamed, original: source, parent: parent, readIdentity: readUndoIdentity)
        return result
    }

    private static func appendUndo(to result: inout MutationOutcome, current: URL, original: URL?,
                                   parent: FileIdentity?, readIdentity: (URL) throws -> FileIdentity) {
        do {
            guard original == nil || parent != nil else { throw failure("无法确认原目录身份。") }
            result.undoEntries.append(FileUndoEntry(current: current, original: original,
                                                    identity: try readIdentity(current), originalParent: parent))
        } catch {
            result.warnings.append("已变更“\(current.lastPathComponent)”，无法建立撤销记录：\(error.localizedDescription)")
        }
    }

    static func failure(_ description: String) -> NSError {
        NSError(domain: "Suiqu.FileMoves", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }
}

struct FileIdentity: Equatable {
    let device: NSNumber
    let inode: NSNumber
    static func read(_ url: URL) throws -> FileIdentity {
        let info = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let device = info[.systemNumber] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber else { throw FileMoves.failure("无法确认文件身份。") }
        return FileIdentity(device: device, inode: inode)
    }
}
struct FileUndoEntry {
    let current: URL
    let original: URL? // nil means a newly created, still-empty folder.
    let identity: FileIdentity
    let originalParent: FileIdentity?
}
struct FileUndoBatch {
    var name: String
    var entries: [FileUndoEntry]
}
extension FileMoves {
    static func undo(_ entries: [FileUndoEntry], willRemoveDirectory: (URL) -> Void = { _ in }) -> (remaining: [FileUndoEntry], failures: [String]) {
        var remaining: [FileUndoEntry] = [], failures: [String] = []
        for entry in entries.reversed() {
            do {
                guard try FileIdentity.read(entry.current) == entry.identity else { throw failure("文件已被替换，停止撤销。") }
                if let original = entry.original {
                    guard try FileIdentity.read(original.deletingLastPathComponent()) == entry.originalParent else { throw failure("原目录不可用或已改变。") }
                    // Foundation refuses an existing destination, including same-name folders.
                    try FileManager.default.moveItem(at: entry.current, to: original)
                } else {
                    willRemoveDirectory(entry.current)
                    guard try FileIdentity.read(entry.current) == entry.identity else { throw failure("文件夹已被替换，停止撤销。") }
                    let status = entry.current.withUnsafeFileSystemRepresentation { path in
                        path.map { Darwin.rmdir($0) } ?? -1
                    }
                    guard status == 0 else {
                        let code = errno
                        if code == ENOTEMPTY || code == EEXIST { throw failure("文件夹已有内容，保留文件夹。") }
                        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
                    }
                }
            } catch { remaining.insert(entry, at: 0); failures.append("\(entry.current.lastPathComponent)：\(error.localizedDescription)") }
        }
        return (remaining, failures)
    }
}
