import Foundation

/// Visual recipe for the translation popup's Liquid Glass surface.
public struct PopupStyle: Codable, Equatable, Sendable {
    public enum Material: String, Codable, CaseIterable, Sendable {
        case regular, clear
        public var displayName: String { self == .regular ? "标准玻璃" : "通透玻璃" }
    }

    public enum Scheme: String, Codable, CaseIterable, Sendable {
        case system, light, dark
        public var displayName: String {
            switch self {
            case .system: "跟随系统"
            case .light: "浅色"
            case .dark: "深色"
            }
        }
    }

    public var material: Material
    public var scheme: Scheme
    /// `#RRGGBB`; nil = untinted system glass.
    public var tintHex: String?
    /// Second color of the card's diagonal gradient; nil = a uniform tint.
    public var gradientHex: String?
    /// 0...1 strength of the tint over the glass.
    public var tintOpacity: Double

    public init(
        material: Material = .regular, scheme: Scheme = .system, tintHex: String? = nil, gradientHex: String? = nil,
        tintOpacity: Double = 0.3
    ) {
        self.material = material
        self.scheme = scheme
        self.tintHex = tintHex
        self.gradientHex = gradientHex
        self.tintOpacity = tintOpacity
    }

    /// RGB components 0...1 of the tint, nil when untinted or malformed.
    public var tintRGB: (red: Double, green: Double, blue: Double)? {
        guard let tintHex else { return nil }
        return Self.rgb(fromHex: tintHex)
    }

    public static func rgb(fromHex hex: String) -> (red: Double, green: Double, blue: Double)? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    public static func hex(red: Double, green: Double, blue: Double) -> String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}

public struct PopupPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let style: PopupStyle

    /// The default is the plain macOS Liquid Glass; the rest are Raycast-flavoured looks.
    public static let all: [PopupPreset] = [
        .init(id: "system", name: "系统玻璃", style: .init()),
        .init(id: "clear", name: "通透", style: .init(material: .clear)),
        .init(id: "raycast-dark", name: "Raycast 深色", style: .init(scheme: .dark, tintHex: "#2A1B3D", gradientHex: "#0E1220", tintOpacity: 0.62)),
        .init(id: "raycast-light", name: "Raycast 浅色", style: .init(scheme: .light, tintHex: "#FFFFFF", tintOpacity: 0.5)),
        .init(id: "sunrise", name: "日出", style: .init(scheme: .light, tintHex: "#FF9F43", gradientHex: "#FF6363", tintOpacity: 0.42)),
        .init(id: "banana", name: "香蕉", style: .init(scheme: .light, tintHex: "#FFE566", gradientHex: "#FFB020", tintOpacity: 0.45)),
        .init(id: "ocean", name: "深海", style: .init(scheme: .dark, tintHex: "#0A84FF", gradientHex: "#0B3D6B", tintOpacity: 0.5)),
        .init(id: "aurora", name: "极光", style: .init(scheme: .dark, tintHex: "#BF5AF2", gradientHex: "#2E6BFF", tintOpacity: 0.48)),
        .init(id: "rose", name: "玫瑰", style: .init(scheme: .light, tintHex: "#FF78C0", gradientHex: "#FFB199", tintOpacity: 0.42)),
        .init(id: "forest", name: "森林", style: .init(scheme: .dark, tintHex: "#30D158", gradientHex: "#0F5C4A", tintOpacity: 0.45)),
        .init(id: "graphite", name: "石墨", style: .init(scheme: .dark, tintHex: "#3A3A3C", tintOpacity: 0.6)),
    ]

    public static let defaultID = "system"
    public static let customID = "custom"
}

public struct PopupAppearance: Codable, Equatable, Sendable {
    /// A `PopupPreset.id`, or `PopupPreset.customID` to use `custom`.
    public var presetID: String
    public var custom: PopupStyle

    /// Swatches offered for the custom tint.
    public static let palette: [String] = [
        "#FF6363", "#FF9F43", "#FFD60A", "#59D499", "#5AC8FA", "#0A84FF", "#BF5AF2", "#FF78C0", "#8E8E93",
    ]

    public init(
        presetID: String = PopupPreset.defaultID,
        custom: PopupStyle = .init(tintHex: "#5AC8FA", gradientHex: "#BF5AF2", tintOpacity: 0.4)
    ) {
        self.presetID = presetID
        self.custom = custom
    }

    public var style: PopupStyle {
        if presetID == PopupPreset.customID { return custom }
        return PopupPreset.all.first { $0.id == presetID }?.style ?? PopupPreset.all[0].style
    }
}
