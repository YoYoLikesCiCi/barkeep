import Foundation
import Carbon
import AppKit

@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandlerRef: EventHandlerRef?

    var onToggleHidden: (() -> Void)?
    var onToggleFloatingBar: (() -> Void)?
    var onOpenQuickSearch: (() -> Void)?

    private init() {}

    func registerDefaultHotKeys() {
        unregisterAll()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                guard let event = event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if err == noErr {
                    let id = hotKeyID.id
                    Task { @MainActor in
                        HotKeyManager.shared.handleHotKey(id: id)
                    }
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        guard status == noErr else { return }

        // ⌃⌥B -> Toggle Hidden Items (kVK_ANSI_B = 0x0B)
        registerHotKey(id: 1, keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey))
        // ⌃⌥Space -> Toggle Floating Status Bar (kVK_Space = 0x31)
        registerHotKey(id: 2, keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
        // ⌃⌥F -> Open Quick Search (kVK_ANSI_F = 0x03)
        registerHotKey(id: 3, keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey | optionKey))
    }

    private func registerHotKey(id: UInt32, keyCode: UInt32, modifiers: UInt32) {
        let hotKeyID = EventHotKeyID(signature: OSType(0x424B5031), id: id) // 'BKP1'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRefs.append(ref)
        }
    }

    private func handleHotKey(id: UInt32) {
        switch id {
        case 1: onToggleHidden?()
        case 2: onToggleFloatingBar?()
        case 3: onOpenQuickSearch?()
        default: break
        }
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            if let ref = ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }
}
