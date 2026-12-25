import Foundation

enum MediaStatus: String, Codable { case ready, partial, unsupported, failed }
enum MediaOrientation: String, Codable, CaseIterable {
    case landscape, portrait, square
    var title: String {
        switch self {
        case .landscape: return "横屏"
        case .portrait: return "竖屏"
        case .square: return "方形"
        }
    }
}

enum ResolutionTier: String, Codable, CaseIterable {
    case uhd4K, fullHD, hdOrLower
    var title: String {
        switch self {
        case .uhd4K: return "4K+"
        case .fullHD: return "1080p"
        case .hdOrLower: return "低于1080p"
        }
    }
}

enum DurationTier: String, Codable, CaseIterable {
    case short, medium, long
    var title: String {
        switch self {
        case .short: return "<15秒"
        case .medium: return "15–60秒"
        case .long: return ">60秒"
        }
    }
}

struct FileFingerprint: Codable, Hashable {
    var size: Int64
    var modified: Date

    init(size: Int64, modified: Date) {
        self.size = size
        self.modified = modified
    }

    init(_ asset: Asset) { self.init(size: asset.size, modified: asset.modified) }
    static func read(_ url: URL) throws -> Self {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, let date = values.contentModificationDate else {
            throw CocoaError(.fileReadUnknown)
        }
        return Self(size: Int64(size), modified: date)
    }
}

struct MediaRecord: Codable, Equatable {
    var fingerprint: FileFingerprint
    var width: Int?
    var height: Int?
    var durationSeconds: Double?
    var status: MediaStatus
    var extractorVersion: Int
    var retryAfter: Date?

    var orientation: MediaOrientation? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        if width == height { return .square }
        return width > height ? .landscape : .portrait
    }
    var resolution: ResolutionTier? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        let long = max(width, height), short = min(width, height)
        if long >= 3840 && short >= 2160 { return .uhd4K }
        if long >= 1920 && short >= 1080 { return .fullHD }
        return .hdOrLower
    }
    var duration: DurationTier? {
        guard let seconds = durationSeconds, seconds.isFinite, seconds >= 0 else { return nil }
        if seconds < 15 { return .short }
        return seconds <= 60 ? .medium : .long
    }
}

struct ProjectMediaIndex: Codable {
    var schemaVersion = 1
    var projectID: UUID
    var entries: [String: MediaRecord]
}
