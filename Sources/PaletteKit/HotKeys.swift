// Les raccourcis globaux, par Carbon : la seule API de macOS qui ne demande aucune autorisation.
import Carbon

final class HotKeys {
    struct Shortcut {
        let key: Int
        let modifiers: Int
    }

    private static var actions: [UInt32: () -> Void] = [:]
    private static var handler: EventHandlerRef?
    private var registered: [EventHotKeyRef] = []

    /// Faux quand macOS refuse le raccourci.
    @discardableResult
    func register(_ shortcut: Shortcut, action: @escaping () -> Void) -> Bool {
        Self.installHandler()
        let id = UInt32(Self.actions.count + 1)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(shortcut.key), UInt32(shortcut.modifiers),
                                         EventHotKeyID(signature: 0x504C_5454, id: id),
                                         GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        Self.actions[id] = action
        registered.append(reference)
        return true
    }

    private static func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard let action = HotKeys.actions[id.id] else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async(execute: action)
            return noErr
        }, 1, &type, nil, &handler)
    }
}
