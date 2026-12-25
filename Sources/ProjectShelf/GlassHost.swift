import AppKit

// A single material covers the whole window. Only the content is inset below
// the native traffic lights; the title-bar strip remains part of the same surface.
@MainActor private final class WindowSurfaceContent: NSView {
    let hosted: NSView
    let dragStrip = WindowDragStrip()
    var titleBarHeight: CGFloat = 28
    init(hosted: NSView, titleBarHeight: CGFloat) {
        self.hosted = hosted
        self.titleBarHeight = titleBarHeight
        super.init(frame: hosted.frame)
        addSubview(hosted)
        addSubview(dragStrip)
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func layout() {
        super.layout()
        let inset = min(titleBarHeight, bounds.height)
        hosted.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - inset)
        dragStrip.frame = NSRect(x: 0, y: bounds.height - inset, width: bounds.width, height: inset)
    }
}

@MainActor private final class WindowDragStrip: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

@MainActor final class GlassHost: NSView {
    private let surface: WindowSurfaceContent
    private var effect: NSView?
    private var appliedMaterial: InterfaceMaterial?
    init(hosted: NSView, titleBarHeight: CGFloat = 28) {
        self.surface = WindowSurfaceContent(hosted: hosted, titleBarHeight: titleBarHeight)
        super.init(frame: hosted.frame)
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    static var nativeGlassAvailable: Bool { NSClassFromString("NSGlassEffectView") != nil }
    func apply(_ options: AppearanceOptions) {
        guard appliedMaterial != options.material else { return }
        appliedMaterial = options.material
        let responder = window?.firstResponder
        defer { if let responder, window?.firstResponder !== responder { window?.makeFirstResponder(responder) } }
        if let effect, Self.nativeGlassAvailable && effect.className == "NSGlassEffectView" {
            effect.setValue(nil, forKey: "contentView")
        }
        surface.removeFromSuperview()
        effect?.removeFromSuperview()
        effect = nil
        surface.frame = bounds
        surface.needsLayout = true
        if options.material == .liquidGlass {
            let background: NSView
            // The build SDK predates macOS 26. Resolve the public AppKit class at runtime.
            if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
                let glass = glassClass.init(frame: bounds)
                glass.setValue(18.0, forKey: "cornerRadius")
                glass.setValue(surface, forKey: "contentView")
                background = glass
            } else {
                let blur = NSVisualEffectView(frame: bounds)
                blur.material = .hudWindow
                blur.state = .active
                blur.blendingMode = .behindWindow
                blur.wantsLayer = true
                blur.layer?.cornerRadius = 18
                blur.layer?.masksToBounds = true
                blur.addSubview(surface)
                background = blur
            }
            background.autoresizingMask = [.width, .height]
            addSubview(background)
            effect = background
        } else { addSubview(surface) }
    }
}
