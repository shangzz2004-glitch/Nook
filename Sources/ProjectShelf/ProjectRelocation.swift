import AppKit
import Foundation

struct RelocationMatch {
    let oldCount: Int
    let newCount: Int
    let matchingCount: Int
    let coverage: Double
    let jaccard: Double
    let equalSizes: Double?

    init(old: [Asset], new: [Asset]) {
        let oldFiles = Dictionary(old.filter { !$0.isDirectory }.map { ($0.path, $0.size) }, uniquingKeysWith: { first, _ in first })
        let newFiles = Dictionary(new.filter { !$0.isDirectory }.map { ($0.path, $0.size) }, uniquingKeysWith: { first, _ in first })
        let overlap = Set(oldFiles.keys).intersection(newFiles.keys)
        oldCount = oldFiles.count
        newCount = newFiles.count
        matchingCount = overlap.count
        coverage = oldFiles.isEmpty ? 0 : Double(overlap.count) / Double(oldFiles.count)
        let union = oldFiles.count + newFiles.count - overlap.count
        jaccard = union == 0 ? 0 : Double(overlap.count) / Double(union)
        equalSizes = overlap.isEmpty ? nil : Double(overlap.filter { oldFiles[$0] == newFiles[$0] }.count) / Double(overlap.count)
    }

    var strongWarning: Bool { oldCount > 0 && (newCount == 0 || matchingCount == 0) }
    var requiresConfirmation: Bool {
        if oldCount == 0 || strongWarning || (equalSizes ?? 1) < 0.5 { return true }
        return oldCount < 10 ? coverage < 1 : coverage < 0.6 || jaccard < 0.35
    }
}

struct RelocationCandidate {
    let root: URL
    let identity: FileIdentity
    let project: Project
    let assets: [Asset]
    let match: RelocationMatch

    static func check(_ root: URL, for project: Project, others: [Project], excluded: URL, previous: [Asset]) throws -> Self {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        guard Paths.relative(root, to: excluded) == nil else { throw FileMoves.failure("不能选择 Nook 数据目录。") }
        let attributes = try root.resourceValues(forKeys: [.isDirectoryKey, .volumeUUIDStringKey, .volumeURLKey])
        guard attributes.isDirectory == true, FileManager.default.isReadableFile(atPath: root.path) else {
            throw FileMoves.failure("新文件夹不存在或无法读取。")
        }
        let identity = try FileIdentity.read(root)
        let volume = attributes.volumeUUIDString
        let relative = attributes.volume.flatMap { Paths.relative(root, to: $0.resolvingSymlinksInPath()) } ?? ""
        let resolver = ConnectionResolver(volumes: ConnectionResolver.mountedVolumes(), excluded: excluded)
        for other in others where other.id != project.id {
            let location = resolver.project(other).url ?? URL(fileURLWithPath: other.originalPath)
            if (try? FileIdentity.read(location)) == identity
                || (volume != nil && other.volumeID == volume && other.relativePath == relative)
                || location.resolvingSymlinksInPath().standardizedFileURL.path == root.path {
                throw FileMoves.failure("此文件夹已关联到“\(other.name)”。")
            }
        }
        let index = scanFolder(root, excluding: excluded)
        if let error = index.error { throw FileMoves.failure(error) }
        guard try FileIdentity.read(root) == identity else { throw FileMoves.failure("检查期间文件夹身份发生了变化。") }
        var updated = project
        updated.originalPath = root.path
        updated.volumeID = volume
        updated.relativePath = relative
        updated.bookmark = try? root.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        return .init(root: root, identity: identity, project: updated, assets: index.assets,
                     match: RelocationMatch(old: previous, new: index.assets))
    }

    func repair(_ references: [FileReference]) -> [FileReference] {
        let available = Set(assets.map(\.path))
        return references.map { reference in
            guard reference.projectID == project.id, let path = reference.projectPath else { return reference }
            var updated = reference
            let url = root.appendingPathComponent(path)
            updated.originalPath = url.path
            updated.volumeID = project.volumeID
            updated.volumePath = [project.relativePath, path].filter { !$0.isEmpty }.joined(separator: "/")
            updated.bookmark = available.contains(path)
                ? try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                : nil
            return updated
        }
    }
}

extension Store {
    func relocateProject(_ project: Project) {
        guard !moving, !isShutDown else { return }
        let picker = NSOpenPanel()
        picker.title = "重新定位“\(project.name)”"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        guard picker.runModal() == .OK, let root = picker.url else { return }
        relocateProject(project, to: root) { match in
            let dialog = NSAlert()
            dialog.messageText = match.strongWarning ? "两个文件夹几乎没有相同素材" : "确认新的项目文件夹"
            dialog.informativeText = """
                原目录：\(project.originalPath)
                新目录：\(root.path)
                原素材 \(match.oldCount) 项，新素材 \(match.newCount) 项，匹配 \(match.matchingCount) 项。
                旧索引覆盖率 \(match.coverage.formatted(.percent.precision(.fractionLength(0))))，Jaccard 相似度 \(match.jaccard.formatted(.percent.precision(.fractionLength(0))))。
                \((match.equalSizes ?? 1) < 0.5 ? "重叠素材的文件大小差异较大。\n" : "")只更新关联，素材仍留在原位置。
                """
            dialog.addButton(withTitle: "取消")
            dialog.addButton(withTitle: "重新定位")
            return dialog.runModal() == .alertSecondButtonReturn
        }
    }

    func relocateProject(_ project: Project, to root: URL, confirm: @escaping (RelocationMatch) -> Bool) {
        guard !moving, !isShutDown, projects.contains(where: { $0.id == project.id }) else { return }
        moving = true
        let others = projects, prior = selected == project.id ? assets : nil, excluded = dataDirectory
        let persistence = persistence, currentBasket = basket
        Task {
            defer {
                moving = false
                finishRelocation(project.id)
            }
            do {
                let candidate = try await Task.detached(priority: .userInitiated) {
                    let existing = prior ?? persistence.read([Asset].self, from: "\(project.id).json", userData: false) ?? []
                    return try RelocationCandidate.check(root, for: project, others: others, excluded: excluded, previous: existing)
                }.value
                guard !isShutDown, !candidate.match.requiresConfirmation || confirm(candidate.match) else { return }
                let references = await Task.detached(priority: .utility) { candidate.repair(currentBasket) }.value
                guard try FileIdentity.read(candidate.root) == candidate.identity else { throw FileMoves.failure("重新定位前文件夹身份发生了变化。") }
                guard basket == currentBasket, let index = projects.firstIndex(where: { $0.id == project.id }) else {
                    throw FileMoves.failure("暂存篮或项目列表已变化，请重新定位。")
                }
                var nextProjects = projects, nextActivity = activity
                nextProjects[index] = candidate.project
                nextActivity.observed[project.id.uuidString] = Set(candidate.assets.filter { !$0.isDirectory }.map(\.path))
                try persistence.commit([
                    .write(nextProjects, to: "projects.json"),
                    .write(references, to: "basket.json"),
                    .write(nextActivity, to: "activity.json"),
                    .write(candidate.assets, to: "\(project.id).json")
                ])
                invalidateRelocatedConnections(project.id, references: references, paths: Set(candidate.assets.map(\.path)))
                projects = nextProjects
                basket = references
                activity = nextActivity
                if selected == project.id { reloadRelocatedProject() }
                else { updateConnections() }
            } catch { alert = "重新定位未完成：\(error.localizedDescription)" }
        }
    }
}
