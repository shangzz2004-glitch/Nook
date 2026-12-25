import Foundation

enum Availability: Equatable {
    case checking, online(URL), offline, inaccessible

    var url: URL? {
        if case .online(let url) = self { return url }
        return nil
    }
    var title: String {
        switch self {
        case .checking: return "正在检查"
        case .online: return "已连接"
        case .offline: return "离线"
        case .inaccessible: return "无法访问"
        }
    }
}

struct ConnectionSnapshot: Equatable {
    var projects: [UUID: Availability] = [:]
    var references: [UUID: Availability] = [:]
}

struct ConnectionResolver {
    let volumes: [(url: URL, id: String)]
    let excluded: URL

    static func mountedVolumes() -> [(url: URL, id: String)] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey], options: []) ?? []).compactMap { url in
            guard let id = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return nil }
            return (url, id)
        }
    }

    func project(_ project: Project) -> Availability {
        let sources = [bookmarkURL(project.bookmark), Paths.root(for: project, volumes: volumes)]
        for source in sources.compactMap({ $0 }) {
            let url = checked(source, expectedVolume: project.volumeID, needsDirectory: true)
            if let url, Paths.relative(url, to: excluded) == nil { return .online(url) }
        }
        if let volume = project.volumeID, !volumes.contains(where: { $0.id == volume }) { return .offline }
        return .inaccessible
    }

    func reference(_ reference: FileReference, projects: [UUID: Availability]) -> Availability {
        var candidates: [URL?] = []
        if let projectID = reference.projectID, let state = projects[projectID],
           let path = reference.projectPath {
            guard let root = state.url else { return state }
            let canonicalRoot = root.resolvingSymlinksInPath()
            if let candidate = checked(root.appendingPathComponent(path), expectedVolume: reference.volumeID),
               Paths.relative(candidate, to: canonicalRoot) != nil { return .online(candidate) }
            return .inaccessible
        }
        candidates.append(bookmarkURL(reference.bookmark))
        if let volumeID = reference.volumeID, let relative = reference.volumePath {
            candidates.append(volumes.first(where: { $0.id == volumeID })?.url.appendingPathComponent(relative))
        } else if reference.volumeID == nil {
            candidates.append(URL(fileURLWithPath: reference.originalPath))
        }
        for candidate in candidates.compactMap({ $0 }) {
            if let url = checked(candidate, expectedVolume: reference.volumeID) { return .online(url) }
        }
        return .offline
    }

    func snapshot(projects: [Project], references: [FileReference]) -> ConnectionSnapshot {
        var snapshot = ConnectionSnapshot()
        for project in projects where !Task.isCancelled { snapshot.projects[project.id] = self.project(project) }
        for reference in references where !Task.isCancelled {
            snapshot.references[reference.id] = self.reference(reference, projects: snapshot.projects)
        }
        return snapshot
    }

    private func bookmarkURL(_ bookmark: Data?) -> URL? {
        guard let bookmark else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                        relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private func checked(_ candidate: URL, expectedVolume: String?, needsDirectory: Bool = false) -> URL? {
        let scoped = candidate.startAccessingSecurityScopedResource()
        defer { if scoped { candidate.stopAccessingSecurityScopedResource() } }
        let comparison = candidate.resolvingSymlinksInPath().standardizedFileURL
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: comparison.path, isDirectory: &directory),
              !needsDirectory || directory.boolValue,
              FileManager.default.isReadableFile(atPath: comparison.path) else { return nil }
        if let expectedVolume,
           (try? comparison.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) != expectedVolume { return nil }
        // Retain the original security-scoped URL when it names the canonical path.
        return comparison.path == candidate.path ? candidate : comparison
    }
}
