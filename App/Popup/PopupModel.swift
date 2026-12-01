import BananaCore
import Observation
import SwiftUI

@Observable
final class PopupModel {
    enum Phase: Equatable {
        case waiting
        case streaming
        case done
        case failed(String)
        /// A plain notice (permission hint, "nothing selected"…), not a translation.
        case message(String)
    }

    var phase: Phase = .waiting
    /// Shown next to the spinner while `phase` is `.waiting`.
    var waitingText = "翻译中…"
    var translation = ""
    /// Text recognized in a screenshot; `nil` for selection translations, which have nothing to show.
    var recognized: String?
    /// The card shows the recognized text instead of the translation (top-right toggle).
    var showsRecognized = false
    var style = PopupStyle()
    var copied = false
    /// Re-rolled every time the popup is shown, so gradient styles get a fresh texture each use.
    var textureSeed = UInt64.random(in: .min ... .max)

    var isBusy: Bool { phase == .waiting || phase == .streaming }

    /// The recognized text when the toggle is on and there is some to show.
    var visibleRecognized: String? { showsRecognized ? recognized : nil }
    /// What the copy button and ⌘C put on the pasteboard: whichever text the card shows.
    var copyableText: String { visibleRecognized ?? translation }
}

extension PopupStyle {
    /// The card's own color layer. Gradient styles get a soft random mesh; single-color styles stay flat.
    @ViewBuilder func tintLayer(seed: UInt64) -> some View {
        if let start = tintRGB {
            if let end = gradientHex.flatMap(PopupStyle.rgb(fromHex:)) {
                let texture = PopupTexture(seed: seed)
                MeshGradient(
                    width: PopupTexture.gridSize, height: PopupTexture.gridSize,
                    points: texture.points.map { SIMD2(Float($0.x), Float($0.y)) },
                    colors: texture.mixes.map { mix in
                        Color(
                            red: start.red + (end.red - start.red) * mix, green: start.green + (end.green - start.green) * mix,
                            blue: start.blue + (end.blue - start.blue) * mix)
                    },
                    smoothsColors: true
                )
                .opacity(tintOpacity)
            } else {
                Color(red: start.red, green: start.green, blue: start.blue).opacity(tintOpacity)
            }
        }
    }

    var glass: Glass { material == .clear ? .clear : .regular }

    var colorScheme: ColorScheme? {
        switch scheme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// Liquid Glass surface for a popup style. The tint is our own color layer on top of the glass:
    /// the system's glass tint is desaturated in windows of inactive apps, which the popup always is.
    func bananaGlass(_ style: PopupStyle, cornerRadius: CGFloat, seed: UInt64) -> some View {
        background {
            style.tintLayer(seed: seed).clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
        }
        .glassEffect(style.glass, in: .rect(cornerRadius: cornerRadius))
        // The glass casts its own soft shadow, which showed as a faint box around the card: keep only the card.
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
    }
}
