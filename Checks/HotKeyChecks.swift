import AppKit
import Carbon

@main struct HotKeyChecks {
    @MainActor static func main() throws {
        var calls = 0
        let listener = GlobalHotKey { calls += 1 }
        func deliver(_ kind: UInt32) {
            var event: EventRef?
            assert(CreateEvent(nil, OSType(kEventClassKeyboard), kind, 0, EventAttributes(kEventAttributeNone), &event) == noErr)
            defer { if let event { ReleaseEvent(event) } }
            assert(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
        }
        deliver(UInt32(kEventHotKeyPressed))
        assert(calls == 1)
        deliver(UInt32(kEventHotKeyPressed))
        assert(calls == 1)
        deliver(UInt32(kEventHotKeyReleased))
        deliver(UInt32(kEventHotKeyPressed))
        assert(calls == 2)
        func deliverIdentified(_ kind: UInt32, signature: OSType, id: UInt32) {
            var event: EventRef?
            assert(CreateEvent(nil, OSType(kEventClassKeyboard), kind, 0, EventAttributes(kEventAttributeNone), &event) == noErr)
            defer { if let event { ReleaseEvent(event) } }
            var identity = EventHotKeyID(signature: signature, id: id)
            assert(SetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                     MemoryLayout<EventHotKeyID>.size, &identity) == noErr)
            _ = SendEventToEventTarget(event, GetApplicationEventTarget())
        }
        deliverIdentified(UInt32(kEventHotKeyReleased), signature: 0x4e6f6f6b, id: 1)
        deliverIdentified(UInt32(kEventHotKeyPressed), signature: 0x4e6f6f6b, id: 7)
        deliverIdentified(UInt32(kEventHotKeyPressed), signature: 0x12345678, id: 1)
        assert(calls == 2)
        deliverIdentified(UInt32(kEventHotKeyPressed), signature: 0x4e6f6f6b, id: 1)
        assert(calls == 3)
        assert(listener.register(.disabled) == noErr)
        deliverIdentified(UInt32(kEventHotKeyPressed), signature: 0x4e6f6f6b, id: 1)
        assert(calls == 3)
        print("PASS: native Carbon callback delivery, held-key repeat suppression and shortcut disable")
    }
}
