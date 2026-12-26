public enum Direction: CaseIterable, Sendable {
    case left, right, up, down

    public var opposite: Direction {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }
}
