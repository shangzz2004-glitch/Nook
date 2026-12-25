import Foundation

struct BrowserSnapshot {
    var assetsByPath: [String: Asset] = [:]
    var childrenByFolder: [String: [Asset]] = [:]
    var visible: [Asset] = []
    var visibleIndexByPath: [String: Int] = [:]
    var revision: UInt64 = 0

    mutating func index(_ assets: [Asset]) {
        assetsByPath = Dictionary(assets.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        childrenByFolder = Dictionary(grouping: assets) { ($0.path as NSString).deletingLastPathComponent }
    }

    mutating func publish(_ assets: [Asset]) {
        visible = assets
        visibleIndexByPath = Dictionary(assets.enumerated().map { ($0.element.path, $0.offset) },
                                        uniquingKeysWith: { first, _ in first })
    }
}

struct BrowserEngine {
    let folder: String
    let allFiles: Bool
    let query: String
    let type: String
    let sort: String
    let descending: Bool
    let filters: AssetFilters
    let annotations: [String: AssetAnnotation]
    let media: [String: MediaRecord]
    let recent: [String: Date]?

    func compute(_ candidates: [Asset]) -> [Asset] {
        let prefix = folder.isEmpty ? "" : folder + "/"
        let matches = candidates.filter { asset in
            if !allFiles && !query.isEmpty && !asset.path.hasPrefix(prefix) { return false }
            if !query.isEmpty && !asset.path.localizedStandardContains(query) { return false }
            if asset.isDirectory { return !allFiles && filters.count == 0 }
            if type != "全部" && asset.kind != type { return false }
            if let recent, recent[asset.path] == nil { return false }
            let annotation = annotations[asset.path]
            if filters.starredOnly && annotation?.starred != true { return false }
            if !filters.tagIDs.isEmpty && (annotation?.tagIDs.isDisjoint(with: filters.tagIDs) ?? true) { return false }
            if filters.hasMedia {
                guard let record = media[asset.path], record.fingerprint == FileFingerprint(asset) else { return false }
                if let orientation = filters.orientation, record.orientation != orientation { return false }
                if let resolution = filters.resolution, record.resolution != resolution { return false }
                if let duration = filters.duration, record.duration != duration { return false }
            }
            return true
        }
        if let recent {
            return matches.sorted { a, b in
                let first = recent[a.path] ?? .distantPast, second = recent[b.path] ?? .distantPast
                return first == second ? a.path < b.path : first > second
            }
        }
        let sorted = sortedAssets(matches, by: sort, descending: descending)
        return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
    }
}

struct BrowseLocationKey: Encodable {
    let activity: ActivityFilter
    let allFiles: Bool
    let folder: String
    let query: String
    let type: String
    let starred: Bool
    let tags: [String]
    let orientation: MediaOrientation?
    let resolution: ResolutionTier?
    let duration: DurationTier?
    let mode: String?

    var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self).base64EncodedString()) ?? ""
    }
}
