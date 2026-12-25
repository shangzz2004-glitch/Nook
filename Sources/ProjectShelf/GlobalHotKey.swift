import AppKit
import Carbon

@MainActor final class GlobalHotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var pressed = false
    private var configured = false
    private let identity = EventHotKeyID(signature: 0x4E6F6F6B, id: 1)
    private let invoke: () -> Void
    init(invoke: @escaping () -> Void) {
        self.invoke = invoke
        var events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                let owner = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
                var actual = EventHotKeyID()
                let result = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &actual)
                if result == noErr {
                    guard actual.signature == owner.identity.signature, actual.id == owner.identity.id else {
                        return OSStatus(eventNotHandledErr)
                    }
                } else if owner.configured {
                    return OSStatus(eventNotHandledErr)
                }
                if owner.configured && owner.reference == nil { return OSStatus(eventNotHandledErr) }
                if GetEventKind(event) == UInt32(kEventHotKeyReleased) { owner.pressed = false }
                else if !owner.pressed { owner.pressed = true; owner.invoke() }
                return noErr
            }
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func register(_ choice: HotkeyChoice) -> OSStatus {
        configured = true
        if let reference { UnregisterEventHotKey(reference); self.reference = nil }
        pressed = false
        guard choice != .disabled else { return noErr }
        guard handler != nil else { return OSStatus(eventNotHandledErr) }
        let code: UInt32, modifiers: UInt32
        switch choice {
        case .controlOptionN: code = UInt32(kVK_ANSI_N); modifiers = UInt32(controlKey | optionKey)
        case .optionSpace: code = UInt32(kVK_Space); modifiers = UInt32(optionKey)
        case .commandShiftSpace: code = UInt32(kVK_Space); modifiers = UInt32(cmdKey | shiftKey)
        case .disabled: return noErr
        }
        return RegisterEventHotKey(code, modifiers, identity, GetApplicationEventTarget(), 0, &reference)
    }
    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}
