# SnipLite for macOS

Công cụ chụp màn hình và ghim ảnh gọn nhẹ cho macOS, viết bằng Swift thuần (AppKit, ScreenCaptureKit, Vision).
Đây là bản **clean-room**: viết mới hoàn toàn theo mô tả tính năng của [sniplite](https://github.com/MrTangLuyao/sniplite)
(bản Windows), không dùng lại mã nguồn. Xem [docs/CLEANROOM.md](docs/CLEANROOM.md).

> A small, fast screenshot and pin tool for macOS, written from scratch in Swift. Clean-room reimplementation
> of the feature set of sniplite for Windows.

## Tính năng (v0.1)

- **Chụp vùng**: bấm phím tắt, màn hình đứng hình, kéo chọn vùng hoặc bấm một cái để lấy cửa sổ dưới chuột;
  cuộn chuột để chọn cửa sổ lớn hơn/nhỏ hơn. Kính lúp hiện điểm ảnh, toạ độ và mã màu (phím C để chép mã màu).
- **Vẽ lên ảnh**: chữ nhật, tròn, mũi tên, bút, bút dạ quang, chữ, đánh số, làm mờ ô vuông (mosaic), làm nổi vùng
  (spotlight); 6 màu, `[` `]` đổi cỡ nét, ⌘Z hoàn tác.
- **Ghim**: ghim ảnh nổi trên mọi cửa sổ; kéo để di chuyển, cuộn để phóng to/thu nhỏ, nhấp đúp hoặc Esc để đóng,
  chuột phải có Sao chép, Lưu, Đọc chữ, Độ trong. Ghim được cả ảnh hoặc chữ đang có trong clipboard.
- **Đọc chữ (OCR)**: chạy hoàn toàn trên máy bằng Apple Vision, có tiếng Việt; bảng giữ cột (dán vào Excel thành ô),
  hoặc chép dạng Markdown.
- **Chụp nhanh**: chụp cả màn hình dưới chuột thẳng vào thư mục lưu.
- **Lưu**: chọn thư mục mặc định, mẫu tên tệp, PNG/JPEG, tuỳ chọn tự lưu mỗi ảnh đã chép/ghim.

## Phím tắt mặc định

Phím F trên bàn phím Mac cần giữ **fn**, hoặc bật "Dùng phím F1, F2... làm phím chức năng chuẩn". Mỗi lệnh có thêm tổ hợp ⌥⌘ dùng được trên mọi bàn phím.

| Phím | Việc |
| --- | --- |
| F1 / ⌥⌘1 | Chụp |
| ⇧F1 / ⌥⌘2 | Chụp nhanh vào tệp |
| F3 / ⌥⌘3 | Ghim ảnh/chữ đã sao chép |
| ⇧F3 / ⇧⌥⌘3 | Ẩn / hiện mọi ghim |
| F4 / ⌥⌘4 | Chụp và đọc chữ |
| ⇧F4 / ⇧⌥⌘4 | Chụp và sao chép chữ |
| Enter | Sao chép vùng chụp |
| ⌘S | Lưu |
| ⌘T, chuột giữa | Ghim |
| ⌘O | Đọc chữ |
| ⇧⌘C | Sao chép chữ |
| Mũi tên, W A S D | Dịch 1 px (Shift: 10 px) |
| Cuộn chuột | Khi chụp: chọn cửa sổ lớn/nhỏ hơn; trên ghim: phóng to |
| Chuột phải | Bỏ vùng đã chọn / thoát |
| Esc | Huỷ |

## Cài đặt

Tải `SnipLite-<phiên bản>-macOS.zip` ở tab Actions (artifact) hoặc Releases, giải nén, kéo `SnipLite.app` vào Applications.
Lần đầu chạy: macOS hỏi quyền **Ghi màn hình & âm thanh hệ thống**; bật SnipLite rồi mở lại ứng dụng.
Bản build ad-hoc chưa công chứng (notarize), nên lần đầu cần chuột phải > Mở.

Yêu cầu macOS 14 Sonoma trở lên, chạy được trên Apple Silicon và Intel.

## Tự build

```bash
swift test                            # kiểm thử phần lõi
swift run SnipLiteMac                 # chạy thử (không có bundle, quyền ghi màn hình gắn với Terminal)
VERSION=0.1.0 scripts/build-app.sh    # tạo build/SnipLite.app và zip (universal)
```

Ký để phân phối: `SIGN_IDENTITY="Developer ID Application: ..." scripts/build-app.sh`, sau đó `xcrun notarytool submit`.

## Cấu trúc

```
Sources/SnipCore/      logic thuần (hình học, tên tệp, dàn chữ OCR thành dòng/bảng), có unit test
Sources/SnipLiteMac/   ứng dụng: menu bar, phím tắt, màn phủ chụp, công cụ vẽ, ghim, OCR, cài đặt
Tests/SnipCoreTests/   XCTest
scripts/build-app.sh   đóng gói .app + zip
```

## Lộ trình

- [ ] Chụp cuộn (long screenshot) ghép bằng so khớp dải ảnh
- [ ] Dò control trong cửa sổ qua Accessibility API
- [ ] Đổi phím tắt trong Cài đặt, nhường phím tắt cho ứng dụng toàn màn hình
- [ ] Chụp trải nhiều màn hình cùng lúc
- [ ] Biểu tượng ứng dụng, ký Developer ID và công chứng, tự kiểm tra cập nhật

## Giấy phép

[MIT](LICENSE) © 2026 NTCOM Co., Ltd. Ý tưởng và bộ tính năng lấy cảm hứng từ sniplite (MIT, © sniplite contributors).
