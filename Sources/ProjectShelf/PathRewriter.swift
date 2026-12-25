import Foundation

struct PathMove {
    let source: URL
    let destination: URL
}

enum PathRewriter {
    /// Canonicalize ancestors while keeping a moved symlink's own identity.
    static func canonicalEntry(_ url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).standardizedFileURL
    }

    static func rewrite(_ path: URL, from source: URL, to destination: URL) -> URL? {
        guard let suffix = Paths.relative(path, to: source) else { return nil }
        return suffix.isEmpty ? destination : destination.appendingPathComponent(suffix)
    }

    static func rewrite(_ path: String, from source: String, to destination: String) -> String? {
        if path == source { return destination }
        guard path.hasPrefix(source + "/") else { return nil }
        let suffix = path.dropFirst(source.count + 1)
        return destination.isEmpty ? String(suffix) : destination + "/" + suffix
    }
}
