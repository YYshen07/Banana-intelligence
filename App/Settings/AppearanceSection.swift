import BananaCore
import SwiftUI

/// Popup look: preset glass styles plus a custom tint palette.
struct AppearanceSection: View {
    @Binding var appearance: PopupAppearance

    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    @State private var preview: PopupModel = {
        let model = PopupModel()
        model.phase = .done
        model.translation = "液态玻璃是一种半透明材料，能够反射和折射周围的环境，同时动态变化，让内容更加突出。"
        return model
    }()

    var body: some View {
        Section {
            livePreview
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
        .onChange(of: appearance, initial: true) { _, value in
            preview.style = value.style
            // Same as the real popup: a new texture each time.
            preview.textureSeed = .random(in: .min ... .max)
        }
    }

    private var isCustom: Bool { appearance.presetID == PopupPreset.customID }

    /// The real popup view over a stand-in for "whatever is on screen", so what you pick is what you get.
    private var livePreview: some View {
        ZStack {
            Backdrop()
            PopupView(model: preview, onCopy: {}, onHeightChange: { _ in })
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 190)
        .clipShape(.rect(cornerRadius: 12))
        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 4, trailing: 8))
    }

    private func swatch(name: String, style: PopupStyle, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Backdrop(compact: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().frame(width: 52, height: 4)
                        Capsule().frame(width: 36, height: 4)
                    }
                    .foregroundStyle(.primary.opacity(0.8))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 9)
                    .bananaGlass(style, cornerRadius: 8, seed: UInt64(truncatingIfNeeded: name.hashValue))
                    .environment(\.colorScheme, style.colorScheme ?? systemScheme)
                }
                .frame(height: 50)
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

    @Environment(\.colorScheme) private var systemScheme

    @ViewBuilder private var customControls: some View {
        LabeledContent("主色") { palette($appearance.custom.tintHex, noneLabel: "无") }
        LabeledContent("渐变到") { palette($appearance.custom.gradientHex, noneLabel: "纯色") }
            .disabled(appearance.custom.tintHex == nil)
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

    private func palette(_ selection: Binding<String?>, noneLabel: String) -> some View {
        HStack(spacing: 8) {
            ForEach(PopupAppearance.palette, id: \.self) { hex in
                Button {
                    selection.wrappedValue = hex
                } label: {
                    Circle()
                        .fill(color(hex))
                        .frame(width: 20, height: 20)
                        .overlay { Circle().strokeBorder(.primary.opacity(selection.wrappedValue == hex ? 0.9 : 0), lineWidth: 2) }
                }
                .buttonStyle(.plain)
            }
            ColorPicker("", selection: pickerColor(selection), supportsOpacity: false).labelsHidden()
            Button(noneLabel) { selection.wrappedValue = nil }.controlSize(.small)
        }
    }

    private func color(_ hex: String) -> Color {
        guard let rgb = PopupStyle.rgb(fromHex: hex) else { return .gray }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private func pickerColor(_ selection: Binding<String?>) -> Binding<Color> {
        Binding {
            color(selection.wrappedValue ?? "#0A84FF")
        } set: { newValue in
            guard let components = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            selection.wrappedValue = PopupStyle.hex(
                red: components.redComponent, green: components.greenComponent, blue: components.blueComponent)
        }
    }
}

/// Stand-in desktop content behind the preview: a document with text lines and a colorful picture.
private struct Backdrop: View {
    var compact = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(nsColor: .textBackgroundColor)
            LinearGradient(colors: [.orange, .pink, .purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: compact ? 46 : 210)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            if !compact {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(0..<9, id: \.self) { index in
                        Capsule().fill(.primary.opacity(0.28)).frame(width: [250, 290, 220, 300, 270, 180, 290, 240, 200][index], height: 6)
                    }
                }
                .padding(18)
            }
        }
    }
}
