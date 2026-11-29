import AppKit
import ViewShotCore

/// What to do as soon as an area is chosen (F4 / Shift+F4 start a capture that reads text right away).
enum CaptureIntent { case normal, readText, copyText }

/// Full-screen borderless window showing the frozen screen; the user picks an
/// area, draws on it, then copies, saves, pins or reads its text.
final class CaptureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class CaptureController {
    let window: CaptureWindow
    let view: CaptureView
    let screen: NSScreen
    var onFinish: (() -> Void)?

    init(screen: NSScreen, image: CGImage, windows: [CGRect], intent: CaptureIntent) {
        self.screen = screen
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let local = windows.map { Geometry.globalToScreenLocal($0, screenFrame: screen.frame, primaryHeight: primaryHeight) }
        view = CaptureView(frame: CGRect(origin: .zero, size: screen.frame.size), image: image,
                           scale: screen.backingScaleFactor, windows: local, intent: intent)
        window = CaptureWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        window.level = .screenSaver
        window.isOpaque = true
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.acceptsMouseMovedEvents = true
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.controller = self
    }

    func show() {
        window.setFrame(screen.frame, display: false)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSCursor.crosshair.set()
    }

    func close() {
        window.orderOut(nil)
        window.close()
        NSCursor.arrow.set()
        onFinish?()
    }

    /// Hides the overlay while a modal dialog runs; `restore` brings it back.
    func hideTemporarily() { window.orderOut(nil) }
    func restore() { show() }
}

final class CaptureView: NSView, NSTextFieldDelegate {
    weak var controller: CaptureController?
    let image: CGImage
    let scale: CGFloat
    let windows: [CGRect]
    let intent: CaptureIntent

    private enum Phase { case choosing, chosen }
    private enum Drag { case none, creating(CGPoint), moving(CGPoint, CGRect), resizing(Geometry.Handle), drawing }

    private var phase = Phase.choosing
    private var drag = Drag.none
    private var selection = CGRect.zero
    private var mouse = CGPoint.zero
    private var candidates: [CGRect] = []
    private var candidateIndex = 0
    private var annotations: [Annotation] = []
    private var current: Annotation?
    private var tool: Tool?
    private var color = NSColor.systemRed
    private var lineWidth: CGFloat = 3
    private var toolbar: CaptureToolbar?
    private var textField: NSTextField?
    private var hint: String?

    init(frame: CGRect, image: CGImage, scale: CGFloat, windows: [CGRect], intent: CaptureIntent) {
        self.image = image
        self.scale = scale
        self.windows = windows
        self.intent = intent
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
        if let w = window { mouse = convert(w.mouseLocationOutsideOfEventStream, from: nil) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let w = window {
            mouse = convert(w.mouseLocationOutsideOfEventStream, from: nil)
            updateCandidates()
        }
    }

    // MARK: Drawing

    private var hovered: CGRect? { phase == .choosing && candidates.indices.contains(candidateIndex) ? candidates[candidateIndex] : nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawFlipped(ctx, image, in: bounds)
        let focus: CGRect? = {
            if case .creating = drag { return selection }
            return phase == .chosen ? selection : hovered
        }()
        // Dim everything outside the focus rect.
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.addRect(bounds)
        if let f = focus { ctx.addRect(f) }
        ctx.fillPath(using: .evenOdd)

        if phase == .chosen || isCreating {
            ctx.saveGState()
            ctx.clip(to: selection)
            for a in annotations + (current.map { [$0] } ?? []) { a.draw(ctx, base: image, viewSize: bounds.size, clip: selection) }
            ctx.restoreGState()
        }
        if let f = focus, !f.isEmpty {
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(phase == .chosen ? 1.5 : 2)
            ctx.stroke(f.insetBy(dx: -0.75, dy: -0.75))
            if phase == .chosen && tool == nil { drawHandles(ctx) }
            drawSizeLabel(for: f)
        }
        if phase == .choosing && Preferences.magnifier && !isCreating { drawMagnifier(ctx) }
        if let hint { drawHint(hint) }
    }

    private var isCreating: Bool { if case .creating = drag { return true }; return false }

    private func drawHandles(_ ctx: CGContext) {
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(1)
        for (_, p) in Geometry.handlePoints(selection) {
            let r = CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)
            ctx.fill(r)
            ctx.stroke(r)
        }
    }

    private func drawSizeLabel(for r: CGRect) {
        let px = Geometry.pixelRect(r, scale: scale)
        let s = "\(Int(px.width)) × \(Int(px.height))" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
        let size = s.size(withAttributes: attrs)
        var o = CGPoint(x: r.minX, y: r.minY - size.height - 8)
        if o.y < 2 { o.y = r.minY + 4; o.x += 4 }
        let bg = CGRect(x: o.x, y: o.y, width: size.width + 10, height: size.height + 4)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        s.draw(at: CGPoint(x: o.x + 5, y: o.y + 2), withAttributes: attrs)
    }

