import AppKit

/// Keeps track of the pins floating on screen.
final class PinManager {
    static let shared = PinManager()
    private(set) var pins: [PinWindow] = []
    private var hidden = false

    func pin(image: CGImage, scale: CGFloat, at frame: CGRect? = nil) {
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let origin = frame?.origin ?? {
            let s = ScreenGrabber.screenUnderMouse().visibleFrame
            return CGPoint(x: s.midX - size.width / 2, y: s.midY - size.height / 2)
        }()
        let p = PinWindow(image: image, scale: scale, frame: CGRect(origin: origin, size: size))
        p.onClose = { [weak self, weak p] in self?.pins.removeAll { $0 === p } }
        pins.append(p)
        hidden = false
        pins.forEach { $0.orderFrontRegardless() }
    }

    /// Pins whatever is on the clipboard: an image, else text rendered as a card.
    func pinClipboard() -> Bool {
        let pb = NSPasteboard.general
        if let img = NSImage(pasteboard: pb), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let scale = img.size.width > 0 ? CGFloat(cg.width) / img.size.width : 1
            pin(image: cg, scale: max(1, scale))
            return true
        }
        if let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty,
           let cg = Self.renderText(s) {
            pin(image: cg, scale: 2)
            return true
        }
        return false
    }

    func toggleAll() {
        hidden.toggle()
        pins.forEach { hidden ? $0.orderOut(nil) : $0.orderFrontRegardless() }
    }

    func closeAll() { pins.forEach { $0.close() } }

    static func renderText(_ s: String) -> CGImage? {
        let font = NSFont.systemFont(ofSize: 14)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let str = NSAttributedString(string: String(s.prefix(5000)), attributes: attrs)
        let bound = str.boundingRect(with: CGSize(width: 480, height: 4000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = CGSize(width: ceil(bound.width) + 24, height: ceil(bound.height) + 20)
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSColor(calibratedRed: 1, green: 0.98, blue: 0.85, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        str.draw(with: CGRect(x: 12, y: 10, width: size.width - 24, height: size.height - 20), options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}

/// A capture floating above every window. Drag to move, wheel to zoom,
/// double-click or Esc to close, right click for more.
final class PinWindow: NSPanel {
    let image: CGImage
    let scale: CGFloat
    private var zoom: CGFloat = 1
    private let baseSize: CGSize
    var onClose: (() -> Void)?

    init(image: CGImage, scale: CGFloat, frame: CGRect) {
        self.image = image
        self.scale = scale
        self.baseSize = frame.size
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = PinView(frame: CGRect(origin: .zero, size: frame.size))
        v.image = Output.nsImage(image, scale: scale)
        v.owner = self
        contentView = v
    }

    override var canBecomeKey: Bool { true }

    func zoom(by factor: CGFloat, around screenPoint: CGPoint) {
        let newZoom = max(0.1, min(8, zoom * factor))
        guard newZoom != zoom else { return }
        let old = frame
        let size = CGSize(width: baseSize.width * newZoom, height: baseSize.height * newZoom)
        // Keep the point under the cursor in place.
        let fx = (screenPoint.x - old.minX) / old.width, fy = (screenPoint.y - old.minY) / old.height
        let origin = CGPoint(x: screenPoint.x - size.width * fx, y: screenPoint.y - size.height * fy)
        zoom = newZoom
        setFrame(CGRect(origin: origin, size: size), display: true)
    }

    func resetZoom() { zoom(by: 1 / zoom, around: CGPoint(x: frame.midX, y: frame.midY)) }

    override func close() {
        super.close()
        onClose?()
    }

    override func cancelOperation(_ sender: Any?) { close() }

    @objc func copyImage() { Output.copy(image, scale: scale) }
    @objc func saveImage() { _ = Output.saveWithDialog(image) }
    @objc func readText() {
        let anchor = frame
        TextRecognizer.recognize(image) { result in
            if case .success(let boxes) = result { TextPanel.show(boxes: boxes, near: anchor) }
        }
    }
    @objc func setOpacity(_ sender: NSMenuItem) { alphaValue = CGFloat(sender.tag) / 100 }
    @objc func closePin() { close() }
    @objc func closeAllPins() { PinManager.shared.closeAll() }
    @objc func actualSize() { resetZoom() }
}

final class PinView: NSView {
    var image: NSImage?
    weak var owner: PinWindow?

    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: bounds)
        NSColor.controlAccentColor.withAlphaComponent(0.6).setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }

    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { owner?.close(); return }
        owner?.makeKey()
        super.mouseDown(with: e)
    }

    override func scrollWheel(with e: NSEvent) {
        guard let w = owner, e.scrollingDeltaY != 0 else { return }
        w.zoom(by: e.scrollingDeltaY > 0 ? 1.1 : 1 / 1.1, around: NSEvent.mouseLocation)
    }

    override func keyDown(with e: NSEvent) {
        guard let w = owner else { return }
        let cmd = e.modifierFlags.contains(.command)
        switch (cmd, e.charactersIgnoringModifiers?.lowercased()) {
        case (true, "c"): w.copyImage()
        case (true, "s"): w.saveImage()
        case (true, "o"): w.readText()
        case (true, "w"): w.close()
        case (false, "0"): w.resetZoom()
        default:
            if e.keyCode == 53 { w.close() } else { super.keyDown(with: e) }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let w = owner else { return nil }
        let m = NSMenu()
        func add(_ title: String, _ sel: Selector, _ key: String = "") {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.target = w
            m.addItem(i)
        }
        add(L.copy, #selector(PinWindow.copyImage), "c")
        add(L.save, #selector(PinWindow.saveImage), "s")
        add(L.ocr, #selector(PinWindow.readText), "o")
        add(L.t("Cỡ thật (100%)", "Actual size (100%)"), #selector(PinWindow.actualSize), "0")
        let opacity = NSMenuItem(title: L.t("Độ trong", "Opacity"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for pct in [100, 80, 60, 40] {
            let i = NSMenuItem(title: "\(pct)%", action: #selector(PinWindow.setOpacity(_:)), keyEquivalent: "")
            i.tag = pct
            i.target = w
            i.state = Int((w.alphaValue * 100).rounded()) == pct ? .on : .off
            sub.addItem(i)
        }
        opacity.submenu = sub
        m.addItem(opacity)
        m.addItem(.separator())
        add(L.close, #selector(PinWindow.closePin), "w")
        add(L.closePins, #selector(PinWindow.closeAllPins))
        return m
    }
}
