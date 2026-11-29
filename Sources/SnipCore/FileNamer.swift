import Foundation

/// File name patterns offered in Settings.
public enum FileNamePattern: String, CaseIterable, Identifiable {
    case dateTime = "SnipLite_yyyy-MM-dd_HH-mm-ss"
    case compact = "SnipLite_yyyyMMdd_HHmmss"
    case dateOnly = "yyyy-MM-dd HH.mm.ss"
    case screenshot = "'Screenshot' yyyy-MM-dd 'at' HH.mm.ss"

    public var id: String { rawValue }

    /// Example rendered at a fixed date, for the Settings picker.
    public var example: String { FileNamer.baseName(pattern: self, date: Date(timeIntervalSince1970: 1_796_000_000)) }
}

public enum FileNamer {
    public static func baseName(pattern: FileNamePattern, date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        // "SnipLite" is literal text; quote it so the formatter does not read it as fields.
        f.dateFormat = pattern.rawValue.replacingOccurrences(of: "SnipLite", with: "'SnipLite'")
        return f.string(from: date)
    }

    /// A file URL in `folder` that does not exist yet: name.ext, name (2).ext, ...
    public static func uniqueURL(in folder: URL, base: String, ext: String,
                                 exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        var url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while exists(url) {
            url = folder.appendingPathComponent("\(base) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}
