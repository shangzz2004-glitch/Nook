import Foundation

struct Asset: Codable, Identifiable, Hashable {
    var id: String { path }
    let path: String
    let size: Int64
    let modified: Date
    var directory: Bool? = nil
    var isDirectory: Bool { directory == true }
    var name: String { (path as NSString).lastPathComponent }
    var kind: String {
        if isDirectory { return "文件夹" }
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "webp", "gif", "tiff", "tif", "bmp", "svg", "psd", "raw", "cr2", "arw": return "图片"
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "mxf": return "视频"
        case "wav", "mp3", "aiff", "aif", "m4a", "aac", "flac", "ogg": return "音频"
        default: return "其他"
        }
    }
    var symbol: String {
        switch kind { case "文件夹": return "folder.fill"; case "图片": return "photo"; case "视频": return "film"; case "音频": return "waveform"; default: return "doc" }
    }
}

struct Project: Codable, Identifiable {
    var id = UUID()
    var name: String
    var originalPath: String
    var volumeID: String?
    var relativePath: String
    var bookmark: Data?
    var added = Date()
}

enum Paths {
    static func relative(_ child: URL, to root: URL) -> String? {
        let a = child.standardizedFileURL.pathComponents
        let b = root.standardizedFileURL.pathComponents
        guard a.starts(with: b) else { return nil }
        return a.dropFirst(b.count).joined(separator: "/")
    }
    static func root(for project: Project, volumes: [(url: URL, id: String)]) -> URL? {
        if let id = project.volumeID {
            guard let volume = volumes.first(where: { $0.id == id }) else { return nil }
            return project.relativePath.isEmpty ? volume.url : volume.url.appendingPathComponent(project.relativePath)
        }
        return URL(fileURLWithPath: project.originalPath)
    }
}

struct ScanResult {
    var assets: [Asset]
    var error: String?
    var isCompleteFullScan = false
}

enum ScanRules {
    static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]

    static func asset(_ url: URL, root: URL, values: URLResourceValues) -> Asset? {
        guard values.isSymbolicLink != true, values.isPackage != true,
              values.isRegularFile == true || values.isDirectory == true,
              let relative = Paths.relative(url, to: root), !relative.isEmpty else { return nil }
        return Asset(path: relative, size: values.isDirectory == true ? 0 : Int64(values.fileSize ?? 0),
                     modified: values.contentModificationDate ?? .distantPast, directory: values.isDirectory)
    }

    static func sorted(_ assets: [Asset]) -> [Asset] {
        assets.sorted {
            let comparison = $0.path.localizedStandardCompare($1.path)
            return comparison == .orderedSame ? $0.path < $1.path : comparison == .orderedAscending
        }
    }
}

func scanFolder(_ root: URL, excluding excluded: URL? = nil) -> ScanResult {
    if let excluded, Paths.relative(root, to: excluded) != nil {
        return ScanResult(assets: [], error: "不能扫描 Nook 数据目录。")
    }
    guard let identity = try? FileIdentity.read(root) else {
        return ScanResult(assets: [], error: "无法确认项目目录。")
    }
    let keys = ScanRules.keys
    var issue: String?
    guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, error in
        issue = error.localizedDescription
        return true
    }) else { return ScanResult(assets: [], error: "无法读取文件夹，请检查硬盘或访问权限。") }
    var assets: [Asset] = []
    for case let url as URL in iterator {
        if Task.isCancelled { return ScanResult(assets: [], error: "扫描已取消。") }
        if let excluded, Paths.relative(url, to: excluded) != nil {
            iterator.skipDescendants()
            continue
        }
        do {
            let values = try url.resourceValues(forKeys: keys)
            if let asset = ScanRules.asset(url, root: root, values: values) { assets.append(asset) }
            else if values.isDirectory == true { iterator.skipDescendants() }
        } catch { issue = error.localizedDescription }
    }
    guard (try? FileIdentity.read(root)) == identity else {
        return ScanResult(assets: [], error: "扫描期间项目目录已改变。")
    }
    return ScanResult(assets: ScanRules.sorted(assets), error: issue, isCompleteFullScan: issue == nil)
}

