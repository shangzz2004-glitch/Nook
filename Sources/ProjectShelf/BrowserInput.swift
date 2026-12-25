import AppKit
import SwiftUI

struct FileItemMarker: NSViewRepresentable {
    let path: String
    func makeNSView(context: Context) -> FileMarkerView { FileMarkerView() }
    func updateNSView(_ view: FileMarkerView, context: Context) { view.path = path }
}
@MainActor final class FileMarkerView: NSView {
    static let attached = NSHashTable<FileMarkerView>.weakObjects()
    var path = ""
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { Self.attached.remove(self) }
        else { Self.attached.add(self) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
struct BrowserInput: NSViewRepresentable {
    @ObservedObject var store: Store
    var basket = false
    func makeNSView(context: Context) -> BrowserInputView { BrowserInputView(store: store, basket: basket) }
    func updateNSView(_ view: BrowserInputView, context: Context) {
        DispatchQueue.main.async { view.restoreIfNeeded() }
    }
}
@MainActor final class BrowserInputView: NSView, NSDraggingSource {
    let store: Store
    private let basketMode: Bool
    private var draggedReferences: [FileReference] = []
    private var draggedPaths: [String] = []
    private var draggedProject: UUID?
    private weak var cachedScrollView: NSScrollView?
    private var selectedPaths: Set<String> {
        get { basketMode ? store.basketSelection : store.selection }
        set { if basketMode { store.basketSelection = newValue } else { store.selection = newValue } }
    }
    private func select(_ path: String, modifiers: NSEvent.ModifierFlags = []) {
        if basketMode { store.selectBasket(path, modifiers: modifiers) } else { store.select(path, modifiers: modifiers) }
    }
    private var monitor: Any?
    private var observer: NSObjectProtocol?
    private var scrollWork: DispatchWorkItem?
    private var origin: NSPoint?
    private var hitPath: String?
    private var initialSelection: Set<String> = []
    private var pendingClick: String?
    private var draggingFiles = false
    private var restoringScroll = false
    private let marquee = CAShapeLayer()
    init(store: Store, basket: Bool = false) {
        self.store = store
        self.basketMode = basket
        super.init(frame: .zero)
        wantsLayer = true
        marquee.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        marquee.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        marquee.lineWidth = 1
        layer?.addSublayer(marquee)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cachedScrollView = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            var result: NSEvent? = event
            MainActor.assumeIsolated { if let self { result = self.handle(event) } }
            return result
        }
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let clip = note.object as? NSClipView, clip === self.fileScrollView?.contentView, !self.restoringScroll else { return }
                self.scheduleScrollSave()
            }
        }
    }
    override func layout() {
        super.layout()
        DispatchQueue.main.async { [weak self] in self?.restoreIfNeeded() }
    }
    private var fileScrollView: NSScrollView? {
        if let cachedScrollView, cachedScrollView.window === window { return cachedScrollView }
        let viewport = convert(bounds, to: nil)
        cachedScrollView = FileMarkerView.attached.allObjects.first {
            $0.window === window && $0.convert($0.bounds, to: nil).intersects(viewport)
        }?.enclosingScrollView
        return cachedScrollView
    }
    func restoreIfNeeded() {
        guard !basketMode, window?.isVisible == true, store.restoreScrollPending, !store.scanning, !restoringScroll,
              let scroll = fileScrollView, !bounds.isEmpty else { return }
        restoringScroll = true
        let project = store.selected, key = store.scrollStorageKey
        let offset = CGFloat(store.scrollOffset ?? 0)
        func apply() {
            let clip = scroll.contentView
            let maximum = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            clip.scroll(to: NSPoint(x: 0, y: min(maximum, max(0, offset))))
            scroll.reflectScrolledClipView(clip)
        }
        apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak scroll] in
            guard let self else { return }
            if self.store.selected == project && self.store.scrollStorageKey == key {
                if scroll != nil { apply() }
                self.store.restoreScrollPending = false
            }
            self.restoringScroll = false
            self.restoreIfNeeded()
        }
    }
    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        scrollWork?.cancel()
    }
    private var visibleItems: [(path: String, rect: NSRect)] {
        let viewport = convert(bounds, to: nil)
        return FileMarkerView.attached.allObjects.compactMap {
            guard $0.window === window, !$0.isHiddenOrHasHiddenAncestor else { return nil }
            let rect = $0.convert($0.bounds, to: nil)
            return rect.intersects(viewport) ? ($0.path, rect) : nil
        }
    }
    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.window == window, window?.isVisible == true else { return event }
        if event.type == .keyDown {
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "a", !(window?.firstResponder is NSTextView) {
                if basketMode { store.basketSelection = Set(store.basket.map { $0.id.uuidString }) } else { store.selectAll() }; return nil
            }
            return event
        }
        let point = event.locationInWindow
        if event.type == .leftMouseDown {
            guard convert(bounds, to: nil).contains(point), !store.moving else { return event }
            origin = point; draggingFiles = false
            let item = visibleItems.first { $0.rect.contains(point) }
            hitPath = item?.path
            pendingClick = nil
            if let path = hitPath {
                if selectedPaths.contains(path) && event.modifierFlags.intersection([.command, .shift]).isEmpty { pendingClick = path }
                else { select(path, modifiers: event.modifierFlags) }
            } else {
                initialSelection = event.modifierFlags.contains(.command) ? selectedPaths : []
                selectedPaths = initialSelection
                return nil
            }
        } else if event.type == .leftMouseDragged, let origin {
            guard hypot(point.x - origin.x, point.y - origin.y) > 4 else { return event }
            if let hitPath, !draggingFiles {
                if !selectedPaths.contains(hitPath) { select(hitPath) }
                let files: [URL]
                if basketMode {
                    draggedReferences = store.basket.filter { selectedPaths.contains($0.id.uuidString) }
                    files = draggedReferences.compactMap { reference in
                        guard store.connections.references[reference.id]?.url != nil else { return nil }
                        return store.resolveReference(reference)
                    }
                    if files.count < draggedReferences.count {
                        store.basketDragStatus = "暂存篮中有 \(draggedReferences.count - files.count) 项离线，已跳过。"
                    } else { store.basketDragStatus = nil }
                } else {
                    draggedProject = store.selected
                    let chosen = store.visible.filter { selectedPaths.contains($0.path) }
                    let validated = chosen.compactMap { asset -> (Asset, URL)? in
                        guard let url = store.url(for: asset), FileManager.default.isReadableFile(atPath: url.path) else { return nil }
                        return (asset, url)
                    }
                    files = validated.map { $0.1 }
                    draggedPaths = validated.filter { !$0.0.isDirectory }.map { $0.0.path }
                }
                guard !files.isEmpty else { return event }
                let local = convert(point, from: nil)
                let icon = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
                let items = files.enumerated().map { index, url -> NSDraggingItem in
                    let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                    item.setDraggingFrame(NSRect(x: local.x + CGFloat(index % 4) * 3, y: local.y, width: 40, height: 40), contents: icon)
                    return item
                }
                draggingFiles = true; pendingClick = nil
                beginDraggingSession(with: items, event: event, source: self)
                return nil
            } else if hitPath == nil {
                let rectangle = NSRect(x: min(origin.x, point.x), y: min(origin.y, point.y), width: abs(point.x-origin.x), height: abs(point.y-origin.y))
                selectedPaths = initialSelection.union(visibleItems.filter { $0.rect.intersects(rectangle) }.map(\.path))
                CATransaction.begin(); CATransaction.setDisableActions(true)
                marquee.path = CGPath(rect: convert(rectangle, from: nil), transform: nil)
                CATransaction.commit()
                return nil
            }
        } else if event.type == .leftMouseUp, origin != nil {
            if let pendingClick, !draggingFiles { select(pendingClick) }
            let wasMarquee = hitPath == nil
            resetGesture()
            if wasMarquee { return nil }
        }
        return event
    }
    private func resetGesture() {
        origin = nil; hitPath = nil; pendingClick = nil; draggingFiles = false
        marquee.path = nil
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .move] }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if !operation.isEmpty {
            if basketMode { store.recordUse(draggedReferences) }
            else if let draggedProject { store.recordDraggedPaths(draggedPaths, project: draggedProject, moved: operation.contains(.move)) }
        }
        draggedReferences = []
        draggedPaths = []
        draggedProject = nil
        resetGesture()
    }
    private func scheduleScrollSave() {
        guard !basketMode else { return }
        if store.cacheSettings.prewarmEnabled { store.schedulePrewarm() }
        scrollWork?.cancel()
        let project = store.selected, key = store.scrollStorageKey
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.store.selected == project, self.store.scrollStorageKey == key else { return }
            let viewport = self.convert(self.bounds, to: nil)
            let fullyVisible = self.visibleItems.filter { viewport.contains($0.rect) }
            let candidates = fullyVisible.isEmpty ? self.visibleItems : fullyVisible
            guard let top = candidates.max(by: { $0.rect.maxY < $1.rect.maxY }) else { return }
            self.store.rememberScroll(top.path, offset: self.fileScrollView.map { Double($0.contentView.bounds.origin.y) })
        }
        scrollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }
}
