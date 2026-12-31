/// Which of a list of windows is chosen.
public enum Selection {
    /// Starts on the previous window, or on the first one when the frontmost app has no window here.
    public static func initial(count: Int, frontmostIsFirst: Bool, backward: Bool) -> Int {
        guard count > 1 else { return 0 }
        if backward { return count - 1 }
        return frontmostIsFirst ? 1 : 0
    }

    public static func step(_ index: Int, by delta: Int, count: Int, wraps: Bool) -> Int {
        guard count > 0 else { return 0 }
        let next = index + delta
        return wraps ? ((next % count) + count) % count : min(max(next, 0), count - 1)
    }
}
