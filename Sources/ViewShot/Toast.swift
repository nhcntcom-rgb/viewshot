import AppKit

/// Small notice near the bottom right that fades out by itself.
enum Toast {
    private static var window: NSPanel?

    static func show(_ message: String, seconds: Double = 2) {
        window?.close()
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        let size = label.fittingSize
        let frame = CGRect(x: 0, y: 0, width: size.width + 28, height: size.height + 16)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        let bg = NSView(frame: frame)
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        bg.layer?.cornerRadius = 8
        label.frame = CGRect(x: 14, y: 8, width: size.width, height: size.height)
        bg.addSubview(label)
        p.contentView = bg
        let vf = ScreenGrabber.screenUnderMouse().visibleFrame
        p.setFrameOrigin(CGPoint(x: vf.maxX - frame.width - 20, y: vf.minY + 20))
        p.orderFrontRegardless()
        window = p
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if window === p { p.close(); window = nil }
        }
    }
}
