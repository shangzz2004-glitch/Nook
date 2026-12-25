import Foundation

enum Palette: String, Codable, CaseIterable {
    case sage, sand, graphite, rose
    var name: String {
        switch self { case .sage: return "鼠尾草"; case .sand: return "暖沙"; case .graphite: return "石墨"; case .rose: return "雾玫" }
    }
    var accent: UInt32 {
        switch self { case .sage: return 0x355B4B; case .sand: return 0x775B36; case .graphite: return 0x3D485D; case .rose: return 0x815463 }
    }
    var canvas: UInt32 {
        switch self { case .sage: return 0xF6F4EF; case .sand: return 0xF8F3EA; case .graphite: return 0xF1F3F6; case .rose: return 0xF8F1F2 }
    }
    var sidebar: UInt32 {
        switch self { case .sage: return 0xEFEEE7; case .sand: return 0xF0E9DD; case .graphite: return 0xE7EAF0; case .rose: return 0xEFE5E8 }
    }
}
enum InterfaceMaterial: String, Codable, CaseIterable {
    case linen, liquidGlass
    var name: String { self == .linen ? "柔和纯色" : "液态玻璃" }
}
struct AppearanceOptions: Codable, Equatable {
    var palette: Palette = .sage
    var material: InterfaceMaterial = .linen
}
