import Foundation

@main struct BrowserChecks {
    static func main() throws {
        let tags = [UUID(), UUID(), UUID()]
        let files = [
            Asset(path: "A", size: 0, modified: .distantPast, directory: true),
            Asset(path: "A/1.mov", size: 10, modified: .distantPast),
            Asset(path: "A/2.mov", size: 20, modified: .distantPast),
            Asset(path: "AB/3.mov", size: 30, modified: .distantPast)
        ]
        var snapshot = BrowserSnapshot()
        snapshot.index(files)
        assert(snapshot.assetsByPath["A/1.mov"] == files[1])
        var filters = AssetFilters()
        filters.starredOnly = true
        filters.tagIDs = [tags[0], tags[1]]
        filters.orientation = .portrait
        let annotations = [
            files[1].path: AssetAnnotation(starred: true, tagIDs: [tags[0]]),
            files[2].path: AssetAnnotation(starred: true, tagIDs: [tags[1]]),
            files[3].path: AssetAnnotation(starred: true, tagIDs: [tags[2]])
        ]
        let media = Dictionary(uniqueKeysWithValues: files.dropFirst().map { asset in
            (asset.path, MediaRecord(fingerprint: FileFingerprint(asset), width: 1080, height: 1920,
                                     durationSeconds: 5, status: .ready, extractorVersion: 1))
        })
        let engine = BrowserEngine(folder: "A", allFiles: false, query: "mov", type: "视频", sort: "名称",
                                   descending: false, filters: filters, annotations: annotations, media: media, recent: nil)
        snapshot.publish(engine.compute(files))
        assert(snapshot.visible == [files[1], files[2]] && snapshot.visibleIndexByPath["A/2.mov"] == 1)
        let recent = BrowserEngine(folder: "unused", allFiles: true, query: "", type: "视频", sort: "大小",
                                   descending: false, filters: filters, annotations: annotations, media: media,
                                   recent: [files[1].path: .distantPast, files[2].path: .distantFuture, files[3].path: Date()])
        assert(recent.compute(files) == [files[2], files[1]])
        for columns in 2...5 {
            assert(BrowserLayout.nextIndex(columns - 1, count: columns * 2 - 1, columns: columns, vertical: 1) == columns * 2 - 2)
            assert(BrowserLayout.nextIndex(0, count: columns * 2, columns: columns, vertical: -1) == 0)
            assert(BrowserLayout.nextIndex(nil, count: columns * 2, columns: columns, vertical: -1) == columns * 2 - 1)
        }
        assert(BrowserLayout(width: 320, compact: false).narrow && !BrowserLayout(width: 340, compact: true).hasSidebar)
        assert(BrowserLayout(width: 820, compact: false).hasSidebar)
        print("PASS: browser scope, tag OR and media AND, recent order, visible index and 2–5 column navigation")
    }
}
