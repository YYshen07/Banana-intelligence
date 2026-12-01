import BananaCore
import SwiftUI

/// Popup look: preset glass styles plus a custom tint palette.
struct AppearanceSection: View {
    @Binding var appearance: PopupAppearance

    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    var body: some View {
        Section {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(PopupPreset.all) { preset in
                    swatch(name: preset.name, style: preset.style, selected: appearance.presetID == preset.id) {
                        appearance.presetID = preset.id
                    }
                }
                swatch(name: "自定义", style: appearance.custom, selected: isCustom) {
                    appearance.presetID = PopupPreset.customID
                }
            }
            .padding(.vertical, 4)

            if isCustom { customControls }
        } header: {
            Text("浮窗外观")
        }
    }

    private var isCustom: Bool { appearance.presetID == PopupPreset.customID }

    private func swatch(name: String, style: PopupStyle, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    LinearGradient(
                        colors: [.orange, .pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text("译")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 58, height: 30)
                        .glassEffect(style.glass, in: .rect(cornerRadius: 9))
                        .environment(\.colorScheme, style.colorScheme ?? .light)
                }
                .frame(height: 48)
                .clipShape(.rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5)
                }
                Text(name).font(.caption).foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var customControls: some View {
        LabeledContent("调色盘") {
            HStack(spacing: 8) {
                ForEach(PopupAppearance.palette, id: \.self) { hex in
                    let selected = appearance.custom.tintHex == hex
                    Button {
                        appearance.custom.tintHex = hex
                    } label: {
                        Circle()
                            .fill(color(hex))
                            .frame(width: 20, height: 20)
                            .overlay { Circle().strokeBorder(.primary.opacity(selected ? 0.9 : 0), lineWidth: 2) }
                    }
                    .buttonStyle(.plain)
                }
                ColorPicker("", selection: customColor, supportsOpacity: false).labelsHidden()
                Button("无") { appearance.custom.tintHex = nil }.controlSize(.small)
            }
        }
        LabeledContent("着色强度") {
            Slider(value: $appearance.custom.tintOpacity, in: 0.05...0.8)
                .frame(width: 220)
                .disabled(appearance.custom.tintHex == nil)
        }
        Picker("玻璃材质", selection: $appearance.custom.material) {
            ForEach(PopupStyle.Material.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        Picker("明暗", selection: $appearance.custom.scheme) {
            ForEach(PopupStyle.Scheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
    }

    private func color(_ hex: String) -> Color {
        guard let rgb = PopupStyle.rgb(fromHex: hex) else { return .gray }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private var customColor: Binding<Color> {
        Binding {
            color(appearance.custom.tintHex ?? "#0A84FF")
        } set: { newValue in
            guard let components = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            appearance.custom.tintHex = PopupStyle.hex(
                red: components.redComponent, green: components.greenComponent, blue: components.blueComponent)
        }
    }
}
