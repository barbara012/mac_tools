import Carbon
import Foundation
import SnapTransCore

enum HotkeyAction: UInt32, CaseIterable {
    case screenshot = 1
    case selection = 2
    case clipboard = 3
}

/// Zero-CPU global hotkey manager backed by Carbon `RegisterEventHotKey`.
@MainActor
final class HotkeyManager {
    private static let signature: OSType = 0x534E5452 // 'SNTR'
    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [HotkeyAction: EventHotKeyRef] = [:]
    private var onTrigger: ((HotkeyAction) -> Void)?

    // Static weak box for C callback trampoline
    private static weak var sharedInstance: HotkeyManager?

    func start(onTrigger: @escaping (HotkeyAction) -> Void) {
        self.onTrigger = onTrigger
        Self.sharedInstance = self

        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, eventRef, _ in
            guard let eventRef else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr, hotKeyID.signature == HotkeyManager.signature,
               let action = HotkeyAction(rawValue: hotKeyID.id) {
                Task { @MainActor in
                    HotkeyManager.sharedInstance?.onTrigger?(action)
                }
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType, nil, &eventHandlerRef)
    }

    func apply(screenshot: HotkeyBinding, selection: HotkeyBinding, clipboard: HotkeyBinding) {
        unregisterAll()
        register(action: .screenshot, binding: screenshot)
        register(action: .selection, binding: selection)
        register(action: .clipboard, binding: clipboard)
    }

    func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    private func register(action: HotkeyAction, binding: HotkeyBinding) {
        guard binding.enabled else { return }
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[action] = ref
        }
    }
}
