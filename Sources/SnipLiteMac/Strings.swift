import Foundation

/// UI text in Vietnamese and English; follows the system language.
enum L {
    static let vi = Locale.preferredLanguages.first?.hasPrefix("vi") ?? false
    static func t(_ vi: String, _ en: String) -> String { L.vi ? vi : en }

    static var capture: String { t("Chụp màn hình", "Capture") }
    static var quickCapture: String { t("Chụp nhanh vào tệp", "Quick capture to file") }
    static var pinClipboard: String { t("Ghim ảnh/chữ đã sao chép", "Pin copied image or text") }
    static var togglePins: String { t("Ẩn / hiện mọi ghim", "Hide / show all pins") }
    static var captureOCR: String { t("Chụp và đọc chữ", "Capture and read text") }
    static var captureCopyText: String { t("Chụp và sao chép chữ", "Capture and copy text") }
    static var closePins: String { t("Đóng mọi ghim", "Close all pins") }
    static var settings: String { t("Cài đặt…", "Settings…") }
    static var quit: String { t("Thoát SnipLite", "Quit SnipLite") }
    static var copy: String { t("Sao chép", "Copy") }
    static var save: String { t("Lưu…", "Save…") }
    static var pin: String { t("Ghim", "Pin") }
    static var ocr: String { t("Đọc chữ", "Read text") }
    static var close: String { t("Đóng", "Close") }
    static var cancel: String { t("Huỷ", "Cancel") }
    static var undo: String { t("Hoàn tác", "Undo") }
    static var copyMarkdown: String { t("Sao chép dạng Markdown", "Copy as Markdown") }
    static var noText: String { t("Không tìm thấy chữ trong vùng chọn.", "No text found in the selection.") }
    static var saved: String { t("Đã lưu", "Saved") }
    static var textCopied: String { t("Đã sao chép chữ", "Text copied") }
    static var permissionTitle: String { t("Cần quyền Ghi màn hình", "Screen Recording permission needed") }
    static var permissionBody: String {
        t("Mở Cài đặt hệ thống > Quyền riêng tư & Bảo mật > Ghi màn hình & âm thanh hệ thống, bật SnipLite rồi mở lại ứng dụng.",
          "Open System Settings > Privacy & Security > Screen & System Audio Recording, turn SnipLite on, then reopen the app.")
    }
    static var openSettings: String { t("Mở Cài đặt hệ thống", "Open System Settings") }
    static var hotkeyFailed: String { t("Không đăng ký được phím tắt (đã có ứng dụng khác dùng): ", "Could not register hotkeys (taken by another app): ") }
}
