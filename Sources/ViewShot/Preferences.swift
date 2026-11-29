import AppKit
import ViewShotCore

/// Settings stored in UserDefaults (one plist, delete it to get the defaults back).
enum Preferences {
    private static let d = UserDefaults.standard

    static var saveFolder: URL {
        get {
            if let p = d.string(forKey: "saveFolder"), FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p, isDirectory: true) }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first!
        }
        set { d.set(newValue.path, forKey: "saveFolder") }
    }

    /// Folder the save dialog opens in: the one last used, else the default save folder.
    static var lastSaveFolder: URL {
        get {
            if let p = d.string(forKey: "lastSaveFolder"), FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p, isDirectory: true) }
            return d.string(forKey: "saveFolder") != nil ? saveFolder : FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first!
        }
        set { d.set(newValue.path, forKey: "lastSaveFolder") }
    }

    static var namePattern: FileNamePattern {
        get { FileNamePattern(rawValue: d.string(forKey: "namePattern") ?? "") ?? .dateTime }
        set { d.set(newValue.rawValue, forKey: "namePattern") }
    }

    static var useJPEG: Bool {
        get { d.bool(forKey: "useJPEG") }
        set { d.set(newValue, forKey: "useJPEG") }
    }

    /// Also write every copied or pinned capture into the save folder.
    static var autoSave: Bool {
        get { d.bool(forKey: "autoSave") }
        set { d.set(newValue, forKey: "autoSave") }
    }

    /// Show the magnifier while choosing an area.
    static var magnifier: Bool {
        get { d.object(forKey: "magnifier") as? Bool ?? true }
        set { d.set(newValue, forKey: "magnifier") }
    }

    /// OCR languages, "auto" lets Vision detect.
    static var ocrLanguage: String {
        get { d.string(forKey: "ocrLanguage") ?? "auto" }
        set { d.set(newValue, forKey: "ocrLanguage") }
    }
}