    /// Zoomed pixels around the cursor with the colour under it.
    private func drawMagnifier(_ ctx: CGContext) {
        let cells: CGFloat = 15, cell: CGFloat = 8, side = cells * cell
        let pxX = Int(mouse.x * scale), pxY = Int(mouse.y * scale)
        let half = Int(cells) / 2
        guard let crop = image.cropping(to: CGRect(x: pxX - half, y: pxY - half, width: Int(cells), height: Int(cells))) else { return }
        var origin = CGPoint(x: mouse.x + 20, y: mouse.y + 20)
        if origin.x + side > bounds.maxX { origin.x = mouse.x - 20 - side }
        if origin.y + side + 40 > bounds.maxY { origin.y = mouse.y - 20 - side - 40 }
        let box = CGRect(origin: origin, size: CGSize(width: side, height: side))
        ctx.saveGState()
        ctx.interpolationQuality = .none
        drawFlipped(ctx, crop, in: box)
        ctx.restoreGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(CGRect(x: box.midX - cell / 2, y: box.midY - cell / 2, width: cell, height: cell))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.stroke(box)

        let hex = pixelHex(atPixelX: pxX, y: pxY) ?? "-"
        let info = "\(Int(mouse.x * scale)), \(Int(mouse.y * scale))   \(hex)\n" + L.t("C: chép mã màu", "C: copy colour") as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.white]
        let bg = CGRect(x: box.minX, y: box.maxY, width: side, height: 34)
        NSColor.black.withAlphaComponent(0.75).setFill()
        bg.fill()
        info.draw(in: bg.insetBy(dx: 4, dy: 3), withAttributes: attrs)
    }

    private func drawHint(_ s: String) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]
        let size = (s as NSString).size(withAttributes: attrs)
        let r = CGRect(x: bounds.midX - size.width / 2 - 12, y: 40, width: size.width + 24, height: size.height + 12)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        (s as NSString).draw(at: CGPoint(x: r.minX + 12, y: r.minY + 6), withAttributes: attrs)
    }

    private func pixelHex(atPixelX x: Int, y: Int) -> String? {
        guard let one = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", px[0], px[1], px[2])
    }

    // MARK: Mouse

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: max(0, min(p.x, bounds.maxX)), y: max(0, min(p.y, bounds.maxY)))
    }

    private func updateCandidates() {
        candidates = Geometry.candidates(at: mouse, windows: windows, screen: bounds)
        candidateIndex = 0
    }

    override func mouseMoved(with e: NSEvent) {
        mouse = point(e)
        if phase == .choosing { updateCandidates() }
        updateCursor()
        needsDisplay = true
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    private func updateCursor() {
        guard phase == .chosen else { NSCursor.crosshair.set(); return }
        if tool != nil { (selection.contains(mouse) ? NSCursor.crosshair : NSCursor.arrow).set(); return }
        if let h = Geometry.hitHandle(selection, at: mouse) {
            switch h {
            case .left, .right: NSCursor.resizeLeftRight.set()
            case .top, .bottom: NSCursor.resizeUpDown.set()
            default: NSCursor.crosshair.set()
            }
        } else {
            (selection.contains(mouse) ? NSCursor.openHand : NSCursor.crosshair).set()
        }
    }

    override func mouseDown(with e: NSEvent) {
        let p = point(e)
        mouse = p
        commitText()
        if phase == .chosen {
            if let tool, selection.contains(p) {
                startAnnotation(tool, at: p)
                return
            }
            if tool == nil, let h = Geometry.hitHandle(selection, at: p) { drag = .resizing(h); return }
            if tool == nil, selection.contains(p) { drag = .moving(p, selection); return }
            if tool != nil { return }
            // Outside the area with no tool: start a new one.
            annotations.removeAll()
            phase = .choosing
            hideToolbar()
        }
        drag = .creating(p)
        selection = CGRect(origin: p, size: .zero)
    }

    override func mouseDragged(with e: NSEvent) {
        let p = point(e)
        mouse = p
        switch drag {
        case .creating(let start):
            selection = Geometry.rect(from: start, to: p)
        case .moving(let start, let original):
            selection = Geometry.clampMove(original.offsetBy(dx: p.x - start.x, dy: p.y - start.y), into: bounds)
        case .resizing(let h):
            selection = Geometry.resize(selection, handle: h, to: p).intersection(bounds)
        case .drawing:
            guard let a = current else { break }
            if a.tool == .pen || a.tool == .highlighter { a.points.append(p) } else { a.points[a.points.count - 1] = p }
        case .none:
            break
        }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        switch drag {
        case .creating(let start):
            let p = point(e)
            if hypot(p.x - start.x, p.y - start.y) < 4 {
                // A click takes the window (or screen) under the cursor.
                selection = hovered ?? bounds
            }
            choose()
        case .drawing:
            finishAnnotation()
        case .moving, .resizing:
            positionToolbar()
        case .none:
            break
        }
        drag = .none
        needsDisplay = true
    }

    override func rightMouseDown(with e: NSEvent) {
        // Right click steps back: drop the area, or cancel when there is none.
        if phase == .chosen {
            phase = .choosing
            annotations.removeAll()
            tool = nil
            hideToolbar()
            updateCandidates()
            needsDisplay = true
        } else {
            controller?.close()
        }
    }

    override func otherMouseDown(with e: NSEvent) {
        if phase == .chosen { pin() }
    }

    override func scrollWheel(with e: NSEvent) {
        guard phase == .choosing, !candidates.isEmpty else { return }
        // Wheel up picks a bigger window, wheel down a smaller one.
        if e.scrollingDeltaY > 0 { candidateIndex = min(candidateIndex + 1, candidates.count - 1) }
        else if e.scrollingDeltaY < 0 { candidateIndex = max(candidateIndex - 1, 0) }
        needsDisplay = true
    }

    private func choose() {
        selection = selection.intersection(bounds)
        guard selection.width >= 2, selection.height >= 2 else {
            phase = .choosing
            return
        }
        phase = .chosen
        switch intent {
        case .readText: readText()
        case .copyText: copyText()
        case .normal: showToolbar()
        }
    }

    // MARK: Annotations

    private func startAnnotation(_ tool: Tool, at p: CGPoint) {
        let a = Annotation(tool: tool, color: color, width: lineWidth, start: p)
        switch tool {
        case .text:
            beginText(at: p)
        case .counter:
            a.number = annotations.filter { $0.tool == .counter }.count + 1
            annotations.append(a)
            needsDisplay = true
        default:
            current = a
            drag = .drawing
        }
    }

    private func finishAnnotation() {
        guard let a = current else { return }
        current = nil
        let tiny = a.tool == .pen || a.tool == .highlighter ? a.points.count < 2 : (a.rect.width < 3 && a.rect.height < 3)
        if tiny { return }
        if a.tool == .mosaic { a.mosaicImage = Annotation.pixelate(image, rect: a.rect.intersection(selection), viewSize: bounds.size) }
        annotations.append(a)
    }

    private func beginText(at p: CGPoint) {
        let probe = Annotation(tool: .text, color: color, width: lineWidth, start: p)
        let f = NSTextField(frame: CGRect(x: p.x, y: p.y, width: 240, height: probe.textFont.pointSize + 10))
        f.font = probe.textFont
        f.textColor = color
        f.backgroundColor = NSColor.white.withAlphaComponent(0.85)
        f.isBordered = true
        f.focusRingType = .none
        f.delegate = self
        f.placeholderString = L.t("Gõ chữ, Enter để xong", "Type, Enter when done")
        addSubview(f)
        window?.makeFirstResponder(f)
        textField = f
    }

    private func commitText() {
        guard let f = textField else { return }
        textField = nil
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        f.removeFromSuperview()
        window?.makeFirstResponder(self)
        guard !s.isEmpty else { return }
        let a = Annotation(tool: .text, color: color, width: lineWidth, start: CGPoint(x: f.frame.minX + 2, y: f.frame.minY + 4))
        a.text = s
        annotations.append(a)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { commitText(); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            textField?.stringValue = ""
            commitText()
            return true
        }
        return false
    }

    func undo() {
        guard !annotations.isEmpty else { return }
        annotations.removeLast()
        needsDisplay = true
    }

    // MARK: Toolbar

    private func showToolbar() {
        if toolbar == nil {
            let t = CaptureToolbar(textAvailable: true)
            t.onTool = { [weak self] in self?.tool = $0; self?.needsDisplay = true }
            t.onColor = { [weak self] in self?.color = $0 }
            t.onAction = { [weak self] in self?.perform($0) }
            addSubview(t)
            toolbar = t
        }
        toolbar?.isHidden = false
        toolbar?.select(tool)
        positionToolbar()
    }

    private func hideToolbar() { toolbar?.isHidden = true }

    private func positionToolbar() {
        guard let t = toolbar, !t.isHidden else { return }
        let size = t.fittingSize
        var o = CGPoint(x: selection.maxX - size.width, y: selection.maxY + 8)
        if o.y + size.height > bounds.maxY - 4 { o.y = selection.minY - size.height - 8 }
        if o.y < 4 { o.y = selection.maxY - size.height - 8 }
        o.x = max(4, min(o.x, bounds.maxX - size.width - 4))
        t.frame = CGRect(origin: o, size: size)
    }

    func perform(_ action: CaptureToolbar.Action) {
        switch action {
        case .undo: undo()
        case .copy: copyCapture()
        case .save: save()
        case .pin: pin()
        case .ocr: readText()
        case .cancel: controller?.close()
        }
    }

    // MARK: Output

    /// Pixels of the area with the marks burnt in.
    func render() -> CGImage? {
        commitText()
        let px = Geometry.pixelRect(selection, scale: scale)
        guard px.width >= 1, px.height >= 1,
              let ctx = CGContext(data: nil, width: Int(px.width), height: Int(px.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        // Top-left origin, one unit = one view point, origin at the area's corner.
        ctx.translateBy(x: 0, y: px.height)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -px.minX / scale, y: -px.minY / scale)
        let area = CGRect(x: px.minX / scale, y: px.minY / scale, width: px.width / scale, height: px.height / scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        drawFlipped(ctx, image, in: bounds)
        ctx.clip(to: area)
        annotations.forEach { $0.draw(ctx, base: image, viewSize: bounds.size, clip: area) }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// The area in screen coordinates, to place pins and panels where it was.
    private var selectionOnScreen: CGRect {
        guard let w = window else { return .zero }
        return w.convertToScreen(convert(selection, to: nil))
    }

    func copyCapture() {
        guard let cg = render() else { return }
        Output.copy(cg, scale: scale)
        Output.autoSaveIfWanted(cg)
        controller?.close()
    }

    func save() {
        guard let cg = render() else { return }
        controller?.hideTemporarily()
        if Output.saveWithDialog(cg) { controller?.close() } else { controller?.restore() }
    }

    func pin() {
        guard let cg = render() else { return }
        let frame = selectionOnScreen
        Output.autoSaveIfWanted(cg)
        controller?.close()
        PinManager.shared.pin(image: cg, scale: scale, at: frame)
    }

    func readText() {
        guard let cg = render() else { return }
        let anchor = selectionOnScreen
        controller?.close()
        TextRecognizer.recognize(cg) { result in
            switch result {
            case .success(let boxes): TextPanel.show(boxes: boxes, near: anchor)
            case .failure(let err): NSAlert(error: err).runModal()
            }
        }
    }

    func copyText() {
        guard let cg = render() else { return }
        controller?.close()
        TextRecognizer.recognize(cg) { result in
            if case .success(let boxes) = result, !boxes.isEmpty {
                Output.copyText(TextLayout.plainText(boxes))
                Toast.show(L.textCopied)
            } else {
                Toast.show(L.noText)
            }
        }
    }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        let step: CGFloat = shift ? 10 : 1
        switch e.keyCode {
        case 53: controller?.close(); return // Esc
        case 36, 76: if phase == .chosen { copyCapture() }; return // Return, Enter
        case 123: nudge(-step, 0); return
        case 124: nudge(step, 0); return
        case 125: nudge(0, step); return
        case 126: nudge(0, -step); return
        default: break
        }
        if cmd {
            switch key {
            case "s": if phase == .chosen { save() }
            case "t": if phase == .chosen { pin() }
            case "o": if phase == .chosen { readText() }
            case "c": if phase == .chosen && shift { copyText() } else if phase == .chosen { copyCapture() }
            case "z": undo()
            default: super.keyDown(with: e)
            }
            return
        }
        switch key {
        case "w": nudge(0, -step)
        case "a": nudge(-step, 0)
        case "s": nudge(0, step)
        case "d": nudge(step, 0)
        case "c" where phase == .choosing:
            if let hex = pixelHex(atPixelX: Int(mouse.x * scale), y: Int(mouse.y * scale)) {
                Output.copyText(hex)
                hint = L.t("Đã chép \(hex)", "Copied \(hex)")
                needsDisplay = true
            }
        case "[": lineWidth = max(1, lineWidth - 1)
        case "]": lineWidth = min(20, lineWidth + 1)
        default: super.keyDown(with: e)
        }
    }

    /// Arrow keys / WASD: move the cursor while choosing, the area once chosen.
    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        if phase == .chosen {
            selection = Geometry.clampMove(selection.offsetBy(dx: dx, dy: dy), into: bounds)
            positionToolbar()
        } else if let w = window, let screen = w.screen {
            mouse = CGPoint(x: max(0, min(mouse.x + dx, bounds.maxX - 1)), y: max(0, min(mouse.y + dy, bounds.maxY - 1)))
            // CGWarpMouseCursorPosition takes global top-left coordinates.
            let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
            let global = CGPoint(x: screen.frame.minX + mouse.x, y: primaryHeight - screen.frame.maxY + mouse.y)
            CGWarpMouseCursorPosition(global)
            CGAssociateMouseAndMouseCursorPosition(1)
            updateCandidates()
        }
        needsDisplay = true
    }
}
