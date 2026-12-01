import BananaCore
import SwiftUI

/// The translation popup: Liquid Glass card with streamed text and a copy button. Nothing else (C16).
struct PopupView: View {
    static let width: CGFloat = 400
    static let maxTextHeight: CGFloat = 380
    /// Transparent margin around the card so the glass shadow is not clipped by the window.
    static let margin: CGFloat = 18
    static let cornerRadius: CGFloat = 22

    let model: PopupModel
    let onCopy: () -> Void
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { textHeight = $0 }
            }
            .scrollIndicators(textHeight > Self.maxTextHeight ? .automatic : .never)
            .frame(height: min(max(textHeight, 22), Self.maxTextHeight))

            if showsFooter { footer }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, showsFooter ? 10 : 16)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("翻译中…").foregroundStyle(.secondary)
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

    private var showsFooter: Bool {
        (model.phase == .streaming || model.phase == .done) && !model.translation.isEmpty
    }

    private var footer: some View {
        HStack {
            if model.phase == .streaming {
                ProgressView().controlSize(.mini)
            }
            Spacer()
            Button(action: onCopy) {
                Label(model.copied ? "已复制" : "复制", systemImage: model.copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .help("复制译文（⌘C）")
        }
    }
}
