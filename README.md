<div align="center">

<img src="src-tauri/icons/128x128.png" width="96" alt="viewshot">

# viewshot

**Chụp màn hình, vẽ, ghim và đọc chữ, cho Windows và macOS**
<br>
*Capture, annotate, pin and read text from the screen, on Windows and macOS*

[Tải về / Download](https://github.com/nhcntcom-rgb/viewshot/releases/latest) · [Phím tắt](#phím-tắt) · [English](#english)

<img src="docs/images/capture.png" alt="Chọn vùng, khoanh, đánh số, mũi tên, chữ và làm mờ kính lỏng ngay trên ảnh chụp" width="88%">

</div>

## Tính năng

- **Chụp vùng**: bấm phím tắt, màn hình đứng hình; kéo chọn vùng hoặc bấm một cái để lấy cửa sổ dưới chuột, cuộn chuột để chọn cửa sổ lớn hơn/nhỏ hơn. Kính lúp hiện điểm ảnh, toạ độ, mã màu (phím C chép mã màu).
- **Vẽ lên ảnh**: chữ nhật, tròn, mũi tên, bút, bút dạ quang, chữ (kéo đi được, nhấp đúp để sửa), đánh số, làm nổi vùng; 6 màu và màu tuỳ chọn, `[` `]` đổi cỡ nét, hoàn tác.
- **Làm mờ 4 kiểu**: ô vuông, nhiễu, khối đặc, kính lỏng.
- **Ghim**: ảnh hoặc chữ nổi trên mọi cửa sổ; kéo để di chuyển, cuộn để phóng to, nhấp đúp hoặc Esc để đóng, chuột phải có Sao chép, Lưu, Đọc chữ.
- **Đọc chữ (OCR)** chạy hoàn toàn trên máy: Windows dùng bộ OCR có sẵn của Windows, macOS dùng Apple Vision. Bảng giữ cột khi dán vào Excel, hoặc chép dạng Markdown.
- **Chụp nhanh** cả màn hình dưới chuột thẳng vào thư mục; tuỳ chọn tự lưu mỗi ảnh đã chép/ghim; mẫu tên tệp; PNG/JPEG.
- **Sạch**: mã nguồn mở, không quảng cáo, không thu thập dữ liệu; nằm ở khay hệ thống (Windows) hoặc thanh menu (macOS).
- **Tự cập nhật**: Cài đặt > Cập nhật > Cập nhật ngay; app kiểm mã SHA-256 và chữ ký số trước khi cài.

<div align="center">
<img src="docs/images/settings-hotkeys.png" alt="Tự đặt phím tắt: bấm vào ô rồi nhấn phím, ví dụ PrtSc" width="46%"> <img src="docs/images/settings-about.png" alt="Tab Giới thiệu: NTCOM Co., Ltd., Telegram, Zalo" width="46%">
<br>
<img src="docs/images/ocr.png" alt="Đọc chữ trong vùng chọn, bảng giữ nguyên cột" width="40%">
<br><sub>Ảnh dựng từ giao diện thật của viewshot với dữ liệu mẫu.</sub>
</div>

## Tải về

Vào [Releases](https://github.com/nhcntcom-rgb/viewshot/releases/latest):

| Hệ điều hành | Tệp |
| --- | --- |
| Windows 10/11 (x64) | `viewshot_<phiên bản>_x64-setup.exe` (cài cho người dùng hiện tại), `.msi`, hoặc `viewshot_portable_x64.exe` (không cần cài) |
| macOS 13+ (Apple Silicon và Intel) | `viewshot_<phiên bản>_universal.dmg` |

Bản Windows được ký số bằng chứng thư của **NTCOM CO., LTD**; bản macOS ký Developer ID và được Apple công chứng (notarize).
Lần đầu chạy trên macOS: cấp quyền **Ghi màn hình & âm thanh hệ thống** cho viewshot rồi mở lại app.

## Phím tắt

Mỗi lệnh có hai tổ hợp: phím F như bản gốc, và một tổ hợp dùng được trên bàn phím mà phím F cần giữ fn.

| Phím | Việc |
| --- | --- |
| **F1** · ⌥⌘1 / Ctrl+Alt+1 | Chụp |
| **Shift+F1** · ⌥⌘2 / Ctrl+Alt+2 | Chụp nhanh vào tệp |
| **F3** · ⌥⌘3 / Ctrl+Alt+3 | Ghim ảnh/chữ đã sao chép |
| **Shift+F3** · ⇧⌥⌘3 / Ctrl+Alt+Shift+3 | Ẩn / hiện mọi ghim |
| **F4** · ⌥⌘4 / Ctrl+Alt+4 | Chụp và đọc chữ |
| **Shift+F4** · ⇧⌥⌘4 / Ctrl+Alt+Shift+4 | Chụp và sao chép chữ |
| Enter | Sao chép vùng chụp |
| ⌘S / Ctrl+S | Lưu |
| ⌘T / Ctrl+T, chuột giữa | Ghim |
| ⌘O / Ctrl+O | Đọc chữ |
| ⇧⌘C / Ctrl+Shift+C | Sao chép chữ |
| Mũi tên, W A S D | Dịch 1 px (Shift: 10 px) |
| Cuộn chuột | Khi chụp: chọn cửa sổ lớn/nhỏ hơn; trên ghim: phóng to |
| Chuột phải | Bỏ vùng đã chọn, hoặc thoát |
| Esc | Huỷ |

## Tự build

Cần [Rust](https://rustup.rs), Node.js 20+, và trên Windows thêm Visual Studio Build Tools (C++).

```bash
npm install
npm run dev          # chạy thử
npm run build        # tạo bộ cài trong src-tauri/target/release/bundle
cargo test --manifest-path src-tauri/Cargo.toml --lib
```

Ký số và phát hành: [docs/SIGNING.md](docs/SIGNING.md).

## Cấu trúc

```
src-tauri/src/lib.rs        khay hệ thống, phím tắt, màn phủ, ghim, sao chép, lưu
src-tauri/src/capture.rs    chụp màn hình dưới chuột (xcap), dò khung cửa sổ
src-tauri/src/ocr/          Windows.Media.Ocr / Apple Vision
src-tauri/src/layout.rs     dàn chữ OCR thành dòng và bảng (có test)
src-tauri/src/naming.rs     tên tệp (có test)
ui/overlay.*                chọn vùng, kính lúp, công cụ vẽ trên canvas
ui/pin.html, text.html, settings.html, toast.html
```

## Nguồn gốc

viewshot là bản viết lại **clean-room**, lấy bộ tính năng và bảng phím tắt của [sniplite](https://github.com/MrTangLuyao/sniplite) (Windows, MIT) làm đặc tả, không dùng lại mã nguồn của nó. Xem [docs/CLEANROOM.md](docs/CLEANROOM.md).

## Giấy phép

[MIT](LICENSE) © 2026 NTCOM Co., Ltd.

---

## English

viewshot is a small screenshot and pin tool for Windows 10/11 and macOS 13+, built with Tauri 2 (Rust + a canvas UI).
Press **F1** (or ⌥⌘1 / Ctrl+Alt+1), pick an area or a window, draw on it, then copy (Enter), save, pin it on top of
every window, or read its text with the on-device OCR of the system. Downloads are on the
[Releases](https://github.com/nhcntcom-rgb/viewshot/releases/latest) page; the Windows build is signed by NTCOM CO., LTD,
the macOS build is Developer ID signed and notarized. Open source, no ads, no telemetry. MIT licensed.
