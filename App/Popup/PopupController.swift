import AppKit
import BananaCore
import SwiftUI

/// Owns the popup panel: placement near the selection, streaming, dismissal.
final class PopupController {
    let model = PopupModel()
    var appearance = PopupAppearance() {
        didSet { model.style = appearance.style }
    }

    /// Opens the settings window; set by the app once SwiftUI hands out its window action.
    var onOpenSettings: (() -> Void)?

    private var panel: PopupPanel?
    var isVisible: Bool { panel?.isVisible ?? false }
    var panelForDebugging: NSPanel? { panel }
    private var task: Task<Void, Never>?
    private var clickMonitor: Any?
    private var escapeMonitor: Any?
    private var copyReset: Task<Void, Never>?
    /// Top-left corner of the visible card in screen coordinates; the card grows downward from here.
    private var topLeft = CGPoint.zero
    private var visibleFrame = CGRect.zero

    // MARK: - Presenting

    /// `recognized` is the OCR text of a screenshot, offered behind the card's toggle button.
    /// `copiesTranslation` puts the finished translation on the pasteboard (C26).
    func present(
        request: TranslationRequest, engine: any TranslationEngine, near anchor: CGRect?, recognized: String? = nil,
        copiesTranslation: Bool = false
    ) {
        task?.cancel()
        model.translation = ""
        model.recognized = recognized
        model.showsRecognized = false
        model.copied = false
        model.waitingText = "翻译中…"
        model.phase = .waiting
        show(near: anchor)
        task = Task { [model, weak self] in
            do {
                for try await delta in engine.translate(request) {
                    if Task.isCancelled { return }
                    model.translation += delta
                    model.phase = .streaming
                }
                if Task.isCancelled { return }
                model.phase = model.translation.isEmpty ? .failed("没有得到译文") : .done
                if copiesTranslation, model.phase == .done {
                    self?.copy(model.translation)
                    if !model.showsRecognized { self?.flashCopied() }
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { model.phase = .failed(error.localizedDescription) }
            }
        }
    }

    /// Spinner with a note, for work that happens before the translation starts (OCR).
    func showProgress(_ note: String, near anchor: CGRect?) {
        task?.cancel()
        model.translation = ""
        model.recognized = nil
        model.copied = false
        model.waitingText = note
        model.phase = .waiting
        show(near: anchor)
    }

    func showMessage(_ message: String, near anchor: CGRect?) {
        task?.cancel()
        model.translation = ""
        model.recognized = nil
        model.phase = .message(message)
        show(near: anchor)
    }

    func dismiss() {
        task?.cancel()
        task = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        clickMonitor = nil
        escapeMonitor = nil
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    func copyTranslation() {
        guard !model.copyableText.isEmpty else { return }
        copy(model.copyableText)
        flashCopied()
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Turns the copy button into a check mark for a moment.
    private func flashCopied() {
        model.copied = true
        copyReset?.cancel()
        copyReset = Task { [model] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { model.copied = false }
        }
    }

    func toggleRecognized() {
        guard model.recognized != nil else { return }
        model.showsRecognized.toggle()
        model.copied = false
    }

    // MARK: - Window

    private func makePanel() -> PopupPanel {
        let panel = PopupPanel()
        panel.onDismiss = { [weak self] in self?.dismiss() }
        panel.onCopy = { [weak self] in self?.copyTranslation() }
        let view = PopupView(
            model: model, onCopy: { [weak self] in self?.copyTranslation() },
            onToggleRecognized: { [weak self] in self?.toggleRecognized() },
            onSettings: { [weak self] in
                self?.dismiss()
                self?.onOpenSettings?()
            },
            onHeightChange: { [weak self] in self?.layout(contentHeight: $0) })
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    private func show(near anchor: CGRect?) {
        model.style = appearance.style
        model.textureSeed = .random(in: .min ... .max)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        place(near: anchor)
        layout(contentHeight: panel.contentView?.fittingSize.height ?? 120)
        panel.makeKeyAndOrderFront(nil)
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }
        // Backup for Esc when another app keeps keyboard focus (needs the Accessibility grant we already ask for).
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return }
                MainActor.assumeIsolated { self?.dismiss() }
            }
        }
    }

    /// Chooses the card's top-left: just below the selection, or beside the pointer.
    private func place(near anchor: CGRect?) {
        let mouse = NSEvent.mouseLocation
        let reference = anchor ?? CGRect(x: mouse.x, y: mouse.y - 12, width: 0, height: 12)
        let screen = NSScreen.screens.first { $0.frame.intersects(reference.insetBy(dx: -1, dy: -1)) } ?? NSScreen.main
        visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let gap: CGFloat = 8
        var x = reference.minX
        x = min(max(x, visibleFrame.minX + gap), visibleFrame.maxX - PopupView.width - gap)
        var y = reference.minY - gap
        // Not enough room below: start above the selection instead, leaving space for a typical card.
        if y - 160 < visibleFrame.minY { y = min(reference.maxY + gap + 160, visibleFrame.maxY - gap) }
        topLeft = CGPoint(x: x, y: y)
    }

    /// Resizes the panel to the SwiftUI content, keeping the card's top edge fixed.
    private func layout(contentHeight: CGFloat) {
        guard let panel else { return }
        let margin = PopupView.margin
        let width = PopupView.width + margin * 2
        let height = max(contentHeight, 60)
        var originY = topLeft.y + margin - height
        // Keep the card on screen when it grows past the bottom edge.
        originY = max(originY, visibleFrame.minY - margin + 8)
        let frame = NSRect(x: topLeft.x - margin, y: originY, width: width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}
