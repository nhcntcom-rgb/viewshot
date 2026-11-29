import CoreGraphics

/// Geometry helpers shared by the capture overlay. All rects here are in a
/// top-left origin space (flipped view coordinates or CoreGraphics global
/// display coordinates).
public enum Geometry {
    /// Rect spanned by two points, whatever the drag direction.
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Converts a rect in CoreGraphics global coordinates (origin at the top-left
    /// of the primary display, y down) into the flipped local space of a screen
    /// whose Cocoa frame (origin bottom-left of the primary display, y up) is given.
    public static func globalToScreenLocal(_ r: CGRect, screenFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        let screenTop = primaryHeight - screenFrame.maxY
        return CGRect(x: r.minX - screenFrame.minX, y: r.minY - screenTop, width: r.width, height: r.height)
    }

    /// Keeps `r` inside `bounds`, moving it first and shrinking only if it is bigger.
    public static func clampMove(_ r: CGRect, into bounds: CGRect) -> CGRect {
        var out = r
        out.size.width = min(out.width, bounds.width)
        out.size.height = min(out.height, bounds.height)
        out.origin.x = max(bounds.minX, min(out.minX, bounds.maxX - out.width))
        out.origin.y = max(bounds.minY, min(out.minY, bounds.maxY - out.height))
        return out
    }

    /// Pixel rect for a point rect at a backing scale, rounded outward to whole pixels.
    public static func pixelRect(_ r: CGRect, scale: CGFloat) -> CGRect {
        let x0 = (r.minX * scale).rounded(.down), y0 = (r.minY * scale).rounded(.down)
        let x1 = (r.maxX * scale).rounded(.up), y1 = (r.maxY * scale).rounded(.up)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    public enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    /// Centre points of the eight resize handles of `r` (flipped space).
    public static func handlePoints(_ r: CGRect) -> [(Handle, CGPoint)] {
        [(.topLeft, CGPoint(x: r.minX, y: r.minY)), (.top, CGPoint(x: r.midX, y: r.minY)),
         (.topRight, CGPoint(x: r.maxX, y: r.minY)), (.right, CGPoint(x: r.maxX, y: r.midY)),
         (.bottomRight, CGPoint(x: r.maxX, y: r.maxY)), (.bottom, CGPoint(x: r.midX, y: r.maxY)),
         (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)), (.left, CGPoint(x: r.minX, y: r.midY))]
    }

    public static func hitHandle(_ r: CGRect, at p: CGPoint, tolerance: CGFloat = 6) -> Handle? {
        for (h, c) in handlePoints(r) where abs(c.x - p.x) <= tolerance && abs(c.y - p.y) <= tolerance {
            return h
        }
        return nil
    }

    /// Resizes `r` by dragging `handle` to `p`; the result is normalized.
    public static func resize(_ r: CGRect, handle: Handle, to p: CGPoint) -> CGRect {
        var x0 = r.minX, y0 = r.minY, x1 = r.maxX, y1 = r.maxY
        switch handle {
        case .topLeft: x0 = p.x; y0 = p.y
        case .top: y0 = p.y
        case .topRight: x1 = p.x; y0 = p.y
        case .right: x1 = p.x
        case .bottomRight: x1 = p.x; y1 = p.y
        case .bottom: y1 = p.y
        case .bottomLeft: x0 = p.x; y1 = p.y
        case .left: x0 = p.x
        }
        return rect(from: CGPoint(x: x0, y: y0), to: CGPoint(x: x1, y: y1))
    }

    /// Candidate rects under the cursor for "pick a bigger or smaller window":
    /// rects containing `p`, smallest first, the full screen always last.
    public static func candidates(at p: CGPoint, windows: [CGRect], screen: CGRect) -> [CGRect] {
        var list = windows.filter { $0.contains(p) }.map { $0.intersection(screen) }.filter { !$0.isNull && !$0.isEmpty }
        list.sort { $0.width * $0.height < $1.width * $1.height }
        var unique: [CGRect] = []
        for r in list where !unique.contains(r) { unique.append(r) }
        if unique.last != screen { unique.append(screen) }
        return unique
    }
}
