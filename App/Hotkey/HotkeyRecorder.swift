import AppKit
import BananaCore
import SwiftUI

/// Click, then press a key combination. Esc cancels, Delete restores the default.
struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey
    let defaultValue: Hotkey
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "请按下快捷键…" : hotkey.displayString)
                .font(.system(.body, design: .rounded).weight(.medium))
                .frame(minWidth: 110)
        }
        .buttonStyle(.glass)
        .tint(recording ? .accentColor : nil)
        .onDisappear { stop() }
        .help("点击后按下新的组合键；Esc 取消，Delete 恢复默认")
    }

    private func start() {
        recording = true
        HotkeyCenter.shared.setSuspended(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HotkeyCenter.shared.setSuspended(false)
    }

    private func handle(_ event: NSEvent) {
        let modifiers = Hotkey.Modifiers(event.modifierFlags)
        if event.keyCode == 53, modifiers.isEmpty {  // Esc
            stop()
            return
        }
        if event.keyCode == 51, modifiers.isEmpty {  // Delete
            hotkey = defaultValue
            stop()
            return
        }
        let candidate = Hotkey(keyCode: event.keyCode, modifiers: modifiers)
        guard candidate.isValid else {
            NSSound.beep()
            return
        }
        hotkey = candidate
        stop()
    }
}
