import Foundation

struct ThumbnailEntry: Codable {
    var objectID: UUID
    var fingerprint: FileFingerprint
    var byteCount: Int64
    var lastAccess: Date
    var pixelWidth: Int
    var pixelHeight: Int
    var rendererVersion: Int
}

struct ThumbnailManifest: Codable {
    var schemaVersion = 1
    var entries: [String: ThumbnailEntry] = [:]
}

struct CacheSettings: Codable, Equatable {
    var diskLimitBytes: Int64 = 2_147_483_648
    var prewarmEnabled = false
    static let choices: [Int64] = [536_870_912, 1_073_741_824, 2_147_483_648, 5_368_709_120]
}

struct ThumbnailKey: Hashable {
    let project: UUID?
    let path: String
    let fingerprint: FileFingerprint?
    var partition: String { project?.uuidString ?? "external" }
}
