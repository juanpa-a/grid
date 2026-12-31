import CoreGraphics

/// A place and size for a window. The names are the ones used in the config file.
public enum WindowAction: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf, centerHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird
    case firstTwoThirds, centerTwoThirds, lastTwoThirds
    case maximize, almostMaximize, maximizeHeight, maximizeWidth
    case reasonableSize, center, restore

    /// Where a window that is now at `window` goes in `area`, the part of the screen without the menu bar and
    /// the Dock. Both have their origin at the top left. Nothing for `restore`, which depends on what was done before.
    public func frame(for window: CGRect, in area: CGRect) -> CGRect? {
        func part(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            // The edges are rounded, not the sizes, so windows side by side leave no gap.
            let left = (area.minX + area.width * x).rounded(), top = (area.minY + area.height * y).rounded()
            let right = (area.minX + area.width * (x + width)).rounded()
            let bottom = (area.minY + area.height * (y + height)).rounded()
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
        let third: CGFloat = 1 / 3
        switch self {
        case .leftHalf: return part(0, 0, 0.5, 1)
        case .rightHalf: return part(0.5, 0, 0.5, 1)
        case .topHalf: return part(0, 0, 1, 0.5)
        case .bottomHalf: return part(0, 0.5, 1, 0.5)
        case .centerHalf: return part(0.25, 0, 0.5, 1)
        case .topLeft: return part(0, 0, 0.5, 0.5)
        case .topRight: return part(0.5, 0, 0.5, 0.5)
        case .bottomLeft: return part(0, 0.5, 0.5, 0.5)
        case .bottomRight: return part(0.5, 0.5, 0.5, 0.5)
        case .firstThird: return part(0, 0, third, 1)
        case .centerThird: return part(third, 0, third, 1)
        case .lastThird: return part(third * 2, 0, third, 1)
        case .firstTwoThirds: return part(0, 0, third * 2, 1)
        case .centerTwoThirds: return part(third / 2, 0, third * 2, 1)
        case .lastTwoThirds: return part(third, 0, third * 2, 1)
        case .maximize: return part(0, 0, 1, 1)
        case .almostMaximize: return part(0.05, 0.05, 0.9, 0.9)
        case .maximizeHeight:
            return Self.keep(CGRect(x: window.minX, y: area.minY, width: window.width, height: area.height), in: area)
        case .maximizeWidth:
            return Self.keep(CGRect(x: area.minX, y: window.minY, width: area.width, height: window.height), in: area)
        case .reasonableSize:
            // The size Raycast gives it.
            let size = CGSize(width: min(area.width * 0.6, 1025).rounded(), height: min(area.height * 0.6, 900).rounded())
            return WindowAction.center.frame(for: CGRect(origin: .zero, size: size), in: area)
        case .center:
            let x = (area.midX - window.width / 2).rounded(), y = (area.midY - window.height / 2).rounded()
            return Self.keep(CGRect(origin: CGPoint(x: x, y: y), size: window.size), in: area)
        case .restore: return nil
        }
    }

    /// Moves a window inside `area` without changing its size. Some have a minimum size, larger than their place.
    /// If it doesn't fit, its top left corner, where the buttons are, is what stays in view.
    public static func keep(_ window: CGRect, in area: CGRect) -> CGRect {
        CGRect(
            x: max(min(window.minX, area.maxX - window.width), area.minX),
            y: max(min(window.minY, area.maxY - window.height), area.minY),
            width: window.width, height: window.height
        )
    }

    /// The area with most of the window, or the first one if it is out of all of them.
    public static func area(for window: CGRect, among areas: [CGRect]) -> CGRect? {
        func shared(_ area: CGRect) -> CGFloat {
            let common = area.intersection(window)
            return common.isNull ? 0 : common.width * common.height
        }
        return areas.reduce(nil) { best, area in
            guard let best else { return area }
            return shared(area) > shared(best) ? area : best
        }
    }
}
