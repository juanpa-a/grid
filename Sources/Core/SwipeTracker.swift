import CoreGraphics
import Foundation

/// Recognizes a swipe from the average position of the fingers on the trackpad.
public struct SwipeTracker: Sendable {
    /// How far to swipe, as a fraction of the trackpad.
    static let distance: CGFloat = 0.15
    private static let pause: TimeInterval = 0.3

    public let fingers: Int
    /// Off when macOS already uses those fingers to go up and down.
    public var takesVertical = true
    private var start: CGPoint?
    private var last: TimeInterval = 0
    /// One swipe, one switch: nothing else happens until every finger is lifted.
    private var isDone = false

    public init(fingers: Int) { self.fingers = fingers }

    public mutating func update(_ touches: [CGPoint], at time: TimeInterval) -> Direction? {
        if touches.isEmpty || time - last > Self.pause {
            start = nil
            isDone = false
        }
        last = time
        // Another finger means another gesture, such as the system's own with four.
        if touches.count > fingers { isDone = true }
        guard touches.count == fingers, fingers > 0, !isDone else {
            start = nil
            return nil
        }

        let count = CGFloat(touches.count)
        let center = CGPoint(x: touches.map(\.x).reduce(0, +) / count, y: touches.map(\.y).reduce(0, +) / count)
        guard let start else {
            start = center
            return nil
        }
        let x = center.x - start.x
        let y = center.y - start.y
        if abs(x) >= Self.distance, abs(x) > abs(y) * 1.5 {
            isDone = true
            return x < 0 ? .left : .right
        }
        if takesVertical, abs(y) >= Self.distance, abs(y) > abs(x) * 1.5 {
            isDone = true
            return y < 0 ? .down : .up
        }
        return nil
    }
}
