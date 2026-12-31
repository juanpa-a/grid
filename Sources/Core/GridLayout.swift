import CoreGraphics
import Foundation

/// Rows of tiles with equal height and a width that follows the shape of what they show.
public struct GridLayout: Equatable, Sendable {
    public static let header: CGFloat = 26
    public static let inset: CGFloat = 8
    private static let gap: CGFloat = 6
    private static let margin: CGFloat = 16
    private static let trayHeight: CGFloat = 44
    /// Room for a name, a few apps and a button.
    private static let trayWidth: CGFloat = 440

    public private(set) var tiles: [CGRect] = []
    private(set) var rows: [Range<Int>] = []
    public private(set) var size: CGSize = .zero
    /// Height of the app icons under each preview.
    public private(set) var footer: CGFloat = 0
    /// A strip under all the tiles.
    public private(set) var tray: CGRect?

    /// Uses the largest preview that fits in `limit`. `badges` is how many app icons the fullest tile has.
    /// With 0 `columns` each row takes as many tiles as fit. Smaller than 50 points a preview says nothing, so
    /// past that it may not fit.
    public init(shapes: [CGSize], limit: CGSize, columns: Int = 0, badges: Int = 0, hasTray: Bool = false) {
        for height in stride(from: CGFloat(180), through: 50, by: -10) {
            place(shapes, height: height, maxWidth: limit.width, columns: columns, badges: badges, hasTray: hasTray)
            if size.height <= limit.height, size.width <= limit.width { break }
        }
    }

    private mutating func place(
        _ shapes: [CGSize], height: CGFloat, maxWidth: CGFloat, columns: Int, badges: Int, hasTray: Bool
    ) {
        let widths = shapes.map { shape -> CGFloat in
            let ratio = shape.height > 0 ? shape.width / shape.height : 1.6
            return (min(max(ratio, 0.8), 2) * height).rounded() + Self.inset * 2
        }
        footer = badges == 0 ? 0 : IconRows(count: badges, width: (widths.min() ?? 0) - Self.inset * 2).height + Self.inset
        let tileHeight = height + Self.header + Self.inset * 2 + footer

        rows = columns > 0
            ? stride(from: 0, to: widths.count, by: columns).map { $0..<min($0 + columns, widths.count) }
            : Self.balanced(widths, maxWidth - Self.margin * 2)

        let rowWidths = rows.map { row in
            widths[row].reduce(0, +) + CGFloat(row.count - 1) * Self.gap
        }
        let widest = rowWidths.max() ?? 0
        let content = max(widest, hasTray ? Self.trayWidth : 0)
        tiles = []
        var y = Self.margin
        for (row, rowWidth) in zip(rows, rowWidths) {
            // Fixed columns line up, even in a row that isn't full.
            var x = Self.margin + ((content - (columns > 0 ? widest : rowWidth)) / 2).rounded()
            for index in row {
                tiles.append(CGRect(x: x, y: y, width: widths[index], height: tileHeight))
                x += widths[index] + Self.gap
            }
            y += tileHeight + Self.gap
        }
        tray = hasTray ? CGRect(x: Self.margin, y: y, width: content, height: Self.trayHeight) : nil
        if hasTray { y += Self.trayHeight + Self.gap }
        size = CGSize(width: content + Self.margin * 2, height: y - Self.gap + Self.margin)
    }

    /// Narrows the rows while their number stays the same, so the last one isn't left almost empty.
    private static func balanced(_ widths: [CGFloat], _ limit: CGFloat) -> [Range<Int>] {
        var usable = limit
        var rows = split(widths, usable)
        while usable - 20 > widths.max() ?? 0 {
            let narrower = split(widths, usable - 20)
            guard narrower.count == rows.count else { break }
            rows = narrower
            usable -= 20
        }
        return rows
    }

    private static func split(_ widths: [CGFloat], _ usable: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var width: CGFloat = 0
        for (index, tile) in widths.enumerated() {
            if index > start, width + gap + tile > usable {
                rows.append(start..<index)
                start = index
                width = 0
            }
            width += (index > start ? gap : 0) + tile
        }
        if !widths.isEmpty { rows.append(start..<widths.count) }
        return rows
    }

    /// The tile above or below, by horizontal distance.
    public func moveRow(from index: Int, by delta: Int) -> Int {
        guard tiles.indices.contains(index),
              let current = rows.firstIndex(where: { $0.contains(index) }) else { return index }
        let target = current + delta
        guard rows.indices.contains(target) else { return index }
        let x = tiles[index].midX
        return rows[target].min { abs(tiles[$0].midX - x) < abs(tiles[$1].midX - x) } ?? index
    }

    public func index(at point: CGPoint) -> Int? {
        tiles.firstIndex { $0.contains(point) }
    }
}

/// App icons side by side, in as many rows as they need.
public struct IconRows: Equatable, Sendable {
    public static let side: CGFloat = 28
    private static let gap: CGFloat = 4
    private static let step = side + gap

    public let height: CGFloat
    private let count: Int
    public let perRow: Int

    public init(count: Int, width: CGFloat) {
        self.count = count
        perRow = max(1, Int((width + Self.gap) / Self.step))
        height = max(0, CGFloat((count + perRow - 1) / perRow) * Self.step - Self.gap)
    }

    public func frame(of index: Int) -> CGRect {
        CGRect(
            x: CGFloat(index % perRow) * Self.step, y: CGFloat(index / perRow) * Self.step, width: Self.side, height: Self.side
        )
    }

    /// The space between two icons belongs to them, so there is nowhere to miss.
    public func index(at point: CGPoint) -> Int? {
        (0..<count).first { frame(of: $0).insetBy(dx: -Self.gap / 2, dy: -Self.gap / 2).contains(point) }
    }
}
