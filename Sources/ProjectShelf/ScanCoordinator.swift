import Foundation

actor ScanCoordinator {
    func run(root: URL, excluding: URL, previous: [Asset], events: [DirectoryChange]?) -> ScanResult {
        if Task.isCancelled { return ScanResult(assets: [], error: "扫描已取消。") }
        if let events, let directories = IncrementalScanner.directories(for: events, root: root, excluding: excluding, assets: previous) {
            let result = IncrementalScanner.scan(directories, root: root, excluding: excluding, assets: previous)
            if result.error == nil || Task.isCancelled { return result }
        }
        return scanFolder(root, excluding: excluding)
    }
}
