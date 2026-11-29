import AppKit
import Vision
import ViewShotCore

/// On-device text recognition with the Vision framework (nothing leaves the Mac).
enum TextRecognizer {
    static func recognize(_ cg: CGImage, completion: @escaping (Result<[TextBox], Error>) -> Void) {
        let request = VNRecognizeTextRequest { req, err in
            if let err { DispatchQueue.main.async { completion(.failure(err)) }; return }
            let boxes = (req.results as? [VNRecognizedTextObservation] ?? []).compactMap { obs -> TextBox? in
                guard let best = obs.topCandidates(1).first else { return nil }
                // Vision boxes are normalized with origin bottom-left; flip to top-left.
                let b = obs.boundingBox
                return TextBox(text: best.string, box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
            }
            DispatchQueue.main.async { completion(.success(boxes)) }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let pref = Preferences.ocrLanguage
        if pref == "auto" {
            request.automaticallyDetectsLanguage = true
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            request.recognitionLanguages = ["vi-VT", "en-US", "zh-Hans", "ja-JP", "ko-KR"].filter { supported.contains($0) }
        } else {
            request.recognitionLanguages = [pref]
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) }
            catch { DispatchQueue.main.async { completion(.failure(error)) } }
        }
    }
}

/// Floating panel with the recognized text: editable, selectable, copyable.
final class TextPanel: NSPanel {
    private static var open: [TextPanel] = []
    private let textView = NSTextView()
    private var boxes: [TextBox] = []

    static func show(boxes: [TextBox], near anchor: CGRect?) {
        let p = TextPanel(boxes: boxes)
        if let anchor { p.setFrameTopLeftPoint(CGPoint(x: anchor.maxX + 12, y: anchor.maxY)) } else { p.center() }
        open.append(p)
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    private init(boxes: [TextBox]) {
        self.boxes = boxes
        super.init(contentRect: CGRect(x: 0, y: 0, width: 420, height: 320),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        title = L.ocr
        level = .floating
        isReleasedWhenClosed = false
        let text = TextLayout.plainText(boxes)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = textView
        textView.isEditable = true
        textView.isRichText = false
        textView.font = .systemFont(ofSize: 14)
        textView.string = text.isEmpty ? L.noText : text
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true

        let copyBtn = NSButton(title: L.copy, target: self, action: #selector(copyText))
        copyBtn.keyEquivalent = "\r"
        let mdBtn = NSButton(title: L.copyMarkdown, target: self, action: #selector(copyMarkdown))
        mdBtn.isEnabled = TextLayout.markdownTable(boxes) != nil
        let buttons = NSStackView(views: [mdBtn, copyBtn])
        let stack = NSStackView(views: [scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
        contentView = stack
    }

    @objc private func copyText() { Output.copyText(textView.string) }
    @objc private func copyMarkdown() { if let md = TextLayout.markdownTable(boxes) { Output.copyText(md) } }

    override func close() {
        super.close()
        TextPanel.open.removeAll { $0 === self }
    }
}
