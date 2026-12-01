import Foundation

/// A global shortcut: macOS virtual key code + modifier set.
public struct Hotkey: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Equatable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        public static let shift = Modifiers(rawValue: 1 << 3)
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let defaultSelection = Hotkey(keyCode: 2, modifiers: .option)  // ⌥D
    public static let defaultScreenshot = Hotkey(keyCode: 1, modifiers: .option)  // ⌥S
    public static let defaultWebPage = Hotkey(keyCode: 0, modifiers: .option)  // ⌥A

    /// A usable global shortcut needs at least one of ⌘ ⌥ ⌃ and a known key.
    public var isValid: Bool {
        !modifiers.intersection([.command, .option, .control]).isEmpty && Self.keyNames[keyCode] != nil
    }

    public var displayString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result + (Self.keyNames[keyCode] ?? "?")
    }

    /// `KeyboardEvent.code` for the web extension's in-page shortcut; nil for keys the web cannot express.
    public var domCode: String? {
        guard let name = Self.keyNames[keyCode] else { return nil }
        if name.count == 1, let scalar = name.unicodeScalars.first {
            if CharacterSet.uppercaseLetters.contains(scalar) { return "Key\(name)" }
            if CharacterSet.decimalDigits.contains(scalar) { return "Digit\(name)" }
        }
        return Self.domCodes[name]
    }

    static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
        35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M",
        47: ".", 50: "`", 49: "Space", 36: "↩", 48: "⇥",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12",
    ]

    static let domCodes: [String: String] = [
        "=": "Equal", "-": "Minus", "]": "BracketRight", "[": "BracketLeft", "'": "Quote", ";": "Semicolon",
        "\\": "Backslash", ",": "Comma", "/": "Slash", ".": "Period", "`": "Backquote", "Space": "Space",
        "↩": "Enter", "⇥": "Tab", "F1": "F1", "F2": "F2", "F3": "F3", "F4": "F4", "F5": "F5", "F6": "F6",
        "F7": "F7", "F8": "F8", "F9": "F9", "F10": "F10", "F11": "F11", "F12": "F12",
    ]
}
