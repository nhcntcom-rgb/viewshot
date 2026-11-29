import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var capture: CaptureController?
    private var busy = false
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildStatusItem()
        registerHotKeys()
        if !ScreenGrabber.hasPermission() { CGRequestScreenCaptureAccess() }
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: "SnipLite")
        let m = NSMenu()
        func add(_ title: String, _ sel: Selector, _ hint: [HotKeyCenter.Combo]) {
            let label = hint.isEmpty ? title : "\(title)    \(hint.map(\.label).joined(separator: " / "))"
            let item = NSMenuItem(title: label, action: sel, keyEquivalent: "")
            item.target = self
            m.addItem(item)
        }
        add(L.capture, #selector(startCapture), Shortcuts.capture)
        add(L.quickCapture, #selector(quickCapture), Shortcuts.quickCapture)
        add(L.captureOCR, #selector(startCaptureOCR), Shortcuts.captureOCR)
        add(L.captureCopyText, #selector(startCaptureCopyText), Shortcuts.captureCopyText)
        m.addItem(.separator())
        add(L.pinClipboard, #selector(pinClipboard), Shortcuts.pinClipboard)
        add(L.togglePins, #selector(togglePins), Shortcuts.togglePins)
        add(L.closePins, #selector(closePins), [])
        m.addItem(.separator())
        add(L.settings, #selector(openSettings), [])
        m.addItem(NSMenuItem(title: L.quit, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = m
    }

    private func registerHotKeys() {
        let c = HotKeyCenter.shared
        var failed: [String] = []
        func reg(_ combos: [HotKeyCenter.Combo], _ action: @escaping () -> Void) {
            for combo in combos where !c.register(combo, action) { failed.append(combo.label) }
        }
        reg(Shortcuts.capture) { [weak self] in self?.startCapture() }
        reg(Shortcuts.quickCapture) { [weak self] in self?.quickCapture() }
        reg(Shortcuts.pinClipboard) { [weak self] in self?.pinClipboard() }
        reg(Shortcuts.togglePins) { [weak self] in self?.togglePins() }
        reg(Shortcuts.captureOCR) { [weak self] in self?.startCaptureOCR() }
        reg(Shortcuts.captureCopyText) { [weak self] in self?.startCaptureCopyText() }
        if !failed.isEmpty { Toast.show(L.hotkeyFailed + failed.joined(separator: ", "), seconds: 5) }
    }

    // MARK: Actions

    @objc func startCapture() { begin(.normal) }
    @objc func startCaptureOCR() { begin(.readText) }
    @objc func startCaptureCopyText() { begin(.copyText) }

    private func begin(_ intent: CaptureIntent) {
        guard capture == nil, !busy else { return }
        guard ensurePermission() else { return }
        busy = true
        let screen = ScreenGrabber.screenUnderMouse()
        let windows = ScreenGrabber.windowFrames()
        Task { @MainActor in
            defer { busy = false }
            do {
                let image = try await ScreenGrabber.grab(screen)
                let c = CaptureController(screen: screen, image: image, windows: windows, intent: intent)
                c.onFinish = { [weak self] in self?.capture = nil }
                capture = c
                c.show()
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    /// Shift+F1: the screen under the mouse straight into the save folder.
    @objc func quickCapture() {
        guard !busy, ensurePermission() else { return }
        busy = true
        let screen = ScreenGrabber.screenUnderMouse()
        Task { @MainActor in
            defer { busy = false }
            do {
                let url = try Output.saveToFolder(try await ScreenGrabber.grab(screen))
                Toast.show("\(L.saved): \(url.lastPathComponent)")
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    @objc func pinClipboard() {
        if !PinManager.shared.pinClipboard() { NSSound.beep() }
    }

    @objc func togglePins() { PinManager.shared.toggleAll() }
    @objc func closePins() { PinManager.shared.closeAll() }

    @objc func openSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindow.make() }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func ensurePermission() -> Bool {
        if ScreenGrabber.hasPermission() { return true }
        CGRequestScreenCaptureAccess()
        let a = NSAlert()
        a.messageText = L.permissionTitle
        a.informativeText = L.permissionBody
        a.addButton(withTitle: L.openSettings)
        a.addButton(withTitle: L.cancel)
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        return false
    }
}
