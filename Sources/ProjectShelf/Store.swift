import AppKit
import CoreServices
import SwiftUI
import UniformTypeIdentifiers

private struct Session: Codable {
    var selected: UUID?
    var compact: Bool
    var floating: Bool
}

@MainActor final class Store: ObservableObject {
    @Published var behavior = BehaviorSettings() { didSet { saveBehavior() } }
    @Published var shortcutError: String?
    var onBehaviorChange: (() -> Void)?
    var onBasket: (() -> Void)?
    var onPreviewURL: ((URL) -> Void)?
    @Published var basket: [FileReference] = [] { didSet { if ready && oldValue != basket { updateConnections() } } }
    @Published var basketSelection: Set<String> = []
    @Published var basketDragStatus: String?
    var basketAnchor: String?
    @Published var activity = ActivityIndex() { didSet { if activityFilter != .all { invalidateBrowser() } } }
    @Published var activityFilter = ActivityFilter.all { didSet { selection = []; restoreScrollPending = true; invalidateBrowser(); saveBrowsing() } }
    private var directoryWatcher: DirectoryWatcher?
    private var filesystemWork: DispatchWorkItem?
    private var monitoringEnabled = false
    @Published var projects: [Project] = [] { didSet { if ready { updateConnections() } } }
    @Published var appearance = AppearanceOptions() { didSet { saveAppearance() } }
    @Published var settingsTab = SettingsTab.appearance
    var onSettings: (() -> Void)?
    var onAppearanceChange: (() -> Void)?
    @Published private var selectedProjectID: UUID?
    var selected: UUID? {
        get { selectedProjectID }
        set {
            guard selectedProjectID != newValue, !moving, !isShutDown else { return }
            selectedProjectID = newValue
            guard ready else { return }
            loadSelected()
            saveSession()
        }
    }
    @Published var assets: [Asset] = [] {
        didSet {
            guard assets != oldValue else { return }
            browser.index(assets)
            invalidateBrowser()
        }
    }
    @Published var root: URL?
    @Published var scanning = false
    @Published var moving = false
    @Published var message = ""
    @Published var alert: String?
    @Published var selection: Set<String> = []
    var selectionAnchor: String?
    @Published var keyboardFocusPath: String?
    @Published var favorites: [FolderFavorite] = []
    @Published var undoHistory: [FileUndoBatch] = []
    @Published var restoreScrollPending = true
    var browsing: [String: BrowseState] = [:]
    private var restoringBrowse = false
    @Published var query = "" { didSet { if oldValue != query { invalidateBrowser(debounce: true); saveBrowsing() } } }
    @Published var filter = "全部" { didSet { if oldValue != filter { invalidateBrowser(); saveBrowsing() } } }
    @Published var folder = "" { didSet { if oldValue != folder { invalidateBrowser(); saveBrowsing() } } }
    @Published var allFiles = false { didSet { if oldValue != allFiles { invalidateBrowser(); saveBrowsing() } } }
    @Published var display = DisplaySettings() { didSet {
        if display.mode != oldValue.mode { restoreScrollPending = true }
        if display.sort != oldValue.sort || display.descending != oldValue.descending { invalidateBrowser() }
        saveDisplay(); saveBrowsing()
    } }
    @Published var floating = true { didSet { panel?.level = floating ? .floating : .normal; saveSession() } }
    @Published var compact = false { didSet { resize(); saveSession() } }
    weak var panel: NSPanel?
    var onCollapse: (() -> Void)?
    private var activeScope: URL?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var generation = UUID()
    private var lastScan = Date.distantPast
    var ready = false
    private var loadedProject: UUID?
    let dataDirectory: URL
    lazy var persistence = PersistenceCoordinator(directory: dataDirectory) { [weak self] message in
        Task { @MainActor in self?.alert = message }
    }
    private(set) var isShutDown = false
    private var scanTask: Task<Void, Never>?
    private var loadingTask: Task<Void, Never>?
    private let scanCoordinator = ScanCoordinator()
    var scanOperation: ((URL, URL, [Asset], [DirectoryChange]?) async -> ScanResult)?
    private(set) var connectionPublications = 0
    private(set) var indexWrites = 0
    private var retiredTasks: [Task<Void, Never>] = []
    private var queuedChanges: [DirectoryChange] = []
    private var firstChange: DispatchTime?
    private var scanSequence: FSEventStreamEventId?
    private var hasCompleteIndex = false
    private var connectionTask: Task<Void, Never>?
    private var connectionSequence = UUID()
    @Published private(set) var connections = ConnectionSnapshot()
    var windowSize: NSSize { compact ? NSSize(width: 340, height: 430) : NSSize(width: 820, height: 560) }
    var current: Project? { projects.first { $0.id == selected } }
    @Published private(set) var browser = BrowserSnapshot()
    private var browserWork: Task<Void, Never>?
    private(set) var browserComputations = 0
    @Published var assetFilters = AssetFilters() {
        didSet { if oldValue != assetFilters { invalidateBrowser(); saveBrowsing() } }
    }
    @Published var tagCatalog = TagCatalog(tags: [])
    @Published var annotations: [UUID: [String: AssetAnnotation]] = [:]
    @Published var media: [UUID: [String: MediaRecord]] = [:]
    var visible: [Asset] { browser.visible }
    var assetsByPath: [String: Asset] { browser.assetsByPath }
    @Published var thumbnailRevision: UInt64 = 0
    private let videoSlots = ResourceSlots(1)
    private lazy var mediaService = MediaMetadataService(videoSlots: videoSlots)
    lazy var thumbnails = ThumbnailService(directory: dataDirectory, settings: cacheSettings, videoSlots: videoSlots)
    private var mediaWork: Task<Void, Never>?
    private var prewarmWork: Task<Void, Never>?
    private var cacheClearCount = 0
    @Published private(set) var mediaAnalyzing = false
    @Published var cacheSettings = CacheSettings() {
        didSet {
            guard ready, !isShutDown, cacheSettings != oldValue else { return }
            persistence.save(cacheSettings, to: "cache-settings.json")
            let limit = cacheSettings.diskLimitBytes
            Task { await thumbnails.setLimit(limit) }
            schedulePrewarm()
        }
    }
    var currentAnnotations: [String: AssetAnnotation] { selected.flatMap { annotations[$0] } ?? [:] }
    var currentMedia: [String: MediaRecord] { selected.flatMap { media[$0] } ?? [:] }

