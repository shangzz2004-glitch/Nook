import AppKit
import SwiftUI

// SwiftUI menus use native buttons whose focus ring is separate from the
// SwiftUI focus effect. Keep their keyboard behavior, without the blue outline.
@MainActor final class ShelfHostingView<Content: View>: NSHostingView<Content> {
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        removeButtonFocusRings(in: subview)
    }

    private func removeButtonFocusRings(in view: NSView) {
        if let button = view as? NSButton { button.focusRingType = .none }
        for child in view.subviews { removeButtonFocusRings(in: child) }
    }
}
