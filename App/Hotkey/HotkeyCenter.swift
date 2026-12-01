import AppKit
import BananaCore
import Carbon.HIToolbox

/// Global shortcuts via Carbon `RegisterEventHotKey`: no permission needed, no dependencies.
final class HotkeyCenter {
    static let shared = HotkeyCenter()
    private static let signature: OSType = 0x424E_4E41  // "BNNA"

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var registered: [UInt32: Hotkey] = [:]
    private var eventHandler: EventHandlerRef?
    private var suspended = false

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                guard status == noErr else { return status }
                let id = hotKeyID.id
                MainActor.assumeIsolated { HotkeyCenter.shared.fire(id) }
                return noErr
            }, 1, &spec, nil, &eventHandler)
    }

    /// Returns false when the combination is invalid or already taken by another app.
    @discardableResult
    func register(id: UInt32, hotkey: Hotkey, handler: @escaping () -> Void) -> Bool {
        unregister(id: id)
        handlers[id] = handler
        registered[id] = hotkey
        guard hotkey.isValid, !suspended else { return hotkey.isValid }
        return install(id: id, hotkey: hotkey)
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
        registered[id] = nil
    }

    func unregisterAll() {
        for id in Array(registered.keys) { unregister(id: id) }
    }

    /// While a shortcut is being recorded in Settings, existing shortcuts must not fire.
    func setSuspended(_ value: Bool) {
        guard value != suspended else { return }
        suspended = value
        if value {
            for ref in refs.values { UnregisterEventHotKey(ref) }
            refs.removeAll()
        } else {
            for (id, hotkey) in registered where hotkey.isValid { _ = install(id: id, hotkey: hotkey) }
        }
    }

    private func install(id: UInt32, hotkey: Hotkey) -> Bool {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(hotkey.keyCode), Self.carbonModifiers(hotkey.modifiers),
            EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        return true
    }

    private func fire(_ id: UInt32) {
        handlers[id]?()
    }

    static func carbonModifiers(_ modifiers: Hotkey.Modifiers) -> UInt32 {
        var result = 0
        if modifiers.contains(.command) { result |= cmdKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.control) { result |= controlKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        return UInt32(result)
    }
}

extension Hotkey.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.shift) { insert(.shift) }
    }
}
