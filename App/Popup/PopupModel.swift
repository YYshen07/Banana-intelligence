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
    var tintColor: Color? {
        guard let rgb = tintRGB else { return nil }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue).opacity(tintOpacity)
    }

    var glass: Glass {
        let base: Glass = material == .clear ? .clear : .regular
        guard let tintColor else { return base }
        return base.tint(tintColor)
    }

    var colorScheme: ColorScheme? {
        switch scheme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
