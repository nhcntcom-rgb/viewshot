import AppKit
import UniformTypeIdentifiers
import ViewShotCore

/// Copy, save and file helpers for finished captures.
enum Output {
    static func nsImage(_ cg: CGImage, scale: CGFloat) -> NSImage {
        NSImage(cgImage: cg, size: CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    static func data(_ cg: CGImage, jpeg: Bool) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cg)
        return jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) : rep.representation(using: .png, properties: [:])
    }

    static func copy(_ cg: CGImage, scale: CGFloat) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        if let png = data(cg, jpeg: false) { item.setData(png, forType: .png) }
        if let tiff = nsImage(cg, scale: scale).tiffRepresentation { item.setData(tiff, forType: .tiff) }
        pb.writeObjects([item])
    }

    static func copyText(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    /// Writes into the default save folder with the chosen name pattern; returns the file.
    @discardableResult
    static func saveToFolder(_ cg: CGImage) throws -> URL {
        let jpeg = Preferences.useJPEG
        let url = FileNamer.uniqueURL(in: Preferences.saveFolder,
                                      base: FileNamer.baseName(pattern: Preferences.namePattern, date: Date()),
                                      ext: jpeg ? "jpg" : "png")
        guard let d = data(cg, jpeg: jpeg) else { throw CocoaError(.fileWriteUnknown) }
        try d.write(to: url, options: .atomic)
        return url
    }

    /// Save dialog in the folder used last time. Returns false when cancelled.
    @discardableResult
    static func saveWithDialog(_ cg: CGImage) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.directoryURL = Preferences.lastSaveFolder
        panel.nameFieldStringValue = FileNamer.baseName(pattern: Preferences.namePattern, date: Date()) + (Preferences.useJPEG ? ".jpg" : ".png")
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        do {
            guard let d = data(cg, jpeg: jpeg) else { throw CocoaError(.fileWriteUnknown) }
            try d.write(to: url, options: .atomic)
            Preferences.lastSaveFolder = url.deletingLastPathComponent()
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    static func autoSaveIfWanted(_ cg: CGImage) {
        guard Preferences.autoSave else { return }
        do { try saveToFolder(cg) } catch { NSLog("viewshot: auto save failed: \(error.localizedDescription)") }
    }
}
