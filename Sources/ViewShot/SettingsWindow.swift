import AppKit
import SwiftUI
import ServiceManagement
import ViewShotCore

enum SettingsWindow {
    static func make() -> NSWindow {
        let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        w.title = "viewshot"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }
}

struct SettingsView: View {
    @State private var folder = Preferences.saveFolder.path
    @State private var pattern = Preferences.namePattern
    @State private var jpeg = Preferences.useJPEG
    @State private var autoSave = Preferences.autoSave
    @State private var magnifier = Preferences.magnifier
    @State private var ocrLanguage = Preferences.ocrLanguage
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private let languages: [(String, String)] = [
        ("auto", L.t("Tự động", "Automatic")), ("vi-VT", "Tiếng Việt"), ("en-US", "English"),
        ("zh-Hans", "简体中文"), ("ja-JP", "日本語"), ("ko-KR", "한국어")
    ]

    var body: some View {
        Form {
            Section(L.t("Chụp", "Capture")) {
                HStack {
                    Text(L.t("Thư mục lưu mặc định", "Default save folder"))
                    Spacer()
                    Text(folder).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).frame(maxWidth: 220, alignment: .trailing)
                    Button(L.t("Chọn…", "Choose…"), action: chooseFolder)
                }
                Picker(L.t("Tên tệp", "File name"), selection: $pattern) {
                    ForEach(FileNamePattern.allCases) { Text($0.example).tag($0) }
                }
                .onChange(of: pattern) { _, v in Preferences.namePattern = v }
                Picker(L.t("Định dạng", "Format"), selection: $jpeg) {
                    Text("PNG").tag(false)
                    Text("JPEG").tag(true)
                }
                .onChange(of: jpeg) { _, v in Preferences.useJPEG = v }
                Toggle(L.t("Cũng lưu mỗi ảnh chụp thành tệp", "Also save each capture as a file"), isOn: $autoSave)
                    .onChange(of: autoSave) { _, v in Preferences.autoSave = v }
                Toggle(L.t("Hiện kính lúp khi chọn vùng", "Show the magnifier while choosing"), isOn: $magnifier)
                    .onChange(of: magnifier) { _, v in Preferences.magnifier = v }
            }
            Section(L.t("Đọc chữ (OCR)", "Text recognition")) {
                Picker(L.t("Ngôn ngữ", "Language"), selection: $ocrLanguage) {
                    ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
                }
                .onChange(of: ocrLanguage) { _, v in Preferences.ocrLanguage = v }
                Text(L.t("Chạy hoàn toàn trên máy bằng Apple Vision, không gửi dữ liệu đi đâu.",
                         "Runs entirely on this Mac with Apple Vision; nothing is uploaded."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L.t("Chung", "General")) {
                Toggle(L.t("Mở cùng macOS", "Open at login"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in setLogin(v) }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            Section(L.t("Phím tắt", "Shortcuts")) {
                shortcut(L.capture, Shortcuts.capture)
                shortcut(L.quickCapture, Shortcuts.quickCapture)
                shortcut(L.pinClipboard, Shortcuts.pinClipboard)
                shortcut(L.togglePins, Shortcuts.togglePins)
                shortcut(L.captureOCR, Shortcuts.captureOCR)
                shortcut(L.captureCopyText, Shortcuts.captureCopyText)
                Text(L.t("Trong lúc chụp: Enter chép · ⌘S lưu · ⌘T hoặc chuột giữa ghim · ⌘O đọc chữ · ⇧⌘C chép chữ · ⌘Z hoàn tác · mũi tên/WASD dịch 1 px (Shift 10 px) · cuộn chuột chọn cửa sổ lớn/nhỏ hơn · C chép mã màu · [ ] cỡ nét · Esc huỷ",
                         "While capturing: Enter copy · ⌘S save · ⌘T or middle click pin · ⌘O read text · ⇧⌘C copy text · ⌘Z undo · arrows/WASD move 1 px (Shift 10 px) · wheel picks a bigger/smaller window · C copy colour · [ ] line width · Esc cancel"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func shortcut(_ title: String, _ combos: [HotKeyCenter.Combo]) -> some View {
        HStack { Text(title); Spacer(); Text(combos.map(\.label).joined(separator: "  /  ")).foregroundStyle(.secondary) }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = Preferences.saveFolder
        if p.runModal() == .OK, let url = p.url {
            Preferences.saveFolder = url
            folder = url.path
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
