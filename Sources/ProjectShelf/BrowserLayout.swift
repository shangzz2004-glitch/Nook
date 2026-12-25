import Foundation

enum SettingsTab: Int {
    case appearance = 0, linkedFolders = 1, workflow = 2, tagsAndCache = 3
}

struct BrowserLayout {
    let width: CGFloat
    let compact: Bool
    var hasSidebar: Bool { !compact && width >= 740 }
    var contentWidth: CGFloat { width - (hasSidebar ? 181 : 0) }
    var narrow: Bool { contentWidth < 400 }
    var full: Bool { contentWidth >= 560 }
    var padding: CGFloat { narrow ? 10 : 16 }

    func columns(tileWidth: CGFloat, spacing: CGFloat = 9) -> Int {
        max(1, Int(floor((max(0, contentWidth - 2 * padding - 4) + spacing) / (tileWidth + spacing))))
    }

    static func nextIndex(_ index: Int?, count: Int, columns: Int, horizontal: Int = 0, vertical: Int = 0) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return horizontal < 0 || vertical < 0 ? count - 1 : 0 }
        if horizontal != 0 { return min(count - 1, max(0, index + horizontal)) }
        let row = index / columns + vertical
        guard row >= 0, row <= (count - 1) / columns else { return index }
        return min(count - 1, row * columns + index % columns)
    }
}