    func invalidateBrowser(debounce: Bool = false) {
        guard !restoringBrowse, !isShutDown else { return }
        browserWork?.cancel()
        browser.revision &+= 1
        let revision = browser.revision
        let recent = selected.flatMap { id -> [String: Date]? in
            switch activityFilter {
            case .all: return nil
            case .added: return activity.added[id.uuidString] ?? [:]
            case .used: return activity.used[id.uuidString] ?? [:]
            }
        }
        let allFiles = allFiles || activityFilter != .all
        let candidates = !allFiles && query.isEmpty ? browser.childrenByFolder[folder] ?? [] : assets
        let engine = BrowserEngine(folder: folder, allFiles: allFiles, query: query, type: filter, sort: display.sort,
                                   descending: display.descending, filters: assetFilters, annotations: currentAnnotations,
                                   media: currentMedia, recent: recent)
        browserComputations += 1
        if candidates.count < 4_000 {
            browser.publish(engine.compute(candidates))
        } else {
            browserWork = Task { [weak self] in
                if debounce { try? await Task.sleep(for: .milliseconds(120)) }
                guard !Task.isCancelled else { return }
                let job = Task.detached(priority: .userInitiated) { engine.compute(candidates) }
                let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
                guard let self, !Task.isCancelled, self.browser.revision == revision, !self.isShutDown else { return }
                self.browser.publish(result)
            }
        }
    }

    func openFolder(_ path: String) {
        guard path.isEmpty || assetsByPath[path]?.isDirectory == true else { return }
        selection = []
        restoreScrollPending = true
        activityFilter = .all
        folder = path
        allFiles = false
        query = ""
    }
    func goUp() {
        guard !allFiles, !folder.isEmpty else { return }
        openFolder((folder as NSString).deletingLastPathComponent)
    }
    var tileWidth: CGFloat {
        if display.mode == "文件图标" { return display.size == "小" ? 72 : (display.size == "大" ? 110 : 88) }
        return display.size == "小" ? 72 : (display.size == "大" ? 140 : 96) }
    var iconSize: CGFloat { display.size == "小" ? 32 : (display.size == "大" ? 64 : 44) }
    var tileHeight: CGFloat { display.size == "小" ? 44 : (display.size == "大" ? 105 : 64) }
    func showSettings(tab: SettingsTab = .appearance) { settingsTab = tab; onSettings?() }
    private func saveAppearance() {
        guard ready, !isShutDown else { return }
        persistence.save(appearance, to: "appearance.json")
        onAppearanceChange?()
    }
    private func saveDisplay() {
        guard ready, !isShutDown, !restoringBrowse else { return }
        persistence.save(display, to: "display.json")
    }
    private func saveSession() {
        guard ready, !isShutDown else { return }
        persistence.save(Session(selected: selected, compact: compact, floating: floating), to: "session.json")
    }

