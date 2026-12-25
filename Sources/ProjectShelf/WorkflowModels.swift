import Foundation

enum HotkeyChoice: String, Codable, CaseIterable {
    case controlOptionN, optionSpace, commandShiftSpace, disabled
    var name: String {
        switch self { case .controlOptionN: return "⌃⌥N"; case .optionSpace: return "⌥空格"; case .commandShiftSpace: return "⌘⇧空格"; case .disabled: return "关闭" }
    }
}
struct BehaviorSettings: Codable, Equatable {
    var shortcut = HotkeyChoice.controlOptionN
    var nearCursor = true
}
enum ActivityFilter: String, Codable, CaseIterable {
    case all = "目录浏览", added = "最近新增", used = "最近使用"
}
struct FileReference: Codable, Identifiable, Hashable {
    var id = UUID()
    var originalPath: String
    var bookmark: Data?
    var projectID: UUID?
    var projectPath: String?
    var volumeID: String?
    var volumePath: String?
    var name: String { (originalPath as NSString).lastPathComponent }
}
struct ActivityIndex: Codable {
    var observed: [String: Set<String>] = [:]
    var added: [String: [String: Date]] = [:]
    var used: [String: [String: Date]] = [:]
    mutating func update(project: UUID, paths: Set<String>, baseline: Set<String>?, now: Date = Date()) {
        let key = project.uuidString
        if let previous = observed[key] ?? baseline {
            for path in paths.subtracting(previous) { added[key, default: [:]][path] = now }
        }
        observed[key] = paths
        // Keep removal history for offline recovery, but only show paths from the live/cache index.
        if let entries = added[key], entries.count > 10000 { added[key] = entries.filter { paths.contains($0.key) } }
        if let entries = used[key], entries.count > 10000 { used[key] = entries.filter { paths.contains($0.key) } }
    }
}
