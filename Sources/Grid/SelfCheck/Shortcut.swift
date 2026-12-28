#if DEBUG
import Foundation

struct Modifiers: OptionSet {
    let rawValue: UInt32
    static let command = Modifiers(rawValue: 1)
    static let option = Modifiers(rawValue: 2)
    static let control = Modifiers(rawValue: 4)
    static let shift = Modifiers(rawValue: 8)
}

/// A shortcut as Blood reads it, so the end-to-end check can press it.
struct Shortcut {
    let text: String
    let key: Int
    let modifiers: Modifiers

    init?(_ text: String) {
        var modifiers: UInt32 = 0
        let key = bytes(text) { grid_shortcut($0, $1, &modifiers) }
        // "none" is a valid way of having no shortcut.
        guard key >= 0 || text.lowercased() == "none" else { return nil }
        self.text = text
        self.key = Int(key)
        self.modifiers = Modifiers(rawValue: modifiers)
    }

    var isOff: Bool { key < 0 }
}

extension Config.Shortcuts {
    subscript(direction: Direction) -> Shortcut {
        let text = switch direction {
        case .left: left
        case .right: right
        case .up: up
        case .down: down
        }
        return Shortcut(text)!
    }

    var switcher: Shortcut { Shortcut(windows)! }
    var panel: [Shortcut] { overview.compactMap(Shortcut.init) }
}

extension Config {
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}
#endif
