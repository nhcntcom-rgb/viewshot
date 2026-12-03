viewshot - BỘ KÝ SỐ BẢN macOS
==============================

Cách dùng
1. Giải nén thư mục này trên máy Mac có chứng thư "Developer ID Application" của NTCOM trong Keychain.
2. Mở Terminal, gõ  bash   (có dấu cách) rồi kéo tệp sign.command vào cửa sổ Terminal, nhấn Enter.
   (Hoặc chuột phải sign.command > Open > Open.)
3. Lần đầu, script hỏi Apple ID và mật khẩu ứng dụng (app-specific password) để công chứng; lưu vào
   Keychain, lần sau không hỏi lại. Tạo mật khẩu ứng dụng ở https://account.apple.com
   > Đăng nhập và bảo mật > Mật khẩu ứng dụng.
4. Đợi Apple công chứng (thường 1 đến 10 phút). Xong, thư mục outputs/ tự mở ra, gồm:
   - viewshot_<phiên bản>_universal.dmg              bộ cài (Apple Silicon và Intel), đã ký và công chứng
   - viewshot_<phiên bản>_macos_universal.app.zip    app nén sẵn
   - SHA256SUMS-macos.txt                            mã băm

Sau khi ký, script tự:
- tải bộ cài lên GitHub Release (bản nháp) nếu máy đã đăng nhập GitHub CLI (gh auth login);
- chép vào OneDrive: WikiAI/Projects/WikiAI_OS/viewshot/signed/<phiên bản>/macos/

Cần có
- Xcode hoặc Xcode Command Line Tools (xcode-select --install)
- Chứng thư Developer ID Application (Keychain Access > My Certificates phải thấy kèm khoá riêng)
- Mạng Internet

Lỗi thường gặp
- "Không thấy chứng thư Developer ID Application": tạo ở developer.apple.com > Certificates, hoặc
  Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application.
- Apple không chấp nhận: script in log chi tiết của Apple; gửi ảnh log đó cho bộ phận kỹ thuật.
- "A server with the specified hostname could not be found" / "staple and validate action failed! Error 68":
  Apple đã công chứng xong nhưng máy Mac không tra được tên máy chủ api.apple-cloudkit.com (lỗi DNS).
  Xoá bộ nhớ DNS (sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder), tắt VPN hoặc phần
  mềm lọc DNS, hoặc đổi DNS Wi-Fi sang 1.1.1.1 / 8.8.8.8, rồi chạy lại sign.command.

Mã nguồn: https://github.com/nhcntcom-rgb/viewshot
