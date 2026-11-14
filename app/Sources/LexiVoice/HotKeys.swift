import AppKit
import Carbon.HIToolbox

/// Global keyboard shortcuts via Carbon RegisterEventHotKey (needs no extra permission).
@MainActor
final class HotKeyCenter {
    struct Binding {
        let id: UInt32
        let keyCode: UInt32
        let modifiers: UInt32
        let label: String
        let display: String
        let action: () -> Void
    }

    private var refs: [EventHotKeyRef?] = []
    private var bindings: [UInt32: Binding] = [:]
    private var handler: EventHandlerRef?
    private(set) var failed: [String] = []

    static let ctrlOpt = UInt32(controlKey | optionKey)

    func register(_ list: [Binding]) {
        unregisterAll()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let center = Unmanaged<HotKeyCenter>.fromOpaque(user!).takeUnretainedValue()
            let id = hk.id
            MainActor.assumeIsolated { center.bindings[id]?.action() }
            return noErr
        }, 1, &spec, me, &handler)
        for b in list {
            var ref: EventHotKeyRef?
            let st = RegisterEventHotKey(b.keyCode, b.modifiers, EventHotKeyID(signature: OSType(0x4C585643), id: b.id),
                                         GetApplicationEventTarget(), 0, &ref)
            if st == noErr { refs.append(ref); bindings[b.id] = b } else { failed.append(b.display) }
        }
    }

    func unregisterAll() {
        for r in refs { if let r { UnregisterEventHotKey(r) } }
        refs.removeAll(); bindings.removeAll(); failed.removeAll()
        if let h = handler { RemoveEventHandler(h); handler = nil }
    }

    var all: [Binding] { bindings.values.sorted { $0.id < $1.id } }
}
