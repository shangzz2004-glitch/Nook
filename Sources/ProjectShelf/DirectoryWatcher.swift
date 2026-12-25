import Foundation
import CoreServices

/// One recursive stream for the selected project; coalescing is handled by Store.
@MainActor final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private let ignored: URL
    private let onChange: ([DirectoryChange]) -> Void
    var isActive: Bool { stream != nil }
    init(root: URL, ignoring: URL, onChange: @escaping ([DirectoryChange]) -> Void) {
        self.ignored = ignoring.standardizedFileURL
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            MainActor.assumeIsolated {
                let changes = (0..<count).compactMap { index -> DirectoryChange? in
                    let path = String(cString: names[index])
                    let flag = flags[index]
                    if flag & IncrementalScanner.unreliableFlags == 0,
                       Paths.relative(URL(fileURLWithPath: path), to: watcher.ignored) != nil { return nil }
                    return DirectoryChange(path: path, flags: flag, eventID: ids[index])
                }
                if !changes.isEmpty { watcher.onChange(changes) }
            }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35,
                                    FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
            if !FSEventStreamStart(stream) { FSEventStreamInvalidate(stream); FSEventStreamRelease(stream); self.stream = nil }
        }
    }
    func stop() {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        stream = nil
    }
    deinit {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
    }
}
