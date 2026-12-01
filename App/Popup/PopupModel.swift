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
    /// Re-rolled every time the popup is shown, so gradient styles get a fresh texture each use.
    var textureSeed = UInt64.random(in: .min ... .max)

    var isBusy: Bool { phase == .waiting || phase == .streaming }
}
