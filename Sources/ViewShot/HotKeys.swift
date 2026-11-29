import AppKit
import Carbon.HIToolbox

/// System-wide hotkeys through the Carbon RegisterEventHotKey API, which needs
/// no Accessibility permission.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var nextID: UInt32 = 1
    private var handlerInstalled = false

    struct Combo {
        let keyCode: Int
        let modifiers: Int
        let label: String
    }

    /// Returns false when the combo is already taken by another app.
    @discardableResult
    func register(_ combo: Combo, _ action: @escaping () -> Void) -> Bool {
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x5657_5354), id: nextID) // 'VWST'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(combo.keyCode), UInt32(combo.modifiers), id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs.append(ref)
        handlers[nextID] = action
        nextID += 1
        return true
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        handlers.removeAll()
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            let st = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            if st == noErr { DispatchQueue.main.async { HotKeyCenter.shared.fire(hk.id) } }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// Default shortcuts: the F-keys of the original (press fn on a Mac keyboard,
/// or turn on "Use F1, F2, etc. keys as standard function keys"), plus
/// Option-Command combos that work on any keyboard.
enum Shortcuts {
    typealias C = HotKeyCenter.Combo
    static let capture = [C(keyCode: kVK_F1, modifiers: 0, label: "F1"), C(keyCode: kVK_ANSI_1, modifiers: optionKey | cmdKey, label: "⌥⌘1")]
    static let quickCapture = [C(keyCode: kVK_F1, modifiers: shiftKey, label: "⇧F1"), C(keyCode: kVK_ANSI_2, modifiers: optionKey | cmdKey, label: "⌥⌘2")]
    static let pinClipboard = [C(keyCode: kVK_F3, modifiers: 0, label: "F3"), C(keyCode: kVK_ANSI_3, modifiers: optionKey | cmdKey, label: "⌥⌘3")]
    static let togglePins = [C(keyCode: kVK_F3, modifiers: shiftKey, label: "⇧F3"), C(keyCode: kVK_ANSI_3, modifiers: optionKey | cmdKey | shiftKey, label: "⇧⌥⌘3")]
    static let captureOCR = [C(keyCode: kVK_F4, modifiers: 0, label: "F4"), C(keyCode: kVK_ANSI_4, modifiers: optionKey | cmdKey, label: "⌥⌘4")]
    static let captureCopyText = [C(keyCode: kVK_F4, modifiers: shiftKey, label: "⇧F4"), C(keyCode: kVK_ANSI_4, modifiers: optionKey | cmdKey | shiftKey, label: "⇧⌥⌘4")]
}
