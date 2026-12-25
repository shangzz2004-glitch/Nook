import AppKit
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let environment = ProcessInfo.processInfo.environment
    private lazy var defaults: UserDefaults = {
        guard let suite = environment["NOOK_DEFAULTS_SUITE"], !suite.isEmpty else { return .standard }
        guard let isolated = UserDefaults(suiteName: suite) else {
            preconditionFailure("Unable to open NOOK_DEFAULTS_SUITE")
        }
        return isolated
    }()
    var panel: NSPanel!
    var iconPanel: NSPanel?
    var settingsPanel: NSPanel?
    var basketPanel: NSPanel?
    var hotKey: GlobalHotKey?
    var lastSummon = Date.distantPast
    var hosting: NSHostingView<AnyView>!
    var glassHost: GlassHost!
    var settingsHost: GlassHost?
    var basketHost: GlassHost?
    var store: Store!
    var status: NSStatusItem!
    var screenObserver: NSObjectProtocol?
    let windowTransition = WindowTransition()
    var iconAttachment = CGPoint(x: 1, y: 1)
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        let directory = environment["NOOK_DATA_DIR"].map { path in
            precondition(!path.isEmpty, "NOOK_DATA_DIR must be a nonempty path")
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        store = Store(directory: directory)
        ShelfTheme.preferences = store.appearance
        if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            NSApp.applicationIconImage = NSImage(contentsOf: icon)
        }
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: store.windowSize), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Nook"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.backgroundColor = NSColor(srgbRed: 246/255, green: 244/255, blue: 239/255, alpha: 1)
        panel.appearance = NSAppearance(named: .aqua)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = store.floating ? .floating : .normal
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hosting = ShelfHostingView(rootView: AnyView(MainView(store: store)))
        hosting.frame = NSRect(origin: .zero, size: store.windowSize)
        glassHost = GlassHost(hosted: hosting)
        panel.contentView = glassHost
        applyAppearance()
        store.onAppearanceChange = { [weak self] in self?.applyAppearance() }
        store.onSettings = { [weak self] in self?.settings() }
        store.onBasket = { [weak self] in self?.basket() }
        store.onPreviewURL = { Preview.shared.show($0) }
        if environment["NOOK_DISABLE_HOTKEY"] != "1" {
            hotKey = GlobalHotKey { [weak self] in self?.summon() }
            store.onBehaviorChange = { [weak self] in self?.configureHotKey() }
            configureHotKey()
        }
        // Content bounds exclude the title bar, keeping the footer inside the minimum window size.
        panel.contentMinSize = NSSize(width: 320, height: 320)
        store.panel = panel
        store.onCollapse = { [weak self] in self?.collapse() }
        panel.center()
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于Nook", action: #selector(about), keyEquivalent: "")
        appMenu.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "关联项目文件夹…", action: #selector(add), keyEquivalent: "o")
        appMenu.addItem(withTitle: "快速呼出", action: #selector(summon), keyEquivalent: "")
        appMenu.addItem(withTitle: "素材暂存篮", action: #selector(basket), keyEquivalent: "b")
        appMenu.addItem(withTitle: "显示素材架", action: #selector(show), keyEquivalent: "1")
        let collapseItem = appMenu.addItem(withTitle: "收起为悬浮图标", action: #selector(collapse), keyEquivalent: "m")
        collapseItem.keyEquivalentModifierMask = [.command, .shift]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        editItem.title = "编辑"
        let editMenu = NSMenu(title: "编辑")
        for (title, selector, key) in [("撤销", #selector(undoFiles), "z"), ("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"), ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")] {
            editMenu.addItem(withTitle: title, action: selector, keyEquivalent: key)
        }
        editItem.submenu = editMenu
        main.addItem(editItem)
        NSApp.mainMenu = main
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: "Nook")
        let statusMenu = NSMenu()
        statusMenu.addItem(withTitle: "显示素材架", action: #selector(show), keyEquivalent: "")
        statusMenu.addItem(withTitle: "收起为悬浮图标", action: #selector(collapse), keyEquivalent: "")
        statusMenu.addItem(withTitle: "关联项目文件夹…", action: #selector(add), keyEquivalent: "")
        statusMenu.addItem(withTitle: "快速呼出", action: #selector(summon), keyEquivalent: "")
        statusMenu.addItem(withTitle: "素材暂存篮", action: #selector(basket), keyEquivalent: "")
        statusMenu.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: "")
        statusMenu.addItem(.separator())
        statusMenu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        status.menu = statusMenu
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.keepIconVisible() }
        }
        if defaults.bool(forKey: "floatingIconCollapsed") { collapse() }
        else { show() }
    }
    @MainActor func applyAppearance() {
        ShelfTheme.preferences = store.appearance
        style(panel, host: glassHost)
        if let settingsPanel, let settingsHost { style(settingsPanel, host: settingsHost) }
        if let basketPanel, let basketHost { style(basketPanel, host: basketHost) }
    }
    @MainActor func style(_ window: NSPanel, host: GlassHost) {
        window.titlebarAppearsTransparent = true
        window.isOpaque = !ShelfTheme.isGlass
        window.backgroundColor = ShelfTheme.isGlass ? .clear : NSColor(ShelfTheme.baseCanvas)
        host.apply(store.appearance)
    }
    @MainActor @objc func settings() {
        if settingsPanel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 536, height: 466), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Nook 设置"
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            window.appearance = NSAppearance(named: .aqua)
            let content = ShelfHostingView(rootView: SettingsView(store: store))
            content.frame = NSRect(origin: .zero, size: window.frame.size)
            let host = GlassHost(hosted: content, titleBarHeight: 0)
            window.contentView = host
            settingsHost = host
            style(window, host: host)
            window.center()
            settingsPanel = window
        }
        settingsPanel?.makeKeyAndOrderFront(nil)
        // Opening settings should not focus the first palette as if it were selected.
        // Keyboard navigation can still move focus to controls with Tab.
        settingsPanel?.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @MainActor func configureHotKey() {
        let result = hotKey?.register(store.behavior.shortcut) ?? -1
        store.shortcutError = result == 0 ? nil : "快捷键未能启用（\(result)），可能已被其他应用占用，请换一个组合。"
    }
    @MainActor @objc func summon() {
        guard !windowTransition.isRunning, Date().timeIntervalSince(lastSummon) > 0.35 else { return }
        lastSummon = Date()
        if panel.isKeyWindow && NSApp.isActive { collapse(); return }
        if store.behavior.nearCursor {
            ensureIconPanel()
            if let iconPanel {
                let mouse = NSEvent.mouseLocation
                iconPanel.setFrameOrigin(NSPoint(x: mouse.x - 30, y: mouse.y - 30))
                keepIconVisible()
                let target = IconPlacement.expandedWindow(size: panel.frame.size, icon: iconPanel.frame, screens: NSScreen.screens.map(\.visibleFrame))
                panel.setFrame(target, display: false)
                iconAttachment = IconPlacement.attachment(icon: iconPanel.frame, window: target)
            }
        }
        show()
    }
    @MainActor @objc func basket() {
        if basketPanel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 490), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Nook · 素材暂存篮"
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.appearance = NSAppearance(named: .aqua)
            window.contentMinSize = NSSize(width: 360, height: 320)
            let content = ShelfHostingView(rootView: BasketView(store: store))
            content.frame = NSRect(origin: .zero, size: window.frame.size)
            let host = GlassHost(hosted: content, titleBarHeight: 0)
            window.contentView = host
            basketHost = host
            style(window, host: host)
            window.center()
            basketPanel = window
        }
        basketPanel?.makeKeyAndOrderFront(nil)
        basketPanel?.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @MainActor @objc func add() { show(); store.addProject() }
    @MainActor @objc func show() {
        guard !windowTransition.isRunning else { return }
        defaults.set(false, forKey: "floatingIconCollapsed")
        let reveal = { [weak self] in
            guard let self else { return }
            self.iconPanel?.orderOut(nil)
            self.panel.makeKeyAndOrderFront(nil)
            self.panel.makeFirstResponder(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        if let iconPanel, iconPanel.isVisible {
            keepIconVisible()
            let target = IconPlacement.expandedWindow(size: panel.frame.size, icon: iconPanel.frame, screens: NSScreen.screens.map(\.visibleFrame))
            panel.setFrame(target, display: false)
            iconAttachment = IconPlacement.attachment(icon: iconPanel.frame, window: target)
            windowTransition.run(panel: panel, icon: iconPanel, expanding: true, completion: reveal)
        } else { reveal() }
    }
    @MainActor func ensureIconPanel() {
        if iconPanel == nil {
            let icon = NSPanel(contentRect: NSRect(x: panel.frame.maxX - 60, y: panel.frame.maxY - 60, width: 60, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            icon.title = "Nook悬浮图标"
            icon.isOpaque = false
            icon.backgroundColor = .clear
            icon.hasShadow = false
            icon.level = .floating
            icon.hidesOnDeactivate = false
            icon.isReleasedWhenClosed = false
            icon.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = FloatingIconView(frame: NSRect(x: 0, y: 0, width: 60, height: 60))
            view.onExpand = { [weak self] in self?.show() }
            view.onMoved = { [weak self] in self?.keepIconVisible() }
            icon.contentView = view
            if let saved = defaults.string(forKey: "floatingIconOrigin") {
                icon.setFrameOrigin(NSPointFromString(saved))
            }
            iconPanel = icon
        }
    }
    @MainActor @objc func collapse() {
        guard !windowTransition.isRunning else { return }
        ensureIconPanel()
        if panel.isVisible, let iconPanel {
            iconPanel.setFrame(IconPlacement.collapsedIcon(window: panel.frame, size: iconPanel.frame.size, attachment: iconAttachment), display: false)
        }
        keepIconVisible()
        defaults.set(true, forKey: "floatingIconCollapsed")
        if panel.isVisible, let iconPanel {
            windowTransition.run(panel: panel, icon: iconPanel, expanding: false) { [weak self] in
                self?.panel.orderOut(nil)
                self?.iconPanel?.orderFrontRegardless()
            }
        } else {
            panel.orderOut(nil)
            iconPanel?.orderFrontRegardless()
        }
    }
    @MainActor func keepIconVisible() {
        guard let iconPanel else { return }
        let frame = IconPlacement.constrained(iconPanel.frame, screens: NSScreen.screens.map(\.visibleFrame))
        iconPanel.setFrame(frame, display: true)
        defaults.set(NSStringFromPoint(frame.origin), forKey: "floatingIconOrigin")
    }
    @MainActor @objc func undoFiles() {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView { text.undoManager?.undo() }
        else { store.undoLastOperation() }
    }
    @MainActor @objc func about() {
        let info = Bundle.main.infoDictionary ?? [:]
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "Nook",
            .credits: NSAttributedString(string: "本地项目素材管理。关联已有目录，支持移动硬盘自动重连和置顶悬浮小窗。")
        ]
        options[.applicationVersion] = info["CFBundleShortVersionString"]
        options[.version] = info["CFBundleVersion"]
        NSApp.orderFrontStandardAboutPanel(options: options)
    }
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        Task {
            while store.moving { try? await Task.sleep(for: .milliseconds(25)) }
            await store.shutdownAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    @MainActor func applicationWillTerminate(_ notification: Notification) {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        hotKey = nil
        store?.shutdown()
    }
    @MainActor func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Activating a collapsed app must not expand it while the user is dragging its icon.
        if iconPanel?.isVisible == true { return false }
        show()
        return true
    }
}
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
