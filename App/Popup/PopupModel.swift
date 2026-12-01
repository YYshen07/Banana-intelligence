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
    var translation = ""
    var style = PopupStyle()
    var copied = false

    var isBusy: Bool { phase == .waiting || phase == .streaming }
}

extension PopupStyle {
    /// The card's own color layer: a diagonal gradient, or a single color when there is no second stop.
    var tintFill: LinearGradient? {
        guard let start = tintRGB else { return nil }
        let end = gradientHex.flatMap(PopupStyle.rgb(fromHex:)) ?? start
        func color(_ rgb: (red: Double, green: Double, blue: Double)) -> Color {
            Color(red: rgb.red, green: rgb.green, blue: rgb.blue).opacity(tintOpacity)
        }
        return LinearGradient(colors: [color(start), color(end)], startPoint: .topLeading, endPoint: .bottomTrailing)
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
    func bananaGlass(_ style: PopupStyle, cornerRadius: CGFloat) -> some View {
        background {
            if let fill = style.tintFill {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill)
            }
        }
        .glassEffect(style.glass, in: .rect(cornerRadius: cornerRadius))
    }
}
