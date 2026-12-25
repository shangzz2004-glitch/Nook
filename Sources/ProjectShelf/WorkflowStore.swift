import AppKit
import UniformTypeIdentifiers

extension Store {
    func loadWorkflowState() {
        if let saved = persistence.read(BehaviorSettings.self, from: "behavior.json") { behavior = saved }
        if let saved = persistence.read([FileReference].self, from: "basket.json") { basket = saved }
        if let saved = persistence.read(ActivityIndex.self, from: "activity.json") { activity = saved }
    }
    func saveBehavior() {
        guard ready else { return }
        persistWorkflow(behavior, file: "behavior.json")
        onBehaviorChange?()
    }
    func saveActivity() {
        guard ready else { return }
        persistWorkflow(activity, file: "activity.json")
    }
    private func persistWorkflow<Value: Encodable>(_ value: Value, file: String) {
        guard !isShutDown else { return }
        persistence.save(value, to: file)
    }
    func makeReference(_ url: URL) -> FileReference? {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        let url = url.resolvingSymlinksInPath().standardizedFileURL
        let resources = try? url.resourceValues(forKeys: [.volumeURLKey, .volumeUUIDStringKey])
        let linked = projects.compactMap { project -> (Project, String, Int)? in
            guard let root = resolve(project), let path = Paths.relative(url, to: root.resolvingSymlinksInPath()) else { return nil }
            return (project, path, root.pathComponents.count)
        }.max { $0.2 < $1.2 }
        return FileReference(originalPath: url.path,
            bookmark: try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil),
            projectID: linked?.0.id, projectPath: linked?.1,
            volumeID: resources?.volumeUUIDString,
            volumePath: resources?.volume.flatMap { Paths.relative(url, to: $0) })
    }
    func resolveReference(_ reference: FileReference) -> URL? {
        let resolver = ConnectionResolver(volumes: volumes(), excluded: dataDirectory)
        let project = projects.first { $0.id == reference.projectID }
        let states = project.map { [$0.id: resolver.project($0)] } ?? [:]
        return resolver.reference(reference, projects: states).url
    }
    func collect(_ urls: [URL]) {
        guard !isShutDown else { return }
        var known = Set(basket.map { (resolveReference($0) ?? URL(fileURLWithPath: $0.originalPath)).resolvingSymlinksInPath().standardizedFileURL.path })
        for url in urls {
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard !known.contains(path), let reference = makeReference(url) else { continue }
            basket.append(reference)
            known.insert(path)
        }
        persistWorkflow(basket, file: "basket.json")
    }
    func collectSelection(fallback: Asset? = nil) {
        var items = visible.filter { selection.contains($0.path) }
        if let fallback, !selection.contains(fallback.path) { items = [fallback] }
        collect(items.compactMap { url(for: $0) })
    }
    func collectDrop(_ providers: [NSItemProvider]) {
        Task {
            var urls: [URL] = []
            for provider in providers {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let url = item as? URL { continuation.resume(returning: url) }
                        else if let data = item as? Data { continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil)) }
                        else if let text = item as? String { continuation.resume(returning: URL(string: text)) }
                        else { continuation.resume(returning: nil) }
                    }
                }
                if let url, url.isFileURL { urls.append(url) }
            }
            collect(urls)
            if urls.isEmpty { alert = "未能读取文件路径，请从访达拖入本地文件或文件夹。" }
        }
    }
    func removeBasket(_ ids: Set<String>) {
        basket.removeAll { ids.contains($0.id.uuidString) }
        basketSelection.subtract(ids)
        persistWorkflow(basket, file: "basket.json")
    }
    func selectBasket(_ path: String, modifiers: NSEvent.ModifierFlags = []) {
        let paths = basket.map { $0.id.uuidString }
        if modifiers.contains(.shift), let anchor = basketAnchor, let a = paths.firstIndex(of: anchor), let b = paths.firstIndex(of: path) {
            let range = Set(paths[min(a,b)...max(a,b)])
            basketSelection = modifiers.contains(.command) ? basketSelection.union(range) : range
        } else if modifiers.contains(.command) {
            if basketSelection.contains(path) { basketSelection.remove(path) } else { basketSelection.insert(path) }
            basketAnchor = path
        } else { basketSelection = [path]; basketAnchor = path }
    }
    func recordUse(_ references: [FileReference]) {
        guard !isShutDown else { return }
        let now = Date()
        let linkedIDs = Set(projects.map(\.id))
        var used = activity.used
        for reference in references {
            if let id = reference.projectID, !linkedIDs.contains(id) { continue }
            guard let url = resolveReference(reference), let current = makeReference(url), let id = current.projectID,
                  linkedIDs.contains(id), let path = current.projectPath,
                  (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { continue }
            used[id.uuidString, default: [:]][path] = now
        }
        guard used != activity.used else { return }
        activity.used = used
        saveActivity()
    }
    func previewAsset(_ asset: Asset) {
        guard let url = url(for: asset), let reference = makeReference(url) else { return }
        recordUse([reference]); onPreviewURL?(url)
    }
    func openAsset(_ asset: Asset) {
        guard let url = url(for: asset), let reference = makeReference(url) else { return }
        openReference(reference)
    }
    func openReference(_ reference: FileReference) {
        guard let url = resolveReference(reference) else { alert = "原文件暂不可用，请连接硬盘或检查原路径。"; return }
        if NSWorkspace.shared.open(url) { recordUse([reference]) }
        else { alert = "系统无法打开此文件。" }
    }
    func showReferenceInFinder(_ reference: FileReference) {
        guard let url = resolveReference(reference) else { alert = "原文件暂不可用，请连接硬盘或检查原路径。"; return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func previewReference(_ reference: FileReference) {
        guard let url = resolveReference(reference) else { alert = "原文件暂不可用，请连接硬盘或检查原路径。"; return }
        recordUse([reference]); onPreviewURL?(url)
    }
}
