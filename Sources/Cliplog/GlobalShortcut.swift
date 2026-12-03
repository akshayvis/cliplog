import Carbon.HIToolbox

@MainActor
final class GlobalShortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var isPressed = false
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    func register() -> Bool {
        let target = GetApplicationEventTarget()
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            let kind = GetEventKind(event)
            MainActor.assumeIsolated { shortcut.handle(kind) }
            return noErr
        }, types.count, &types, context, &handler)
        guard installed == noErr else { return false }

        let id = EventHotKeyID(signature: 0x434C4950, id: 1)
        let registered = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(optionKey | shiftKey), id, target, 0, &hotKey)
        if registered != noErr { unregister() }
        return registered == noErr
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        isPressed = false
    }

    private func handle(_ kind: UInt32) {
        if kind == kEventHotKeyReleased {
            isPressed = false
        } else if !isPressed {
            isPressed = true
            action()
        }
    }
}