struct DisplaySettings: Codable {
    var mode = "缩略图"
    var size = "中"
    var sort = "名称"
    var descending = false
    var previews = true
    enum CodingKeys: String, CodingKey { case mode, size, sort, descending, previews }
    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mode = try values.decodeIfPresent(String.self, forKey: .mode) ?? "缩略图"
        size = try values.decodeIfPresent(String.self, forKey: .size) ?? "中"
        sort = try values.decodeIfPresent(String.self, forKey: .sort) ?? "名称"
        descending = try values.decodeIfPresent(Bool.self, forKey: .descending) ?? false
        previews = try values.decodeIfPresent(Bool.self, forKey: .previews) ?? true
    }
}

func sortedAssets(_ assets: [Asset], by key: String, descending: Bool) -> [Asset] {
    assets.sorted { a, b in
        let order: ComparisonResult
        switch key {
        case "修改时间": order = a.modified.compare(b.modified)
        case "大小": order = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
        case "类型": order = ((a.path as NSString).pathExtension).localizedStandardCompare((b.path as NSString).pathExtension)
        default: order = a.name.localizedStandardCompare(b.name)
        }
        let stable = order == .orderedSame ? a.path.localizedStandardCompare(b.path) : order
        return descending ? stable == .orderedDescending : stable == .orderedAscending
    }
}

func browseAssets(_ assets: [Asset], folder: String, allFiles: Bool, query: String, filter: String, sort: String, descending: Bool) -> [Asset] {
    let prefix = folder.isEmpty ? "" : folder + "/"
    let matches = assets.filter { asset in
        if allFiles && asset.isDirectory { return false }
        if !allFiles {
            if query.isEmpty {
                guard (asset.path as NSString).deletingLastPathComponent == folder else { return false }
            } else {
                guard asset.path.hasPrefix(prefix) else { return false }
            }
        }
        return (asset.isDirectory || filter == "全部" || asset.kind == filter)
            && (query.isEmpty || asset.path.localizedStandardContains(query))
    }
    let sorted = sortedAssets(matches, by: sort, descending: descending)
    return sorted.filter(\.isDirectory) + sorted.filter { !$0.isDirectory }
}


struct BrowseState: Codable {
    var activity: ActivityFilter? = nil
    var folder = ""
    var query = ""
    var filter = "全部"
    var allFiles = false
    var display = DisplaySettings()
    var scrollAnchors: [String: String] = [:]
    var scrollOffsets: [String: Double]? = nil
    var assetFilters: AssetFilters? = nil

    init() {}

    enum CodingKeys: String, CodingKey {
        case activity, folder, query, filter, allFiles, display, scrollAnchors, scrollOffsets, assetFilters
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        activity = try values.decodeIfPresent(String.self, forKey: .activity).flatMap(ActivityFilter.init(rawValue:))
        folder = try values.decodeIfPresent(String.self, forKey: .folder) ?? ""
        query = try values.decodeIfPresent(String.self, forKey: .query) ?? ""
        filter = try values.decodeIfPresent(String.self, forKey: .filter) ?? "全部"
        allFiles = try values.decodeIfPresent(Bool.self, forKey: .allFiles) ?? false
        display = try values.decodeIfPresent(DisplaySettings.self, forKey: .display) ?? DisplaySettings()
        scrollAnchors = try values.decodeIfPresent([String: String].self, forKey: .scrollAnchors) ?? [:]
        scrollOffsets = try values.decodeIfPresent([String: Double].self, forKey: .scrollOffsets)
        assetFilters = try values.decodeIfPresent(AssetFilters.self, forKey: .assetFilters)
    }
}
struct FolderFavorite: Codable, Identifiable {
    var id = UUID()
    var projectID: UUID
    var path: String
}
