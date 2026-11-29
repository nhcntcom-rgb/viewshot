import AppKit
import ScreenCaptureKit

/// Freezes one display into a CGImage (native pixels) with ScreenCaptureKit and
/// lists the on-screen window frames for window detection.
enum ScreenGrabber {
    enum GrabError: LocalizedError {
        case noDisplay
        var errorDescription: String? { "Display not found" }
    }

    static func screenUnderMouse() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    static func hasPermission() -> Bool { CGPreflightScreenCaptureAccess() }

    static func grab(_ screen: NSScreen) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let id = screen.displayID, let display = content.displays.first(where: { $0.displayID == id }) else { throw GrabError.noDisplay }
        let config = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        config.width = Int(CGFloat(display.width) * scale)
        config.height = Int(CGFloat(display.height) * scale)
        config.showsCursor = false
        config.captureResolution = .best
        let filter = SCContentFilter(display: display, excludingWindows: [])
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Frames of normal on-screen windows, front to back, in CoreGraphics global coordinates.
    static func windowFrames() -> [CGRect] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        return info.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  (w[kCGWindowLayer as String] as? Int ?? 0) < 25, // skip menu bar, Dock, overlays
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width > 24, r.height > 24 else { return nil }
            return r
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
