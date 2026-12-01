import Foundation

/// Messages from the browser extension. Identical for Chrome (stdio) and Safari (appex).
public struct BridgeRequest: Codable, Equatable, Sendable {
    public var id: Int
    public var type: String
    public var texts: [String]?
    public var target: String?

    public init(id: Int, type: String, texts: [String]? = nil, target: String? = nil) {
        self.id = id
        self.type = type
        self.texts = texts
        self.target = target
    }
}

public struct BridgeResponse: Codable, Equatable, Sendable {
    public struct ErrorBody: Codable, Equatable, Sendable {
        public var code: String
        public var message: String
    }

    /// In-page shortcut for the web-page toggle, expressed with DOM `KeyboardEvent` fields.
    public struct PageHotkey: Codable, Equatable, Sendable {
        public var code: String
        public var alt: Bool
        public var ctrl: Bool
        public var meta: Bool
        public var shift: Bool
        public var label: String
    }

    public var id: Int
    public var ok: Bool
    public var translations: [String]?
    public var hotkey: PageHotkey?
    public var error: ErrorBody?

    public init(id: Int, translations: [String]) {
        self.id = id
        self.ok = true
        self.translations = translations
    }

    public init(id: Int, hotkey: PageHotkey?) {
        self.id = id
        self.ok = true
        self.hotkey = hotkey
    }

    public init(id: Int, code: String, message: String) {
        self.id = id
        self.ok = false
        self.error = ErrorBody(code: code, message: message)
    }
}

extension BridgeResponse.PageHotkey {
    public init?(_ hotkey: Hotkey) {
        guard let code = hotkey.domCode else { return nil }
        self.init(
            code: code, alt: hotkey.modifiers.contains(.option), ctrl: hotkey.modifiers.contains(.control),
            meta: hotkey.modifiers.contains(.command), shift: hotkey.modifiers.contains(.shift),
            label: hotkey.displayString)
    }
}
