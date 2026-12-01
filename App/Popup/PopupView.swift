import BananaCore
import SwiftUI

/// The translation popup: Liquid Glass card with streamed text, a settings button and a copy button, plus a
/// top-right toggle to the recognized text for screenshots. Nothing else (C16, C25).
struct PopupView: View {
    static let width: CGFloat = 400
    static let maxTextHeight: CGFloat = 380
    /// Transparent margin around the card so the glass shadow is not clipped by the window.
    static let margin: CGFloat = 18
    static let cornerRadius: CGFloat = 22

    let model: PopupModel
    let onCopy: () -> Void
    var onToggleRecognized: () -> Void = {}
    var onSettings: () -> Void = {}
    let onHeightChange: (CGFloat) -> Void
    @State private var textHeight: CGFloat = 24

    var body: some View {
        card
            .frame(width: Self.width)
            .bananaGlass(model.style, cornerRadius: Self.cornerRadius, seed: model.textureSeed)
            .padding(Self.margin)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: onHeightChange)
            .environment(\.colorScheme, model.style.colorScheme ?? systemScheme)
    }

    @Environment(\.colorScheme) private var systemScheme

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                content
                    .padding(.trailing, model.recognized == nil ? 0 : 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { textHeight = $0 }
            }
            .scrollIndicators(textHeight > Self.maxTextHeight ? .automatic : .never)
            .frame(height: min(max(textHeight, 22), Self.maxTextHeight))

            footer
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .overlay(alignment: .topTrailing) {
            if model.recognized != nil {
                iconButton(
                    model.showsRecognized ? "translate" : "text.viewfinder",
                    help: model.showsRecognized ? "显示译文" : "显示识别的原文", action: onToggleRecognized
                )
                .padding(12)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let recognized = model.visibleRecognized {
            Text(recognized)
                .font(.system(size: 15))
                .lineSpacing(4)
                .textSelection(.enabled)
                .foregroundStyle(.primary)
        } else {
            translationContent
        }
    }

    @ViewBuilder private var translationContent: some View {
        switch model.phase {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.waitingText).foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        case .message(let message):
            Text(message).foregroundStyle(.secondary)
        case .streaming, .done:
            Text(model.translation)
                .font(.system(size: 15))
                .lineSpacing(4)
                .textSelection(.enabled)
                .foregroundStyle(.primary)
        }
    }

    private var hasTranslation: Bool {
        (model.phase == .streaming || model.phase == .done) && !model.translation.isEmpty
    }

    private var footer: some View {
        HStack(spacing: 8) {
            iconButton("gearshape", help: "设置", action: onSettings)
            if model.phase == .streaming {
                ProgressView().controlSize(.mini)
            }
            Spacer()
            if model.visibleRecognized != nil || hasTranslation {
                iconButton(
                    model.copied ? "checkmark" : "doc.on.doc", help: model.visibleRecognized == nil ? "复制译文（⌘C）" : "复制原文（⌘C）",
                    action: onCopy)
            }
        }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 16, height: 16)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .help(help)
        .accessibilityLabel(help)
    }
}
