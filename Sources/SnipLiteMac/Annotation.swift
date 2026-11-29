import AppKit

enum Tool: Int, CaseIterable {
    case rect, ellipse, arrow, pen, highlighter, text, counter, mosaic, spotlight

    var symbol: String {
        switch self {
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .mosaic: return "squareshape.split.3x3"
        case .spotlight: return "light.max"
        }
    }

    var tip: String {
        switch self {
        case .rect: return L.t("Hình chữ nhật", "Rectangle")
        case .ellipse: return L.t("Hình tròn", "Ellipse")
        case .arrow: return L.t("Mũi tên", "Arrow")
        case .pen: return L.t("Bút vẽ", "Pen")
        case .highlighter: return L.t("Bút dạ quang", "Highlighter")
        case .text: return L.t("Chữ", "Text")
        case .counter: return L.t("Đánh số", "Number")
        case .mosaic: return L.t("Làm mờ ô vuông", "Mosaic")
        case .spotlight: return L.t("Làm nổi vùng (tối phần còn lại)", "Spotlight (dim the rest)")
        }
    }
}

/// One drawn mark, stored in the overlay's flipped point coordinates.
final class Annotation {
    let tool: Tool
    var color: NSColor
    var width: CGFloat
    var points: [CGPoint]
    var text = ""
    var number = 0
    /// Pixelated copy of the area under a mosaic, made once the drag ends.
    var mosaicImage: CGImage?

    init(tool: Tool, color: NSColor, width: CGFloat, start: CGPoint) {
        self.tool = tool
        self.color = color
        self.width = width
        self.points = [start, start]
    }

    var rect: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    var textFont: NSFont { .systemFont(ofSize: max(14, width * 6), weight: .semibold) }

    /// Draws in the current flipped NSGraphicsContext.
    func draw(_ ctx: CGContext, base: CGImage, viewSize: CGSize, clip: CGRect) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        switch tool {
        case .rect:
            ctx.stroke(rect)
        case .ellipse:
            ctx.strokeEllipse(in: rect)
        case .arrow:
            drawArrow(ctx)
        case .pen, .highlighter:
            if tool == .highlighter {
                ctx.setStrokeColor(color.withAlphaComponent(0.35).cgColor)
                ctx.setLineWidth(width * 5)
                ctx.setLineCap(.square)
            }
            guard let first = points.first else { return }
            ctx.move(to: first)
            points.dropFirst().forEach { ctx.addLine(to: $0) }
            ctx.strokePath()
        case .text:
            let attrs: [NSAttributedString.Key: Any] = [.font: textFont, .foregroundColor: color]
            (text as NSString).draw(at: points[0], withAttributes: attrs)
        case .counter:
            let d = max(22, width * 7)
            let r = CGRect(x: points[0].x - d / 2, y: points[0].y - d / 2, width: d, height: d)
            ctx.fillEllipse(in: r)
            let s = "\(number)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: d * 0.55, weight: .bold), .foregroundColor: NSColor.white]
            let size = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
        case .mosaic:
            let r = rect.intersection(clip)
            guard !r.isNull, r.width > 1, r.height > 1 else { return }
            if let img = mosaicImage ?? Annotation.pixelate(base, rect: r, viewSize: viewSize) {
                ctx.interpolationQuality = .none
                drawFlipped(ctx, img, in: r)
            }
        case .spotlight:
            // Dim the whole selection except this rect (even-odd fill).
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor)
            ctx.addRect(clip)
            ctx.addEllipse(in: rect)
            ctx.fillPath(using: .evenOdd)
        }
    }

    private func drawArrow(_ ctx: CGContext) {
        guard let a = points.first, let b = points.last, a != b else { return }
        let angle = atan2(b.y - a.y, b.x - a.x)
        let head = max(12, width * 4)
        let base = CGPoint(x: b.x - cos(angle) * head * 0.8, y: b.y - sin(angle) * head * 0.8)
        ctx.move(to: a)
        ctx.addLine(to: base)
        ctx.strokePath()
        ctx.move(to: b)
        ctx.addLine(to: CGPoint(x: b.x - head * cos(angle - .pi / 7), y: b.y - head * sin(angle - .pi / 7)))
        ctx.addLine(to: CGPoint(x: b.x - head * cos(angle + .pi / 7), y: b.y - head * sin(angle + .pi / 7)))
        ctx.closePath()
        ctx.fillPath()
    }

    /// Area `rect` (view points) of `base`, scaled down then drawn with no smoothing.
    static func pixelate(_ base: CGImage, rect: CGRect, viewSize: CGSize, block: CGFloat = 10) -> CGImage? {
        let sx = CGFloat(base.width) / viewSize.width, sy = CGFloat(base.height) / viewSize.height
        let px = CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy).integral
        guard let crop = base.cropping(to: px) else { return nil }
        let w = max(1, Int(rect.width / block)), h = max(1, Int(rect.height / block))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

/// Draws a CGImage right side up into a flipped (top-left origin) context.
func drawFlipped(_ ctx: CGContext, _ image: CGImage, in r: CGRect) {
    ctx.saveGState()
    ctx.translateBy(x: r.minX, y: r.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
    ctx.restoreGState()
}
