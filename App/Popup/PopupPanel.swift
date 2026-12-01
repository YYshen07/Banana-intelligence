import AppKit

/// Borderless floating panel that takes key focus (for Esc / ⌘C) without activating the app.
final class PopupPanel: NSPanel {
    var onDismiss: (() -> Void)?
    var onCopy: (() -> Void)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 436, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc.
    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }

    /// Losing focus dismisses the popup.
    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == "c" {
            // Prefer a partial text selection; otherwise copy the whole translation.
            let before = NSPasteboard.general.changeCount
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            if NSPasteboard.general.changeCount == before { onCopy?() }
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers == "w" {
            onDismiss?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
