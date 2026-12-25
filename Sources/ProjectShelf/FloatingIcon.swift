import AppKit


final class FloatingIconView: NSView {
    var onExpand: (() -> Void)?
    var onMoved: (() -> Void)?
    private var mouseOrigin = NSPoint.zero
    private var windowOrigin = NSPoint.zero
    private var dragged = false
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "Nook · 点击展开，拖动调整位置"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("展开Nook")
        setAccessibilityHelp("点击恢复素材窗口，拖动可以移动悬浮图标。")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func draw(_ dirtyRect: NSRect) {
        let icon = NSApp.applicationIconImage
        icon?.draw(in: bounds.insetBy(dx: 1, dy: 1), from: .zero, operation: .sourceOver, fraction: 1)
    }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        mouseOrigin = window.convertPoint(toScreen: event.locationInWindow)
        windowOrigin = window.frame.origin
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let mouse = window.convertPoint(toScreen: event.locationInWindow)
        let dx = mouse.x - mouseOrigin.x, dy = mouse.y - mouseOrigin.y
        if hypot(dx, dy) >= 4 { dragged = true }
        if dragged { window.setFrameOrigin(NSPoint(x: windowOrigin.x + dx, y: windowOrigin.y + dy)) }
    }
    override func mouseUp(with event: NSEvent) {
        if dragged { onMoved?() }
        else { onExpand?() }
    }
    override func accessibilityPerformPress() -> Bool { onExpand?(); return true }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let expand = menu.addItem(withTitle: "展开Nook", action: #selector(expand), keyEquivalent: "")
        expand.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出Nook", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }
    @objc private func expand() { onExpand?() }
}
