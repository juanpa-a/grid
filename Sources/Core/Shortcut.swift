import Foundation

public struct Modifiers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = Modifiers(rawValue: 1)
    public static let option = Modifiers(rawValue: 2)
    public static let control = Modifiers(rawValue: 4)
    public static let shift = Modifiers(rawValue: 8)
}

/// A key combination written as text, such as "ctrl+l" or "f1".
public struct Shortcut: Equatable, Sendable {
    public let text: String
    public let key: Int
    public let modifiers: Modifiers

    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, let key = Self.keys[last] else { return nil }
        var modifiers: Modifiers = []
        for part in parts.dropLast() {
            switch part {
            case "cmd", "command": modifiers.insert(.command)
            case "opt", "option", "alt": modifiers.insert(.option)
            case "ctrl", "control": modifiers.insert(.control)
            case "shift": modifiers.insert(.shift)
            default: return nil
            }
        }
        self.text = text
        self.key = key
        self.modifiers = modifiers
    }

    /// Written as "none".
    public var isOff: Bool { key < 0 }

    /// Whether it can work everywhere without taking a key that people type with.
    var isSafe: Bool {
        !modifiers.subtracting(.shift).isEmpty || (1...12).contains { Self.keys["f\($0)"] == key }
    }

    /// Key codes name positions on the keyboard, not letters. These are the ones of a QWERTY layout.
    private static let keys: [String: Int] = [
        "none": -1,
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
        "tab": 48, "space": 49, "return": 36, "escape": 53, "delete": 51, "`": 50, "-": 27, "=": 24,
        "[": 33, "]": 30, "\\": 42, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111,
    ]
}

extension Shortcut: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let shortcut = Shortcut(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unknown shortcut \"\(text)\"")
        }
        self = shortcut
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
