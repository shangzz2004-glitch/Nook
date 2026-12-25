import Foundation

enum TagColor: String, Codable, CaseIterable {
    case sage, sand, rose, blue, lavender, graphite, peach
}

struct TagDefinition: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var color: TagColor
    var order: Int
}

struct TagCatalog: Codable, Equatable {
    var schemaVersion = 1
    var tags: [TagDefinition]

    static let presets = TagCatalog(tags: [
        ("空镜", TagColor.sage), ("口播", .sand), ("BGM", .blue), ("音效", .lavender),
        ("封面", .rose), ("定稿", .graphite), ("待处理", .peach)
    ].enumerated().map { index, item in
        TagDefinition(id: UUID(uuid: (0xc7, 0x21, 0xf4, 0x39, 0x11, 0x5f, 0x45, 0xa5, 0xa2, 0x59, 0xa0, 0x39, 0xf3, 0x3e, 0xdd, UInt8(index + 1))),
                      name: item.0, color: item.1, order: index)
    })
}

struct AssetAnnotation: Codable, Equatable {
    var starred = false
    var tagIDs: Set<UUID> = []
    var isEmpty: Bool { !starred && tagIDs.isEmpty }
}

struct ProjectAnnotations: Codable {
    var schemaVersion = 1
    var projectID: UUID
    var entries: [String: AssetAnnotation]
}

struct AssetFilters: Codable, Equatable {
    var starredOnly = false
    var tagIDs: Set<UUID> = []
    var orientation: MediaOrientation?
    var resolution: ResolutionTier?
    var duration: DurationTier?

    init() {}

    enum CodingKeys: String, CodingKey { case starredOnly, tagIDs, orientation, resolution, duration }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        starredOnly = try container.decodeIfPresent(Bool.self, forKey: .starredOnly) ?? false
        tagIDs = try container.decodeIfPresent(Set<UUID>.self, forKey: .tagIDs) ?? []
        orientation = try container.decodeIfPresent(String.self, forKey: .orientation).flatMap(MediaOrientation.init(rawValue:))
        resolution = try container.decodeIfPresent(String.self, forKey: .resolution).flatMap(ResolutionTier.init(rawValue:))
        duration = try container.decodeIfPresent(String.self, forKey: .duration).flatMap(DurationTier.init(rawValue:))
    }

    var hasMedia: Bool { orientation != nil || resolution != nil || duration != nil }
    var count: Int {
        [starredOnly, !tagIDs.isEmpty, orientation != nil, resolution != nil, duration != nil]
            .filter { $0 }.count
    }
}

enum MarkState { case absent, mixed, present }
