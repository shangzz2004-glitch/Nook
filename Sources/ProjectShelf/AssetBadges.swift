import SwiftUI

extension TagColor {
    var tint: Color {
        switch self {
        case .sage: return Color(hex: 0x809775)
        case .sand: return Color(hex: 0xbc9a5e)
        case .rose: return Color(hex: 0xc78291)
        case .blue: return Color(hex: 0x7599b5)
        case .lavender: return Color(hex: 0x9b8ebd)
        case .graphite: return Color(hex: 0x757b80)
        case .peach: return Color(hex: 0xcf916e)
        }
    }

    var title: String {
        switch self {
        case .sage: return "鼠尾草"
        case .sand: return "暖沙"
        case .rose: return "雾玫"
        case .blue: return "雾蓝"
        case .lavender: return "淡紫"
        case .graphite: return "石墨"
        case .peach: return "浅桃"
        }
    }
}

struct AssetBadges: View {
    let annotation: AssetAnnotation
    let tags: [TagDefinition]
    var limit = 2

    var body: some View {
        HStack(spacing: 3) {
            if annotation.starred { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(ShelfTheme.accent).accessibilityLabel("已星标") }
            ForEach(tags.prefix(limit)) { tag in
                Circle().fill(tag.color.tint).frame(width: 6, height: 6).help(tag.name).accessibilityLabel(tag.name)
            }
        }
    }
}

struct TagActions: View {
    @ObservedObject var store: Store
    let files: [Asset]

    var body: some View {
        ForEach(store.tagCatalog.tags) { tag in
            let state = store.markState(files) { $0.tagIDs.contains(tag.id) }
            Button {
                store.toggleTag(tag.id, on: files)
            } label: {
                Label(tag.name, systemImage: state == .present ? "checkmark.circle.fill" : state == .mixed ? "minus.circle.fill" : "circle")
            }.disabled(files.isEmpty)
        }
        Divider()
        Button("清除标签") { store.clearTags(files) }.disabled(files.isEmpty)
        Button("新建或管理标签…") { store.showSettings(tab: .tagsAndCache) }
    }
}

extension MediaRecord {
    var displayDuration: String? {
        guard let seconds = durationSeconds, seconds >= 0, seconds.isFinite, seconds < Double(Int.max) else { return nil }
        let value = Int(seconds)
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }
    var displayDimensions: String? {
        guard let width, let height else { return nil }
        return "\(width) × \(height)"
    }
}
