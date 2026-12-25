import CoreServices
import Darwin
import Foundation

struct DirectoryChange {
    let path: String
    let flags: FSEventStreamEventFlags
    let eventID: FSEventStreamEventId
}

enum IncrementalScanner {
    static let unreliableFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped |
        kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged |
        kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount
    )

    static func directories(for events: [DirectoryChange], root: URL, excluding: URL, assets: [Asset]) -> Set<String>? {
        if events.contains(where: { $0.flags & unreliableFlags != 0 }) { return nil }
        let indexedDirectories = Set(assets.lazy.filter(\.isDirectory).map(\.path))
        let directoryChangeFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagItemRenamed |
                                                          kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved)
        var paths = Set<String>()
        var directories = Set<String>()
        for event in events {
            let url = URL(fileURLWithPath: event.path).standardizedFileURL
            if Paths.relative(url, to: excluding) != nil { continue }
            guard let relative = Paths.relative(url, to: root), !relative.isEmpty else { return nil }
            if relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
            if event.flags & directoryChangeFlags != 0, indexedDirectories.contains(relative) { return nil }
            paths.insert(relative)
            directories.insert((relative as NSString).deletingLastPathComponent)
        }
        guard paths.count <= 256, directories.count <= 32 else { return nil }
        if assets.count >= 1000 {
            let affected = assets.reduce(into: 0) { count, asset in
                if directories.contains((asset.path as NSString).deletingLastPathComponent) { count += 1 }
            }
            if affected >= 1000 && Double(affected) / Double(assets.count) > 0.3 { return nil }
        }
        return directories
    }

    static func scan(_ directories: Set<String>, root: URL, excluding: URL, assets: [Asset]) -> ScanResult {
        if directories.isEmpty { return ScanResult(assets: assets, error: nil) }
        var indexed = Dictionary(assets.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(grouping: assets) { ($0.path as NSString).deletingLastPathComponent }
        for directory in directories.sorted(by: { ($0.count, $0) < ($1.count, $1) }) {
            if Task.isCancelled { return ScanResult(assets: [], error: "扫描已取消。") }
            let url = directory.isEmpty ? root : root.appendingPathComponent(directory, isDirectory: true)
            do {
                if !directory.isEmpty {
                    var ancestor = url
                    var excluded = false
                    while ancestor.path != root.path {
                        if Paths.relative(ancestor, to: excluding) != nil || ancestor.lastPathComponent.hasPrefix(".") {
                            excluded = true
                            break
                        }
                        let properties = try ancestor.resourceValues(forKeys: ScanRules.keys)
                        if properties.isPackage == true || properties.isSymbolicLink == true || properties.isDirectory != true {
                            excluded = true
                            break
                        }
                        ancestor.deleteLastPathComponent()
                    }
                    if excluded {
                        removeSubtree(directory, from: &indexed)
                        continue
                    }
                    let attributes = try url.resourceValues(forKeys: ScanRules.keys)
                    if let asset = ScanRules.asset(url, root: root, values: attributes), asset.isDirectory {
                        indexed[directory] = asset
                    } else {
                        return ScanResult(assets: [], error: "局部目录身份已经改变。")
                    }
                }
                let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(ScanRules.keys),
                                                                          options: [.skipsHiddenFiles])
                let previous = groups[directory] ?? []
                var seen = Set<String>()
                for child in children {
                    if Paths.relative(child, to: excluding) != nil { continue }
                    let values = try child.resourceValues(forKeys: ScanRules.keys)
                    guard let asset = ScanRules.asset(child, root: root, values: values) else { continue }
                    seen.insert(asset.path)
                    if indexed[asset.path]?.isDirectory == true, !asset.isDirectory {
                        removeSubtree(asset.path, from: &indexed)
                    }
                    if asset.isDirectory, indexed[asset.path] != asset {
                        removeSubtree(asset.path, from: &indexed)
                        let subtree = scanFolder(child, excluding: excluding)
                        if let error = subtree.error { return ScanResult(assets: [], error: error) }
                        for var descendant in subtree.assets {
                            descendant = Asset(path: asset.path + "/" + descendant.path, size: descendant.size,
                                               modified: descendant.modified, directory: descendant.directory)
                            indexed[descendant.path] = descendant
                        }
                    }
                    indexed[asset.path] = asset
                }
                for old in previous where !seen.contains(old.path) {
                    if old.isDirectory { removeSubtree(old.path, from: &indexed) }
                    else { indexed.removeValue(forKey: old.path) }
                }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                var information = stat()
                let status = url.withUnsafeFileSystemRepresentation { pointer in
                    pointer.map { lstat($0, &information) } ?? -1
                }
                guard !directory.isEmpty, status == -1, errno == ENOENT else {
                    return ScanResult(assets: [], error: error.localizedDescription)
                }
                removeSubtree(directory, from: &indexed)
            } catch {
                return ScanResult(assets: [], error: error.localizedDescription)
            }
        }
        return ScanResult(assets: ScanRules.sorted(Array(indexed.values)), error: nil)
    }

    private static func removeSubtree(_ path: String, from index: inout [String: Asset]) {
        index = index.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
    }
}
