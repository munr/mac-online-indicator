import Carbon.HIToolbox

/// A system-wide keyboard shortcut. Carbon's `RegisterEventHotKey` needs no Accessibility permission,
/// unlike an `NSEvent` global monitor. Unregisters itself when released.
final class HotKey {

    /// ⌃⌥⌘O, which opens the menu.
    static let openMenuKeyCode   = UInt32(kVK_ANSI_O)
    static let openMenuModifiers = UInt32(controlKey | optionKey | cmdKey)
    static let openMenuDisplay   = "⌃⌥⌘O"

    private let action: () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Nil when the shortcut can't be registered, e.g. another app already holds it.
    init?(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.action = action

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            // Carbon delivers application-target events on the main thread.
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard handlerStatus == noErr else { return nil }

        let id = EventHotKeyID(signature: OSType(0x4F4E_4C49), id: 1)   // 'ONLI'
        // On failure deinit removes the handler installed above.
        guard RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr else {
            return nil
        }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
