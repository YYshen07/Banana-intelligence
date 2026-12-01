import BananaCore
import SwiftUI

// Liquid Glass needs macOS 26 and mesh gradients macOS 15; older systems get the closest system look.

extension View {
    /// Popup surface: the style's color layer under Liquid Glass, or under a blur material before macOS 26.
    @ViewBuilder func bananaGlass(_ style: PopupStyle, cornerRadius: CGFloat, seed: UInt64) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            background { style.tintLayer(seed: seed).clipShape(shape) }
                .glassEffect(style.material == .clear ? .clear : .regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            background {
                ZStack {
                    shape.fill(style.material == .clear ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial))
                    style.tintLayer(seed: seed).clipShape(shape)
                    shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
            }
        }
    }

    @ViewBuilder func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}

extension PopupStyle {
    /// The card's own color layer. Gradient styles get a soft random flow; single-color styles stay flat.
    @ViewBuilder func tintLayer(seed: UInt64) -> some View {
        if let start = tintRGB {
            if let end = gradientHex.flatMap(PopupStyle.rgb(fromHex:)) {
                let texture = PopupTexture(seed: seed)
                let colors = texture.mixes.map { mix in
                    Color(
                        red: start.red + (end.red - start.red) * mix, green: start.green + (end.green - start.green) * mix,
                        blue: start.blue + (end.blue - start.blue) * mix)
                }
                Group {
                    if #available(macOS 15.0, *) {
                        MeshGradient(
                            width: PopupTexture.gridSize, height: PopupTexture.gridSize,
                            points: texture.points.map { SIMD2(Float($0.x), Float($0.y)) }, colors: colors, smoothsColors: true)
                    } else {
                        // Corner colors of the same mesh, along whichever diagonal differs most.
                        let main = abs(texture.mixes[0] - texture.mixes[8]) >= abs(texture.mixes[2] - texture.mixes[6])
                        LinearGradient(
                            colors: main ? [colors[0], colors[4], colors[8]] : [colors[2], colors[4], colors[6]],
                            startPoint: main ? .topLeading : .topTrailing, endPoint: main ? .bottomTrailing : .bottomLeading)
                    }
                }
                .opacity(tintOpacity)
            } else {
                Color(red: start.red, green: start.green, blue: start.blue).opacity(tintOpacity)
            }
        }
    }

    var colorScheme: ColorScheme? {
        switch scheme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
