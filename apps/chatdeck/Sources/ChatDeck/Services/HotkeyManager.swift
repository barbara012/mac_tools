import AppKit
import Carbon
import Foundation

/// Manages:
/// 1. Global show/hide toggle hotkey via Carbon `RegisterEventHotKey` (works without Accessibility permission).
/// 2. Quick-switch shortcuts (`⌥1..9` / `⌃1..9` / `⌘1..9`) via `CGEventTap` scoped to ChatDeck + managed apps
///    so it never hijacks shortcuts in Chrome, Xcode, VS Code, etc.
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onToggleWorkspace: (() -> Void)?
    var onSelectAppAtIndex: ((Int) -> Void)?

    private var carbonHotKeyRef: EventHotKeyRef?
    private var carbonEventHandlerRef: EventHandlerRef?

    private var eventTap: CFMachPort?
    private var eventTapRunLoopSource: CFRunLoopSource?

    private init() {}

    func start() {
        registerCarbonToggleHotKey()
        syncEventTapToSettings()
    }

    func reload() {
        registerCarbonToggleHotKey()
        syncEventTapToSettings()
    }

    private func syncEventTapToSettings() {
        if SettingsStore.shared.settings.switchModifier == .disabled {
            removeEventTap()
        } else if eventTap == nil {
            installEventTapIfPossible()
        }
    }

    func stop() {
        unregisterCarbonHotKey()
        if let handlerRef = carbonEventHandlerRef {
            RemoveEventHandler(handlerRef)
            carbonEventHandlerRef = nil
        }
        removeEventTap()
    }

    // MARK: - Carbon Global Show/Hide Hotkey

    private func registerCarbonToggleHotKey() {
        unregisterCarbonHotKey()

        let choice = SettingsStore.shared.settings.globalToggleShortcut
        guard choice != .disabled else { return }

        let keyCode: UInt32
        let modifiers: UInt32
        switch choice {
        case .controlOptionSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(controlKey | optionKey)
        case .controlOptionC:
            keyCode = UInt32(kVK_ANSI_C)
            modifiers = UInt32(controlKey | optionKey)
        case .optionBacktick:
            keyCode = UInt32(kVK_ANSI_Grave)
            modifiers = UInt32(optionKey)
        case .disabled:
            return
        }

        if carbonEventHandlerRef == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                { _, eventRef, _ -> OSStatus in
                    guard let eventRef else { return noErr }
                    var hotKeyID = EventHotKeyID()
                    GetEventParameter(
                        eventRef,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hotKeyID
                    )
                    if hotKeyID.id == 1 {
                        DispatchQueue.main.async {
                            HotkeyManager.shared.onToggleWorkspace?()
                        }
                    }
                    return noErr
                },
                1,
                &eventType,
                nil,
                &carbonEventHandlerRef
            )
            if status != noErr {
                return
            }
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x4344_4B31), id: 1) // 'CDK1'
        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &carbonHotKeyRef)
    }

    private func unregisterCarbonHotKey() {
        if let ref = carbonHotKeyRef {
            UnregisterEventHotKey(ref)
            carbonHotKeyRef = nil
        }
    }

    // MARK: - Scoped Quick-Switch CGEventTap

    func installEventTapIfPossible() {
        guard SettingsStore.shared.settings.switchModifier != .disabled else { return }
        guard eventTap == nil, AccessibilityHelper.isTrusted else { return }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async {
                    HotkeyManager.shared.reEnableEventTap()
                }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown else {
                return Unmanaged.passUnretained(event)
            }

            if HotkeyManager.handlePotentialSwitchEvent(event) {
                return nil // consume shortcut
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        eventTapRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func reEnableEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func removeEventTap() {
        if let source = eventTapRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            eventTapRunLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    /// Runs synchronously on the main runloop (where the tap is attached).
    private nonisolated static func handlePotentialSwitchEvent(_ event: CGEvent) -> Bool {
        // Ignore key-repeat events so holding a digit/modifier never rapid-switches across chat apps.
        guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return false }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        guard let numberIndex = digitIndex(for: keyCode) else { return false }

        // Ensure no extra modifiers besides the configured one; fast-exit plain digit keys (e.g. Chinese IME candidate 1..9)
        // before touching MainActor or SettingsStore.
        let flags = event.flags
        let relevantMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        let activeModifiers = flags.intersection(relevantMask)
        guard !activeModifiers.isEmpty else { return false }

        return MainActor.assumeIsolated {
            let store = SettingsStore.shared
            let modifierSetting = store.settings.switchModifier
            guard modifierSetting != .disabled else { return false }

            let expectedFlag: CGEventFlags
            switch modifierSetting {
            case .option: expectedFlag = .maskAlternate
            case .control: expectedFlag = .maskControl
            case .command: expectedFlag = .maskCommand
            case .disabled: return false
            }

            guard activeModifiers == expectedFlag else { return false }
            guard numberIndex < store.apps.count else { return false }

            // Check scope: only trigger when ChatDeck or a managed chat app is frontmost (unless global is enabled)
            if !store.settings.switchShortcutGlobal {
                guard let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
                    return false
                }
                let selfBundle = Bundle.main.bundleIdentifier ?? "com.chatdeck.app"
                let isManagedFront = (frontBundle == selfBundle) || store.apps.contains(where: { $0.bundleIdentifier == frontBundle })
                guard isManagedFront else { return false }
            }

            DispatchQueue.main.async {
                HotkeyManager.shared.onSelectAppAtIndex?(numberIndex)
            }
            return true
        }
    }

    private nonisolated static func digitIndex(for keyCode: Int64) -> Int? {
        switch Int(keyCode) {
        case kVK_ANSI_1: return 0
        case kVK_ANSI_2: return 1
        case kVK_ANSI_3: return 2
        case kVK_ANSI_4: return 3
        case kVK_ANSI_5: return 4
        case kVK_ANSI_6: return 5
        case kVK_ANSI_7: return 6
        case kVK_ANSI_8: return 7
        case kVK_ANSI_9: return 8
        default: return nil
        }
    }
}
