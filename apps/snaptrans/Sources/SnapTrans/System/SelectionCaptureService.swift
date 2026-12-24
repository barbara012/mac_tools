import AppKit
import ApplicationServices
import Foundation
import SnapTransCore

struct CapturedSelection: Sendable {
    let text: String
    let source: TriggerSource
    let needsAccessibilityHint: Bool
}

/// High-speed selection & clipboard capture service:
/// 1. Direct Accessibility `kAXSelectedTextAttribute` (<2ms, zero clipboard touch)
/// 2. Modifier-isolated `CGEvent` Cmd+C with full lossless `NSPasteboard` backup & restore
/// 3. Seamless fallback to existing clipboard text
enum SelectionCaptureService {
    static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    static func promptAccessibilityIfNeeded() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    static func captureSelectionOrClipboard() async -> CapturedSelection {
        let trusted = isAccessibilityTrusted()

        // Fast Path A: Direct Accessibility selected text (zero clipboard touch, <2ms!)
        if trusted, let axText = readFocusedAXSelectedText(), !axText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return CapturedSelection(text: axText, source: .selection, needsAccessibilityHint: false)
        }

        // Fast Path B: Lossless Cmd+C simulation + pasteboard restore (works in Chrome, Electron, Terminals, PDFs)
        if trusted {
            if let copied = await simulateCopyAndRestorePasteboard(),
               !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return CapturedSelection(text: copied, source: .selection, needsAccessibilityHint: false)
            }
        }

        // Fallback Path C: Translate current clipboard text directly
        let clip = NSPasteboard.general.string(forType: .string) ?? ""
        return CapturedSelection(text: clip, source: .clipboard, needsAccessibilityHint: !trusted)
    }

    @MainActor
    static func captureClipboardOnly() -> CapturedSelection {
        let clip = NSPasteboard.general.string(forType: .string) ?? ""
        return CapturedSelection(text: clip, source: .clipboard, needsAccessibilityHint: false)
    }

    private static func readFocusedAXSelectedText() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedAppRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedApplicationAttribute as CFString, &focusedAppRef) == .success,
              let appObj = focusedAppRef else {
            return nil
        }
        let appElement = appObj as! AXUIElement

        var focusedElemRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedElemRef) == .success,
              let elemObj = focusedElemRef else {
            return nil
        }
        let elem = elemObj as! AXUIElement

        var selectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(elem, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
           let str = selectedRef as? String, !str.isEmpty {
            return str
        }
        return nil
    }

    @MainActor
    private static func simulateCopyAndRestorePasteboard() async -> String? {
        let pb = NSPasteboard.general
        let originalChangeCount = pb.changeCount

        // Snapshot all pasteboard items & types losslessly
        let snapshot: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
        }

        // Wait briefly if user is still releasing Option/Control from the global hotkey (max ~90ms)
        for _ in 0..<6 {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let strayMods: CGEventFlags = [.maskAlternate, .maskControl, .maskShift]
            if flags.intersection(strayMods).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(15))
        }

        // Synthesize isolated Cmd+C via privateState source so physical Option key cannot corrupt flags into Opt+Cmd+C
        let src = CGEventSource(stateID: .privateState)
        let keyC: CGKeyCode = 0x08
        if let down = CGEvent(keyboardEventSource: src, virtualKey: keyC, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: keyC, keyDown: false) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cgAnnotatedSessionEventTap)
            up.post(tap: .cgAnnotatedSessionEventTap)
        } else {
            return nil
        }

        // Poll changeCount every 10ms up to 180ms (typical Electron/Chrome app responds in 20–45ms)
        var captured: String?
        for _ in 0..<18 {
            try? await Task.sleep(for: .milliseconds(10))
            if pb.changeCount != originalChangeCount {
                captured = pb.string(forType: .string)
                break
            }
        }

        let postCopyChangeCount = pb.changeCount
        guard let text = captured, !text.isEmpty else {
            return nil
        }

        // Restore original clipboard contents losslessly if nothing else changed it since our Cmd+C
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard pb.changeCount == postCopyChangeCount else { return }
            pb.clearContents()
            if !snapshot.isEmpty {
                let restoredItems: [NSPasteboardItem] = snapshot.map { pairs in
                    let item = NSPasteboardItem()
                    for (t, d) in pairs {
                        item.setData(d, forType: t)
                    }
                    return item
                }
                pb.writeObjects(restoredItems)
            }
        }

        return text
    }
}
