import AppKit
import QuartzCore

/// Animate the live window only. A bitmap cannot preserve the backdrop of native
/// glass, so swapping a snapshot for the live window causes a visible white flash.
@MainActor final class WindowTransition {
    private(set) var isRunning = false

    func run(panel: NSPanel, icon: NSPanel, expanding: Bool, completion: @escaping () -> Void) {
        guard !isRunning else { return }
        isRunning = true
        let restingFrame = panel.frame
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let offset: CGFloat = reduceMotion ? 0 : 7
        let nearbyFrame = restingFrame.offsetBy(dx: 0, dy: -offset)
        panel.animationBehavior = .none
        icon.animationBehavior = .none
        if expanding {
            panel.alphaValue = 0
            panel.setFrame(nearbyFrame, display: false)
            panel.contentView?.layoutSubtreeIfNeeded()
            // Commit the live surface before fading it in, without a screenshot handoff.
            panel.orderFrontRegardless()
            panel.displayIfNeeded()
            icon.alphaValue = 1
        } else {
            icon.alphaValue = 0
            icon.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.12 : (expanding ? 0.20 : 0.16)
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.70, 0.25, 1)
            panel.animator().setFrame(expanding ? restingFrame : nearbyFrame, display: true)
            panel.animator().alphaValue = expanding ? 1 : 0
            icon.animator().alphaValue = expanding ? 0 : 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Hide first on collapse; restoring alpha while visible would flash the panel.
                if !expanding { panel.orderOut(nil) }
                panel.setFrame(restingFrame, display: false)
                panel.alphaValue = 1
                completion()
                icon.alphaValue = 1
                self?.isRunning = false
            }
        }
    }
}
