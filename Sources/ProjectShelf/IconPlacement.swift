import Foundation
import CoreGraphics

// Keep the icon reachable after dragging or disconnecting an external display.
enum IconPlacement {
    static func expandedWindow(size: CGSize, icon: CGRect, screens: [CGRect]) -> CGRect {
        // Choose the display from the icon, rather than the window's stale position.
        let center = CGPoint(x: icon.midX, y: icon.midY)
        let screen = screens.first(where: { $0.contains(center) })
            ?? screens.min(by: { hypot($0.midX - center.x, $0.midY - center.y) < hypot($1.midX - center.x, $1.midY - center.y) })
        guard let screen else { return CGRect(x: icon.maxX - size.width, y: icon.maxY - size.height, width: size.width, height: size.height) }
        let fitted = CGSize(width: min(size.width, screen.width), height: min(size.height, screen.height))
        let x = center.x < screen.midX ? icon.minX : icon.maxX - fitted.width
        return constrained(CGRect(x: x, y: icon.maxY - fitted.height, width: fitted.width, height: fitted.height), screens: [screen])
    }

    static func attachment(icon: CGRect, window: CGRect) -> CGPoint {
        CGPoint(x: max(0, min(1, (icon.minX - window.minX) / max(1, window.width - icon.width))),
                y: max(0, min(1, (icon.minY - window.minY) / max(1, window.height - icon.height))))
    }

    static func collapsedIcon(window: CGRect, size: CGSize, attachment: CGPoint) -> CGRect {
        CGRect(x: window.minX + max(0, window.width - size.width) * attachment.x,
               y: window.minY + max(0, window.height - size.height) * attachment.y,
               width: size.width, height: size.height)
    }

    static func constrained(_ frame: CGRect, screens: [CGRect]) -> CGRect {
        guard !screens.isEmpty else { return frame }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = screens.max { a, b in
            let ia = frame.intersection(a), ib = frame.intersection(b)
            let aa = ia.isNull ? 0 : ia.width * ia.height
            let ab = ib.isNull ? 0 : ib.width * ib.height
            if aa != ab { return aa < ab }
            func distance(_ r: CGRect) -> CGFloat {
                let x = max(r.minX, min(center.x, r.maxX))
                let y = max(r.minY, min(center.y, r.maxY))
                return hypot(x - center.x, y - center.y)
            }
            return distance(a) > distance(b)
        }!
        return CGRect(x: max(screen.minX, min(frame.minX, screen.maxX - frame.width)),
                      y: max(screen.minY, min(frame.minY, screen.maxY - frame.height)),
                      width: frame.width, height: frame.height)
    }
}
