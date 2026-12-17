import CoreGraphics

/// Pure placement math for the HUD pill (unit-tested).
public enum NotchGeometry {
    public static let panelWidth: CGFloat = 110
    public static let maxPillHeight: CGFloat = 28
    public static let minPillHeight: CGFloat = 20
    public static let fallbackPillHeight: CGFloat = 26
    /// Gap between the camera housing and the pill.
    public static let notchGap: CGFloat = 6
    /// Distance from the top edge on notchless displays.
    public static let topMargin: CGFloat = 4

    public enum Anchor: Sendable, Equatable {
        /// Immediately right of the camera cutout, pill left-aligned in the panel.
        case besideNotch
        /// Top-center of the screen, pill centered in the panel.
        case topCenter
    }

    public struct Layout: Sendable, Equatable {
        public let frame: CGRect
        public let pillHeight: CGFloat
        public let anchor: Anchor
    }

    /// - Parameters:
    ///   - screenFrame: `NSScreen.frame` (global Cocoa coordinates).
    ///   - auxiliaryTopRightArea: `NSScreen.auxiliaryTopRightArea`; non-nil on notched displays.
    public static func layout(screenFrame: CGRect,
                              auxiliaryTopRightArea: CGRect?,
                              panelWidth: CGFloat = panelWidth) -> Layout {
        if let rawArea = auxiliaryTopRightArea, rawArea.width > 0, rawArea.height > 0 {
            let area = globalRect(rawArea, in: screenFrame)
            let pillHeight = min(max(area.height - 6, minPillHeight), maxPillHeight)
            let width = min(panelWidth, max(area.width - notchGap, pillHeight))
            let frame = CGRect(
                x: area.minX + notchGap,
                y: area.minY + (area.height - pillHeight) / 2,
                width: width,
                height: pillHeight
            )
            return Layout(frame: frame.integral(keepingSize: true), pillHeight: pillHeight, anchor: .besideNotch)
        }

        let pillHeight = fallbackPillHeight
        let frame = CGRect(
            x: screenFrame.midX - panelWidth / 2,
            y: screenFrame.maxY - pillHeight - topMargin,
            width: panelWidth,
            height: pillHeight
        )
        return Layout(frame: frame.integral(keepingSize: true), pillHeight: pillHeight, anchor: .topCenter)
    }

    /// The auxiliary areas are documented in screen coordinates; guard against
    /// a screen-local rect on secondary displays by offsetting when it does not
    /// lie within the screen frame.
    static func globalRect(_ area: CGRect, in screenFrame: CGRect) -> CGRect {
        if screenFrame.insetBy(dx: -1, dy: -1).contains(area) { return area }
        return area.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
    }
}

private extension CGRect {
    /// Rounds the origin to whole points without changing the size.
    func integral(keepingSize: Bool) -> CGRect {
        CGRect(x: origin.x.rounded(), y: origin.y.rounded(), width: width, height: height)
    }
}
