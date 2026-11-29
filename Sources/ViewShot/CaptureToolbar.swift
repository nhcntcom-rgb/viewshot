import AppKit

/// Dark toolbar under the chosen area: drawing tools, colours, then actions.
final class CaptureToolbar: NSVisualEffectView {
    enum Action { case undo, ocr, pin, save, copy, cancel }

    var onTool: ((Tool?) -> Void)?
    var onColor: ((NSColor) -> Void)?
    var onAction: ((Action) -> Void)?

    private var toolButtons: [Tool: NSButton] = [:]
    private var colorButtons: [NSButton] = []
    private static let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]

    init(textAvailable: Bool) {
        super.init(frame: .zero)
        material = .hudWindow
        appearance = NSAppearance(named: .vibrantDark)
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8

        var views: [NSView] = []
        for t in Tool.allCases {
            let b = button(t.symbol, t.tip, #selector(toolTapped(_:)))
            b.setButtonType(.pushOnPushOff)
            b.tag = t.rawValue
            toolButtons[t] = b
            views.append(b)
        }
        views.append(separator())
        for (i, c) in Self.colors.enumerated() {
            let b = NSButton(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
            b.isBordered = false
            b.title = ""
            b.wantsLayer = true
            b.layer?.backgroundColor = c.cgColor
            b.layer?.cornerRadius = 8
            b.layer?.borderColor = NSColor.white.cgColor
            b.layer?.borderWidth = i == 0 ? 2 : 0.5
            b.tag = i
            b.target = self
            b.action = #selector(colorTapped(_:))
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 16).isActive = true
            b.heightAnchor.constraint(equalToConstant: 16).isActive = true
            colorButtons.append(b)
            views.append(b)
        }
        views.append(separator())
        views.append(button("arrow.uturn.backward", L.undo + " (⌘Z)", #selector(undoTapped)))
        if textAvailable { views.append(button("text.viewfinder", L.ocr + " (⌘O)", #selector(ocrTapped))) }
        views.append(button("pin", L.pin + " (⌘T)", #selector(pinTapped)))
        views.append(button("square.and.arrow.down", L.save + " (⌘S)", #selector(saveTapped)))
        views.append(button("xmark", L.cancel + " (Esc)", #selector(cancelTapped)))
        views.append(button("checkmark", L.copy + " (Enter)", #selector(copyTapped)))

        let stack = NSStackView(views: views)
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: tip)!
        let b = NSButton(image: img, target: self, action: action)
        b.bezelStyle = .regularSquare
        b.isBordered = false
        b.toolTip = tip
        b.contentTintColor = .white
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 28).isActive = true
        b.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return b
    }

    private func separator() -> NSView {
        let v = NSBox()
        v.boxType = .separator
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: 6).isActive = true
        return v
    }

    func select(_ tool: Tool?) {
        for (t, b) in toolButtons {
            b.state = t == tool ? .on : .off
            b.contentTintColor = t == tool ? .controlAccentColor : .white
        }
    }

    @objc private func toolTapped(_ sender: NSButton) {
        let t = Tool(rawValue: sender.tag)
        let chosen = sender.state == .on ? t : nil
        select(chosen)
        onTool?(chosen)
    }

    @objc private func colorTapped(_ sender: NSButton) {
        colorButtons.forEach { $0.layer?.borderWidth = $0 === sender ? 2 : 0.5 }
        onColor?(Self.colors[sender.tag])
    }

    @objc private func undoTapped() { onAction?(.undo) }
    @objc private func ocrTapped() { onAction?(.ocr) }
    @objc private func pinTapped() { onAction?(.pin) }
    @objc private func saveTapped() { onAction?(.save) }
    @objc private func copyTapped() { onAction?(.copy) }
    @objc private func cancelTapped() { onAction?(.cancel) }
}