    init(directory: URL? = nil, monitor: Bool = true) {
        dataDirectory = (directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ProjectShelf")).resolvingSymlinksInPath().standardizedFileURL
        do { try persistence.start() }
        catch { alert = "恢复保存事务失败：\(error.localizedDescription)" }
        projects = persistence.read([Project].self, from: "projects.json") ?? []
        if let saved = persistence.read(DisplaySettings.self, from: "display.json") { display = saved }
        if let saved = persistence.read(AppearanceOptions.self, from: "appearance.json") { appearance = saved }
        browsing = persistence.readMap(BrowseState.self, from: "browsing.json")
        favorites = persistence.read([FolderFavorite].self, from: "favorites.json") ?? []
        loadWorkflowState()
        loadAnnotations()
        if let saved = persistence.read(CacheSettings.self, from: "cache-settings.json"),
           CacheSettings.choices.contains(saved.diskLimitBytes) { cacheSettings = saved }
        monitoringEnabled = monitor
        if monitor {
            let center = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.checkConnection(force: true) }
                })
            }
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkConnection() }
            }
        }
        if let session = persistence.read(Session.self, from: "session.json") {
            compact = session.compact
            floating = session.floating
            selected = projects.contains(where: { $0.id == session.selected }) ? session.selected : projects.first?.id
        } else { selected = projects.first?.id }
        ready = true
        loadSelected()
    }

    func volumes() -> [(url: URL, id: String)] { ConnectionResolver.mountedVolumes() }

    func resolve(_ project: Project) -> URL? {
        ConnectionResolver(volumes: volumes(), excluded: dataDirectory).project(project).url
    }

    func isOnline(_ project: Project) -> Bool { connections.projects[project.id]?.url != nil }

    func updateConnections(forceScan: Bool = false) {
        guard ready, !isShutDown, !moving else { return }
        connectionTask?.cancel()
        let token = UUID()
        connectionSequence = token
        let projects = projects, references = basket, excluded = dataDirectory
        connectionTask = Task { [weak self] in
            let job = Task.detached(priority: .utility) {
                ConnectionResolver(volumes: ConnectionResolver.mountedVolumes(), excluded: excluded)
                    .snapshot(projects: projects, references: references)
            }
            let snapshot = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            guard let self, self.connectionSequence == token, !self.isShutDown, !self.moving, !Task.isCancelled else { return }
            if self.connections != snapshot {
                self.connections = snapshot
                self.connectionPublications += 1
            }
            guard self.loadingTask == nil, let id = self.selected else { return }
            let resolved = snapshot.projects[id]?.url
            if resolved != self.root {
                self.applyRoot(resolved)
            } else if resolved != nil, !self.scanning,
                      forceScan || Date().timeIntervalSince(self.lastScan) > (self.directoryWatcher?.isActive == true ? 180 : 30) {
                self.refresh()
            }
        }
    }
    func waitForConnections() async {
        await connectionTask?.value
    }

    func addProject() {
        guard !moving, !isShutDown else { return }
        let picker = NSOpenPanel()
        picker.title = "关联项目文件夹"
        picker.message = "选择已有项目文件夹。只建立索引，原文件保留原位置。"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, !moving, !isShutDown, let url = picker.url?.resolvingSymlinksInPath().standardizedFileURL else { return }
        guard Paths.relative(url, to: dataDirectory) == nil else {
            alert = "不能关联 Nook 数据目录或其子目录。"
            return
        }
        if let existing = projects.first(where: { resolve($0)?.standardizedFileURL == url.standardizedFileURL }) {
            selected = existing.id
            return
        }
        let mounted = volumes().filter { Paths.relative(url, to: $0.url) != nil }.max { $0.url.pathComponents.count < $1.url.pathComponents.count }
        let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        let project = Project(name: url.lastPathComponent, originalPath: url.path, volumeID: mounted?.id, relativePath: mounted.flatMap { Paths.relative(url, to: $0.url) } ?? "", bookmark: bookmark)
        projects.append(project)
        save()
        selected = project.id
    }
    func renameProject(_ project: Project) {
        let dialog = NSAlert()
        dialog.messageText = "修改项目名称"
        dialog.informativeText = "只修改这里的显示名称。"
        let input = NSTextField(string: project.name)
        input.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        dialog.accessoryView = input
        dialog.addButton(withTitle: "保存")
        dialog.addButton(withTitle: "取消")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index].name = name
        save()
    }
    func remove(_ project: Project) {
        guard !moving, !isShutDown else { return }
        activity.observed.removeValue(forKey: project.id.uuidString)
        activity.added.removeValue(forKey: project.id.uuidString)
        activity.used.removeValue(forKey: project.id.uuidString)
        saveActivity()
        favorites.removeAll { $0.projectID == project.id }
        saveFavorites()
        browsing.removeValue(forKey: project.id.uuidString)
        projects.removeAll { $0.id == project.id }
        if selected == project.id { selected = projects.first?.id }
        save()
        persistBrowsing()
        persistence.remove(cachePath(project.id))
        for partition in ["annotations", "media"] {
            persistence.remove("\(partition)/\(project.id.uuidString).json")
        }
        annotations.removeValue(forKey: project.id)
        media.removeValue(forKey: project.id)
        cancelPrewarm()
        Task {
            do { try await clearThumbnailCache(project.id) }
            catch { alert = "清理缩略图失败：\(error.localizedDescription)" }
        }
    }
    func save() {
        guard !isShutDown else { return }
        persistence.save(projects, to: "projects.json")
    }
    private func cachePath(_ id: UUID) -> String { "\(id).json" }
    func invalidateRelocatedConnections(_ id: UUID, references: [FileReference], paths: Set<String>) {
        connectionTask?.cancel()
        connectionTask = nil
        connectionSequence = UUID()
        var next = connections
        next.projects[id] = .checking
        for reference in references where reference.projectID == id {
            next.references[reference.id] = reference.projectPath.map(paths.contains) == true ? .checking : .offline
        }
        connections = next
    }

    func reloadRelocatedProject() { loadSelected() }
    func finishRelocation(_ id: UUID) {
        if loadingTask == nil { updateConnections() }
        if !queuedChanges.isEmpty { scheduleFilesystemRefresh() }
    }
    private func loadSelected() {
        guard !isShutDown else { return }
        cancelScanning()
        loadingTask?.cancel()
        loadingTask = nil
        if loadedProject != selected {
            restoringBrowse = true
            let state = selected.flatMap { browsing[$0.uuidString] } ?? BrowseState()
            query = state.query; filter = state.filter; folder = state.folder; allFiles = state.allFiles
            display = state.display
            activityFilter = state.activity ?? .all
            var restoredFilters = state.assetFilters ?? AssetFilters()
            restoredFilters.tagIDs.formIntersection(tagCatalog.tags.map(\.id))
            assetFilters = restoredFilters
            loadedProject = selected
            selection = []; selectionAnchor = nil
            restoreScrollPending = true
            restoringBrowse = false
        }
        activeScope?.stopAccessingSecurityScopedResource()
        activeScope = nil
        root = nil
        assets = []
        hasCompleteIndex = false
        invalidateBrowser()
        guard let id = selected, let project = current else { message = ""; updateConnections(); return }
        scanning = true
        message = "正在读取项目索引…"
        let token = generation, persistence = persistence, cache = cachePath(id), excluded = dataDirectory
        let mediaIndex = mediaPath(id)
        loadingTask = Task { [weak self] in
            let job = Task.detached(priority: .utility) {
                persistence.flush()
                let cached = persistence.read([Asset].self, from: cache, userData: false)
                let resolver = ConnectionResolver(volumes: ConnectionResolver.mountedVolumes(), excluded: excluded)
                let availability = resolver.project(project)
                let media = persistence.read(ProjectMediaIndex.self, from: mediaIndex, validating: { $0.projectID == id })
                return (cached, availability, media)
            }
            let (cached, availability, media) = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            guard let self, self.generation == token, self.selected == id, !self.isShutDown, !Task.isCancelled else { return }
            self.loadingTask = nil
            self.scanning = false
            self.hasCompleteIndex = cached != nil
            if let media, media.projectID == id { self.media[id] = media.entries }
            self.assets = cached ?? []
            if self.connections.projects[id] != availability { self.connections.projects[id] = availability }
            self.applyRoot(availability.url)
            self.updateConnections()
        }
    }

    private func cancelScanning() {
        mediaWork?.cancel()
        mediaWork = nil
        mediaAnalyzing = false
        prewarmWork?.cancel()
        prewarmWork = nil
        generation = UUID()
        scanTask?.cancel()
        scanTask = nil
        scanning = false
        filesystemWork?.cancel()
        filesystemWork = nil
        directoryWatcher?.stop()
        directoryWatcher = nil
        queuedChanges.removeAll()
        firstChange = nil
        scanSequence = nil
    }

    private func applyRoot(_ url: URL?) {
        cancelScanning()
        activeScope?.stopAccessingSecurityScopedResource()
        activeScope = nil
        root = url
        if let url {
            if url.startAccessingSecurityScopedResource() { activeScope = url }
            startWatching(url)
            refresh()
        } else {
            message = "硬盘未连接或文件夹不可用；重新连接后会自动恢复。"
        }
    }

    func checkConnection(force: Bool = false) {
        guard !moving, !isShutDown else { return }
        if force, root != nil, !scanning { refresh() }
        updateConnections(forceScan: force)
    }

    func refresh() {
        guard !moving, !scanning, !isShutDown else { return }
        if root == nil { updateConnections(forceScan: true); return }
        queuedChanges.removeAll()
        firstChange = nil
        scan(events: nil)
    }

    private func scan(events: [DirectoryChange]?) {
        guard let root, let id = selected else { return }
        scanning = true
        message = "正在读取项目文件…"
        let token = generation, excluded = dataDirectory, previous = assets
        let coordinator = scanCoordinator, operation = scanOperation
        scanTask = Task(priority: .utility) { [weak self] in
            let scoped = root.startAccessingSecurityScopedResource()
            defer { if scoped { root.stopAccessingSecurityScopedResource() } }
            let result: ScanResult
            if let operation { result = await operation(root, excluded, previous, events) }
            else { result = await coordinator.run(root: root, excluding: excluded, previous: previous, events: events) }
            guard let self, self.generation == token, self.selected == id, !self.isShutDown, !Task.isCancelled else { return }
            self.scanTask = nil
            self.scanning = false
            self.publishScan(result, root: root, id: id)
            if !self.queuedChanges.isEmpty { self.scheduleFilesystemRefresh() }
        }
    }

    private func publishScan(_ result: ScanResult, root: URL, id: UUID) {
        guard !moving else { return }
        lastScan = Date()
        if let error = result.error {
            message = "部分文件无法读取，保留上次索引：\(error)"
            updateConnections()
            return
        }
        if result.isCompleteFullScan, let entries = annotations[id], !entries.isEmpty {
            let paths = Set(result.assets.lazy.filter { !$0.isDirectory }.map(\.path))
            // Paths under .nook-undo hold metadata for moves outside the project.
            let retained = entries.filter { paths.contains($0.key) || $0.key.hasPrefix(".nook-undo/") }
            if retained.count != entries.count, let project = current, project.id == id,
               resolve(project)?.path == root.path {
                annotations[id] = retained
                saveAnnotations(id)
                invalidateBrowser()
            }
        }
        if !hasCompleteIndex || assets != result.assets {
            let paths = Set(result.assets.filter { !$0.isDirectory }.map(\.path))
            let baseline = hasCompleteIndex ? Set(assets.filter { !$0.isDirectory }.map(\.path)) : nil
            if activity.observed[id.uuidString] != paths {
                activity.update(project: id, paths: paths, baseline: baseline)
                saveActivity()
            }
            assets = result.assets
            hasCompleteIndex = true
            selection.formIntersection(Set(assetsByPath.keys))
            if !folder.isEmpty && assetsByPath[folder]?.isDirectory != true { folder = "" }
            persistence.save(assets, to: cachePath(id), delay: 1.5)
            indexWrites += 1
        }
        message = "已读取 \(assets.count) 项"
        analyzeMedia()
        schedulePrewarm()
    }
    func mediaPath(_ id: UUID) -> String { "media/\(id.uuidString).json" }

    private func analyzeMedia() {
        guard let root, let id = selected, !isShutDown, !moving else { return }
        mediaWork?.cancel()
        let revision = generation
        let service = mediaService, previous = currentMedia
        let visible = self.visible, visiblePaths = Set(visible.map(\.path))
        let candidates = visible + assets.filter { !visiblePaths.contains($0.path) }
        mediaAnalyzing = candidates.contains { ["视频", "图片", "音频"].contains($0.kind)
            && previous[$0.path]?.fingerprint != FileFingerprint($0) }
        mediaWork = Task { [weak self] in
            await service.process(candidates, root: root, cached: previous) { batch in
                await MainActor.run {
                    guard let self, self.selected == id, self.generation == revision, !self.isShutDown, !self.moving, !Task.isCancelled else { return }
                    let valid = batch.filter { path, record in self.assetsByPath[path].map(FileFingerprint.init) == record.fingerprint }
                    guard !valid.isEmpty else { return }
                    self.media[id, default: [:]].merge(valid, uniquingKeysWith: { _, new in new })
                    self.persistence.save(ProjectMediaIndex(projectID: id, entries: self.media[id] ?? [:]), to: self.mediaPath(id), delay: 1.5)
                    if self.assetFilters.hasMedia { self.invalidateBrowser() }
                }
            }
            guard let self, self.generation == revision, !Task.isCancelled else { return }
            if self.mediaAnalyzing { self.mediaAnalyzing = false }
        }
    }

    private func cancelPrewarm() {
        prewarmWork?.cancel()
        prewarmWork = nil
    }

    func clearThumbnailCache(_ project: UUID? = nil) async throws {
        cancelPrewarm()
        cacheClearCount += 1
        defer { cacheClearCount -= 1 }
        try await thumbnails.clear(project)
        thumbnailRevision &+= 1
    }

    func schedulePrewarm() {
        cancelPrewarm()
        guard cacheSettings.prewarmEnabled, cacheClearCount == 0, let id = selected, let root, !moving, !isShutDown else { return }
        let tasks = visible.filter { !$0.isDirectory }
        let service = thumbnails
        prewarmWork = Task(priority: .background) {
            let generation = await service.cacheGeneration
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            for asset in tasks {
                if Task.isCancelled || ProcessInfo.processInfo.isLowPowerModeEnabled { return }
                guard await service.cacheGeneration == generation else { return }
                let volume = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                if let bytes = volume?.volumeAvailableCapacityForImportantUsage, bytes < 512 * 1024 * 1024 { return }
                let key = ThumbnailKey(project: id, path: asset.path, fingerprint: FileFingerprint(asset))
                _ = await service.image(key: key, url: root.appendingPathComponent(asset.path), kind: asset.kind, expectedGeneration: generation)
            }
        }
    }

    func thumbnailRequest(_ reference: FileReference) -> (ThumbnailKey, Asset, URL?)? {
        let url = connections.references[reference.id]?.url
        if let id = reference.projectID, let path = reference.projectPath, projects.contains(where: { $0.id == id }) {
            if id == selected, let asset = assetsByPath[path] {
                return (ThumbnailKey(project: id, path: path, fingerprint: FileFingerprint(asset)), asset, url)
            }
            let asset = Asset(path: path, size: 0, modified: .distantPast)
            return (ThumbnailKey(project: id, path: path, fingerprint: nil), asset, url)
        }
        let asset = Asset(path: reference.originalPath, size: 0, modified: .distantPast)
        return (ThumbnailKey(project: nil, path: reference.id.uuidString, fingerprint: nil), asset, url)
    }
    func url(for asset: Asset) -> URL? { root?.appendingPathComponent(asset.path, isDirectory: asset.isDirectory) }
    private func askName(title: String, name: String, action: String) -> String? {
        let dialog = NSAlert()
        dialog.messageText = title
        let input = NSTextField(string: name)
        input.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        dialog.accessoryView = input
        dialog.addButton(withTitle: action)
        dialog.addButton(withTitle: "取消")
        dialog.window.initialFirstResponder = input
        guard dialog.runModal() == .alertFirstButtonReturn else { return nil }
        return input.stringValue
    }
    func newFolder() {
        guard !moving, let destination = dropDestination() else {
            alert = "请先打开一个已连接的文件夹，再新建文件夹。"
            return
        }
        guard let name = askName(title: "新建文件夹", name: "未命名文件夹", action: "创建") else { return }
        editFiles(in: destination, name: "新建文件夹") {
            try FileMoves.createFolderOutcome(named: name, in: destination)
        }
    }
    func renameAsset(_ asset: Asset) {
        guard !moving, let source = url(for: asset) else { return }
        guard let name = askName(title: "重命名“\(asset.name)”", name: asset.name, action: "重命名") else { return }
        renameFile(source, to: name)
    }
    func renameFile(_ source: URL, to name: String) {
        let canonical = PathRewriter.canonicalEntry(source)
        guard let root, Paths.relative(canonical, to: root.resolvingSymlinksInPath()) != nil,
              allowsMutation(of: canonical) else { return }
        editFiles(in: source.deletingLastPathComponent(), name: "重命名") {
            try FileMoves.renameOutcome(source, to: name)
        }
    }
    private func allowsMutation(of url: URL) -> Bool {
        Paths.relative(url, to: dataDirectory) == nil && Paths.relative(dataDirectory, to: url) == nil
    }

    private func beginMutation(target: URL) -> MutationContext? {
        guard let root, !moving, !isShutDown else { return nil }
        guard Paths.relative(target.resolvingSymlinksInPath(), to: dataDirectory) == nil else {
            alert = "无法在 Nook 数据目录中修改素材。"
            return nil
        }
        do {
            let context = try MutationContext(projectID: selected, root: root, target: target)
            pauseAssetWork()
            return context
        } catch {
            alert = "无法确认操作目录：\(error.localizedDescription)"
            return nil
        }
    }
    private func pauseAssetWork() {
        moving = true
        scanTask?.cancel()
        scanTask = nil
        scanning = false
        mediaWork?.cancel()
        prewarmWork?.cancel()
    }

    private func editFiles(in target: URL, name: String, operation: @escaping () throws -> MutationOutcome) {
        guard let context = beginMutation(target: target) else { return }
        let scoped = context.root.startAccessingSecurityScopedResource()
        Task {
            defer { if scoped { context.root.stopAccessingSecurityScopedResource() } }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try context.validate()
                    return try operation()
                }.value
                applyMutation(result, name: name)
            } catch {
                moving = false
                alert = "操作未完成，原有文件不会被覆盖：\(error.localizedDescription)"
            }
        }
    }
    private func applyMutation(_ result: MutationOutcome, name: String) {
        if !result.undoEntries.isEmpty { undoHistory.append(FileUndoBatch(name: name, entries: result.undoEntries)) }
        let migration = rewriteReferences(result.committedMoves)
        moving = false
        if migration.committed {
            checkConnection(force: !result.committedMoves.isEmpty || result.createdDirectory != nil)
            if !queuedChanges.isEmpty { scheduleFilesystemRefresh() }
        }
        let warnings = [migration.warning].compactMap { $0 } + result.failures + result.warnings
        if !warnings.isEmpty { alert = warnings.joined(separator: "\n") }
    }
    func dropDestination(folder target: String? = nil) -> URL? {
        guard let root, target != nil || (!allFiles && activityFilter == .all) else { return nil }
        let path = target ?? folder
        guard path.isEmpty || assetsByPath[path]?.isDirectory == true else { return nil }
        return path.isEmpty ? root : root.appendingPathComponent(path, isDirectory: true)
    }
    func receiveDrop(_ providers: [NSItemProvider], into destination: URL) {
        guard !providers.isEmpty, let context = beginMutation(target: destination) else { return }
        let scoped = context.root.startAccessingSecurityScopedResource()
        message = "正在移动文件到“\(destination.lastPathComponent)”…"
        Task {
            defer { if scoped { context.root.stopAccessingSecurityScopedResource() } }
            var sources: [URL] = []
            for provider in providers {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                        if let url = item as? URL { continuation.resume(returning: url) }
                        else if let data = item as? Data { continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil)) }
                        else if let text = item as? String { continuation.resume(returning: URL(string: text)) }
                        else { continuation.resume(returning: nil) }
                    }
                }
                guard let url, url.isFileURL else {
                    moving = false
                    alert = "无法读取拖入文件的原始路径，没有移动文件。请从访达拖入本地文件或文件夹。"
                    return
                }
                sources.append(url)
            }
            guard sources.allSatisfy({ allowsMutation(of: PathRewriter.canonicalEntry($0)) }) else {
                moving = false
                alert = "选择的项目包含 Nook 数据目录，已取消移动。"
                return
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try context.validate()
                    return FileMoves.move(sources, into: context.target, expectedTarget: context.targetIdentity)
                }.value
                applyMutation(result, name: "移动 \(result.moved.count) 项")
                if result.moved.isEmpty && result.failures.isEmpty {
                    alert = "这些文件已经在目标文件夹中，无需移动。"
                }
            } catch {
                moving = false
                alert = "移动未完成：\(error.localizedDescription)"
            }
        }
    }
    private struct ShelvedMetadata {
        let project: UUID
        let key: String
        let original: URL
    }
    private var shelvedMetadata: [URL: ShelvedMetadata] = [:]

    private func rewriteReferences(_ moves: [PathMove]) -> (committed: Bool, warning: String?) {
        guard !moves.isEmpty else { return (true, nil) }
        let roots = projects.compactMap { project -> (UUID, URL)? in
            guard let location = (project.id == selected ? root : nil) ?? connections.projects[project.id]?.url ?? resolve(project) else { return nil }
            return (project.id, location.resolvingSymlinksInPath().standardizedFileURL)
        }.sorted { $0.1.pathComponents.count > $1.1.pathComponents.count }
        func owner(_ url: URL) -> (UUID, String)? {
            for (id, root) in roots {
                if let relative = Paths.relative(url, to: root), !relative.isEmpty { return (id, relative) }
            }
            return nil
        }
        persistence.flush()
        var dirtyProjects = Set<UUID>()
        var nextAnnotations = annotations
        var nextMedia = media
        var nextShelvedMetadata = shelvedMetadata
        var thumbnailMoves: [(from: UUID, path: String, to: UUID, destination: String)] = []
        func loadMetadata(_ id: UUID) {
            if nextAnnotations[id] == nil { nextAnnotations[id] = readAnnotations(id, reportFailure: false) ?? [:] }
            if nextMedia[id] == nil {
                nextMedia[id] = persistence.read(ProjectMediaIndex.self, from: mediaPath(id), reportFailure: false,
                                                 validating: { $0.projectID == id })?.entries ?? [:]
            }
        }
        var nextBrowsing = browsing
        var nextFavorites = favorites
        var nextActivity = activity
        var nextBasket = basket
        for move in moves {
            let source = PathRewriter.canonicalEntry(move.source)
            let destination = PathRewriter.canonicalEntry(move.destination)
            var old = owner(source)
            var new = owner(destination)
            if let saved = nextShelvedMetadata.removeValue(forKey: source), saved.original == destination {
                old = (saved.project, saved.key)
            }
            let retainsUndo = undoHistory.last?.entries.contains { $0.current.path == destination.path } == true
            if let (id, _) = old, new == nil, retainsUndo {
                let key = ".nook-undo/" + UUID().uuidString
                new = (id, key)
                nextShelvedMetadata[destination] = ShelvedMetadata(project: id, key: key, original: source)
            }
            for index in nextBasket.indices {
                let oldURL = URL(fileURLWithPath: nextBasket[index].originalPath)
                guard let target = PathRewriter.rewrite(oldURL, from: source, to: destination) else { continue }
                if var updated = makeReference(target) {
                    updated.id = nextBasket[index].id
                    nextBasket[index] = updated
                }
            }
            guard let (oldID, oldPath) = old else { continue }
            let destinationID = new?.0, destinationPath = new?.1
            func rewrite(_ path: String) -> String? { PathRewriter.rewrite(path, from: oldPath, to: destinationPath ?? "") }
            loadMetadata(oldID)
            if let destinationID { loadMetadata(destinationID) }
            var oldMarks = nextAnnotations[oldID] ?? [:], oldMedia = nextMedia[oldID] ?? [:]
            var newMarks: [String: AssetAnnotation] = [:], newMedia: [String: MediaRecord] = [:]
            for (path, value) in oldMarks {
                guard let rewritten = rewrite(path) else { continue }
                if destinationID != nil { newMarks[rewritten] = value }
                oldMarks.removeValue(forKey: path)
            }
            for (path, value) in oldMedia {
                guard let rewritten = rewrite(path) else { continue }
                if destinationID != nil { newMedia[rewritten] = value }
                oldMedia.removeValue(forKey: path)
            }
            nextAnnotations[oldID] = oldMarks
            nextMedia[oldID] = oldMedia
            dirtyProjects.insert(oldID)
            for index in nextFavorites.indices.reversed() where nextFavorites[index].projectID == oldID {
                guard let rewritten = rewrite(nextFavorites[index].path) else { continue }
                if let destinationID {
                    nextFavorites[index].projectID = destinationID
                    nextFavorites[index].path = rewritten
                } else { nextFavorites.remove(at: index) }
            }
            if var state = nextBrowsing[oldID.uuidString], let rewritten = rewrite(state.folder) {
                state.folder = destinationID == oldID && !rewritten.hasPrefix(".nook-undo/") ? rewritten : ""
                state.scrollAnchors = [:]
                state.scrollOffsets = [:]
                nextBrowsing[oldID.uuidString] = state
            }
            let oldKey = oldID.uuidString
            if let paths = nextActivity.observed[oldKey] {
                let moved = paths.compactMap(rewrite)
                nextActivity.observed[oldKey] = paths.filter { rewrite($0) == nil }
                if let destinationID { nextActivity.observed[destinationID.uuidString, default: []].formUnion(moved) }
            }
            func transferDates(_ values: inout [String: [String: Date]]) {
                guard var previous = values[oldKey] else { return }
                var transferred: [String: Date] = [:]
                for (key, date) in previous {
                    guard let rewritten = rewrite(key) else { continue }
                    previous.removeValue(forKey: key)
                    transferred[rewritten] = date
                }
                values[oldKey] = previous
                if let destinationID { values[destinationID.uuidString, default: [:]].merge(transferred, uniquingKeysWith: max) }
            }
            transferDates(&nextActivity.added)
            transferDates(&nextActivity.used)
            if let destinationID, let destinationPath {
                nextAnnotations[destinationID, default: [:]].merge(newMarks) { _, new in new }
                nextMedia[destinationID, default: [:]].merge(newMedia) { _, new in new }
                dirtyProjects.insert(destinationID)
                thumbnailMoves.append((oldID, oldPath, destinationID, destinationPath))
            }
        }
        let skipped: Set<String>
        do {
            var changes: [PersistenceCoordinator.Change] = [
                try .write(nextBrowsing, to: "browsing.json"), try .write(nextFavorites, to: "favorites.json"),
                try .write(nextActivity, to: "activity.json"), try .write(nextBasket, to: "basket.json")
            ]
            for id in dirtyProjects {
                try changes.append(.write(ProjectAnnotations(projectID: id, entries: nextAnnotations[id] ?? [:]), to: annotationPath(id)))
                try changes.append(.write(ProjectMediaIndex(projectID: id, entries: nextMedia[id] ?? [:]), to: mediaPath(id)))
            }
            skipped = Set(try persistence.commitUnprotected(changes))
        } catch {
            filesystemWork?.cancel()
            filesystemWork = nil
            queuedChanges.removeAll()
            firstChange = nil
            return (false, "原文件操作已完成，保存关联记录时出错：\(error.localizedDescription)")
        }

        if !skipped.contains("browsing.json") {
            browsing = nextBrowsing
            if let id = selected, let path = browsing[id.uuidString]?.folder { folder = path }
        }
        if !skipped.contains("favorites.json") { favorites = nextFavorites }
        if !skipped.contains("activity.json") { activity = nextActivity }
        if !skipped.contains("basket.json") { basket = nextBasket }
        for id in dirtyProjects {
            if !skipped.contains(annotationPath(id)) { annotations[id] = nextAnnotations[id] }
            if !skipped.contains(mediaPath(id)) { media[id] = nextMedia[id] }
        }
        shelvedMetadata = nextShelvedMetadata
        if assetFilters.count > 0 { invalidateBrowser() }

        if !thumbnailMoves.isEmpty {
            Task {
                for move in thumbnailMoves {
                    do { try await thumbnails.migrate(from: move.from, path: move.path, to: move.to, destination: move.destination) }
                    catch {
                        let warning = "缩略图映射迁移失败：\(error.localizedDescription)"
                        alert = [alert, warning].compactMap { $0 }.joined(separator: "\n")
                    }
                }
            }
        }
        guard !skipped.isEmpty else { return (true, nil) }
        let warning = "原文件操作已完成，以下损坏文件已保护未覆盖：\n" + skipped.sorted().joined(separator: "\n")
        return (true, warning)
    }
    func moveSelected() {
        guard !moving, root != nil, !selection.isEmpty else { return }
        let picker = NSOpenPanel()
        picker.title = "移动已选文件到…"
        picker.canChooseDirectories = true; picker.canChooseFiles = false
        guard picker.runModal() == .OK, let destination = picker.url else { return }
        let urls = visible.filter { selection.contains($0.path) }.compactMap { url(for: $0) }
        receiveDrop(urls.map { NSItemProvider(item: $0.dataRepresentation as NSData, typeIdentifier: UTType.fileURL.identifier) }, into: destination)
    }
    private var legacyScrollKey: String { "\(activityFilter.rawValue)-\(allFiles)-\(folder)-\(query)-\(filter)" }
    private func browseLocation(mode: String?) -> BrowseLocationKey {
        BrowseLocationKey(activity: activityFilter, allFiles: allFiles, folder: folder, query: query, type: filter,
                          starred: assetFilters.starredOnly, tags: assetFilters.tagIDs.map(\.uuidString).sorted(),
                          orientation: assetFilters.orientation, resolution: assetFilters.resolution,
                          duration: assetFilters.duration, mode: mode)
    }
    var scrollKey: String { browseLocation(mode: nil).encoded }
    var scrollStorageKey: String { browseLocation(mode: display.mode).encoded }
    var scrollAnchor: String? {
        selected.flatMap { browsing[$0.uuidString]?.scrollAnchors[scrollKey]
            ?? (assetFilters.count == 0 ? browsing[$0.uuidString]?.scrollAnchors[legacyScrollKey] : nil) }
    }
    var scrollOffset: Double? {
        selected.flatMap { browsing[$0.uuidString]?.scrollOffsets?[scrollStorageKey]
            ?? (assetFilters.count == 0 ? browsing[$0.uuidString]?.scrollOffsets?[legacyScrollKey + "|" + display.mode] : nil) }
    }
    func rememberScroll(_ path: String, offset: Double? = nil) {
        guard !restoreScrollPending, let id = selected else { return }
        var state = browsing[id.uuidString] ?? BrowseState()
        guard state.scrollAnchors[scrollKey] != path || (offset != nil && state.scrollOffsets?[scrollStorageKey] != offset) else { return }
        state.scrollAnchors[scrollKey] = path
        if let offset { var offsets = state.scrollOffsets ?? [:]; offsets[scrollStorageKey] = offset; state.scrollOffsets = offsets }
        browsing[id.uuidString] = state
        saveBrowsing()
    }
    func saveBrowsing() {
        guard ready, !isShutDown, !restoringBrowse, let id = loadedProject else { return }
        var state = browsing[id.uuidString] ?? BrowseState()
        state.folder = folder; state.query = query; state.filter = filter; state.allFiles = allFiles; state.display = display; state.activity = activityFilter; state.assetFilters = assetFilters
        browsing[id.uuidString] = state
        persistBrowsing()
    }
    func persistBrowsing() {
        guard !isShutDown else { return }
        persistence.save(browsing, to: "browsing.json", delay: 0.35)
    }
    var currentFavorites: [FolderFavorite] { favorites.filter { $0.projectID == selected } }
    func isFavorite(_ path: String) -> Bool { currentFavorites.contains { $0.path == path } }
    func toggleFavorite(_ path: String) {
        guard let id = selected else { return }
        if isFavorite(path) { favorites.removeAll { $0.projectID == id && $0.path == path } }
        else { favorites.append(FolderFavorite(projectID: id, path: path)) }
        saveFavorites()
    }
    private func saveFavorites() {
        guard !isShutDown else { return }
        persistence.save(favorites, to: "favorites.json")
    }
    func flush() { persistence.flush() }
    func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        retiredTasks = [scanTask, loadingTask, browserWork, connectionTask, mediaWork, prewarmWork].compactMap { $0 }
        generation = UUID()
        timer?.invalidate()
        timer = nil
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        filesystemWork?.cancel()
        filesystemWork = nil
        directoryWatcher?.stop()
        directoryWatcher = nil
        scanTask?.cancel()
        scanTask = nil
        loadingTask?.cancel()
        loadingTask = nil
        connectionTask?.cancel()
        connectionTask = nil
        browserWork?.cancel()
        browserWork = nil
        mediaWork?.cancel()
        mediaWork = nil
        prewarmWork?.cancel()
        prewarmWork = nil
        scanning = false
        activeScope?.stopAccessingSecurityScopedResource()
        activeScope = nil
        persistence.flush()
    }
    func shutdownAndWait() async {
        shutdown()
        for task in retiredTasks { await task.value }
        retiredTasks.removeAll()
        await thumbnails.shutdown()
        persistence.flush()
    }
    func select(_ path: String, modifiers: NSEvent.ModifierFlags = []) {
        if modifiers.contains(.shift), let anchor = selectionAnchor,
           let a = browser.visibleIndexByPath[anchor], let b = browser.visibleIndexByPath[path] {
            let range = Set(visible[min(a,b)...max(a,b)].map(\.path))
            selection = modifiers.contains(.command) ? selection.union(range) : range
        } else if modifiers.contains(.command) {
            if selection.contains(path) { selection.remove(path) } else { selection.insert(path) }
            selectionAnchor = path
        } else { selection = [path]; selectionAnchor = path }
    }
    func selectAll() { selection = Set(visible.map(\.path)) }
    func undoLastOperation() {
        guard !moving, !isShutDown, let batch = undoHistory.last else { return }
        pauseAssetWork()
        Task {
            let result = await Task.detached(priority: .userInitiated) { FileMoves.undo(batch.entries) }.value
            let successful = batch.entries.filter { item in !result.remaining.contains(where: { $0.current == item.current }) }
            let migration = rewriteReferences(successful.compactMap { entry in entry.original.map { PathMove(source: entry.current, destination: $0) } })
            for entry in successful where migration.committed && entry.original == nil {
                if let root, let id = selected, let path = Paths.relative(entry.current, to: root) {
                    favorites.removeAll { $0.projectID == id && $0.path == path }
                    saveFavorites()
                    if folder == path { folder = (path as NSString).deletingLastPathComponent }
                }
            }
            if result.remaining.isEmpty { undoHistory.removeLast() }
            else { undoHistory[undoHistory.count - 1].entries = result.remaining }
            moving = false
            if migration.committed { checkConnection(force: true) }
            let undoWarning = result.failures.isEmpty ? nil : "部分项目无法撤销，原文件保留，可稍后重试：\n" + result.failures.joined(separator: "\n")
            let warnings = [migration.warning, undoWarning].compactMap { $0 }
            if !warnings.isEmpty { alert = warnings.joined(separator: "\n") }
        }
    }
    func recordDraggedPaths(_ paths: [String], project: UUID, moved: Bool) {
        guard !paths.isEmpty, !isShutDown, projects.contains(where: { $0.id == project }) else { return }
        let now = Date()
        var dates = activity.used[project.uuidString] ?? [:]
        for path in paths { dates[path] = now }
        activity.used[project.uuidString] = dates
        saveActivity()
        if moved, selected == project, let root {
            if firstChange == nil { firstChange = .now() }
            queuedChanges.append(contentsOf: paths.map { DirectoryChange(path: root.appendingPathComponent($0).path, flags: 0, eventID: 0) })
            scheduleFilesystemRefresh()
        }
    }
    func startWatching(_ root: URL) {
        guard monitoringEnabled else { return }
        directoryWatcher = DirectoryWatcher(root: root, ignoring: dataDirectory) { [weak self] changes in
            guard let self else { return }
            if self.firstChange == nil { self.firstChange = .now() }
            for change in changes {
                var flags = change.flags
                if let previous = self.scanSequence, change.eventID < previous {
                    flags |= FSEventStreamEventFlags(kFSEventStreamEventFlagEventIdsWrapped)
                }
                self.scanSequence = change.eventID
                if self.queuedChanges.count < 1024 {
                    self.queuedChanges.append(DirectoryChange(path: change.path, flags: flags, eventID: change.eventID))
                } else {
                    self.queuedChanges = [DirectoryChange(path: root.path, flags: IncrementalScanner.unreliableFlags, eventID: change.eventID)]
                }
            }
            self.scheduleFilesystemRefresh()
        }
    }
    private func scheduleFilesystemRefresh() {
        filesystemWork?.cancel()
        guard !queuedChanges.isEmpty, !moving, !scanning, !isShutDown else { return }
        let now = DispatchTime.now()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.moving, !self.scanning, !self.isShutDown else { return }
            let events = self.queuedChanges
            self.queuedChanges.removeAll()
            self.firstChange = nil
            self.scan(events: self.hasCompleteIndex ? events : nil)
        }
        filesystemWork = work
        DispatchQueue.main.asyncAfter(deadline: min(now + 0.35, (firstChange ?? now) + 2), execute: work)
    }
    func resize() {
        guard let panel = panel else { return }
        let size = windowSize
        let top = panel.frame.maxY
        let frame = NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height)
        panel.setFrame(IconPlacement.constrained(frame, screens: NSScreen.screens.map(\.visibleFrame)), display: true, animate: true)
    }
}
