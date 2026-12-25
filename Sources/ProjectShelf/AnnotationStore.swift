import Foundation

extension Store {
    func loadAnnotations() {
        if let saved = persistence.read(TagCatalog.self, from: "tags.json") {
            tagCatalog = saved
        } else if !FileManager.default.fileExists(atPath: dataDirectory.appendingPathComponent("tags.json").path) {
            tagCatalog = .presets
            persistence.save(tagCatalog, to: "tags.json")
        }
        for project in projects {
            if let entries = readAnnotations(project.id) { annotations[project.id] = entries }
        }
    }

    func annotationPath(_ id: UUID) -> String { "annotations/\(id.uuidString).json" }

    func readAnnotations(_ id: UUID, reportFailure: Bool = true) -> [String: AssetAnnotation]? {
        persistence.read(ProjectAnnotations.self, from: annotationPath(id), reportFailure: reportFailure,
                         validating: { $0.projectID == id })?.entries
    }

    func saveAnnotations(_ id: UUID) {
        persistence.save(ProjectAnnotations(projectID: id, entries: annotations[id] ?? [:]), to: annotationPath(id))
    }

    func saveTag(id: UUID? = nil, name rawName: String, color: TagColor) throws {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard (1...20).contains(name.count) else { throw FileMoves.failure("标签名称需要 1 到 20 个字符。") }
        let folded: (String) -> String = {
            $0.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        }
        guard !tagCatalog.tags.contains(where: { $0.id != id && folded($0.name) == folded(name) }) else {
            throw FileMoves.failure("此标签名称已存在。")
        }
        var updated = tagCatalog
        if let id {
            guard let index = updated.tags.firstIndex(where: { $0.id == id }) else { return }
            updated.tags[index].name = name
            updated.tags[index].color = color
        } else {
            updated.tags.append(TagDefinition(id: UUID(), name: name, color: color, order: (updated.tags.map(\.order).max() ?? -1) + 1))
        }
        try persistence.commit([.write(updated, to: "tags.json")])
        tagCatalog = updated
    }

    func deleteTag(_ id: UUID) throws {
        var catalog = tagCatalog
        catalog.tags.removeAll { $0.id == id }
        var nextAnnotations = annotations
        var nextBrowsing = browsing
        var changes: [PersistenceCoordinator.Change] = [try .write(catalog, to: "tags.json")]
        for (projectID, entries) in annotations {
            guard entries.values.contains(where: { $0.tagIDs.contains(id) }) else { continue }
            let updated = entries.compactMapValues { old -> AssetAnnotation? in
                var value = old
                value.tagIDs.remove(id)
                return value.isEmpty ? nil : value
            }
            nextAnnotations[projectID] = updated
            try changes.append(.write(ProjectAnnotations(projectID: projectID, entries: updated), to: annotationPath(projectID)))
        }
        for key in nextBrowsing.keys {
            nextBrowsing[key]?.assetFilters?.tagIDs.remove(id)
        }
        try changes.append(.write(nextBrowsing, to: "browsing.json"))
        try persistence.commit(changes)
        browsing = nextBrowsing
        tagCatalog = catalog
        annotations = nextAnnotations
        assetFilters.tagIDs.remove(id)
        if !assetFilters.tagIDs.isEmpty { invalidateBrowser() }
    }

    func annotationTargets(fallback: Asset? = nil) -> [Asset] {
        if let fallback, !selection.contains(fallback.path) { return fallback.isDirectory ? [] : [fallback] }
        return selection.compactMap { assetsByPath[$0] }.filter { !$0.isDirectory }
    }

    func markState(_ files: [Asset], matching: (AssetAnnotation) -> Bool) -> MarkState {
        let entries = currentAnnotations
        let count = files.filter { !$0.isDirectory && matching(entries[$0.path] ?? AssetAnnotation()) }.count
        if count == 0 { return .absent }
        return count == files.count ? .present : .mixed
    }

    func toggleStar(_ files: [Asset]) {
        let enabled = markState(files.filter { !$0.isDirectory }, matching: \.starred) != .present
        updateAnnotations(files) { $0.starred = enabled }
    }

    func toggleTag(_ id: UUID, on files: [Asset]) {
        guard tagCatalog.tags.contains(where: { $0.id == id }) else { return }
        let enabled = markState(files.filter { !$0.isDirectory }) { $0.tagIDs.contains(id) } != .present
        updateAnnotations(files) { annotation in
            if enabled { annotation.tagIDs.insert(id) }
            else { annotation.tagIDs.remove(id) }
        }
    }

    func clearTags(_ files: [Asset]) { updateAnnotations(files) { $0.tagIDs.removeAll() } }

    private func updateAnnotations(_ files: [Asset], update: (inout AssetAnnotation) -> Void) {
        guard let selected, !isShutDown, !moving else { return }
        var entries = annotations[selected] ?? [:]
        for file in files where assetsByPath[file.path]?.isDirectory == false {
            var annotation = entries[file.path] ?? AssetAnnotation()
            update(&annotation)
            entries[file.path] = annotation.isEmpty ? nil : annotation
        }
        guard entries != (annotations[selected] ?? [:]) else { return }
        annotations[selected] = entries
        saveAnnotations(selected)
        if assetFilters.starredOnly || !assetFilters.tagIDs.isEmpty { invalidateBrowser() }
    }
}
