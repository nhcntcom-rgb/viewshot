viewshot - BỘ KÝ SỐ BẢN WINDOWS
================================

Cách dùng
1. Giải nén cả thư mục này ra máy Windows có cắm YubiKey (chứng thư SSL.com OV của NTCOM CO., LTD).
2. Nhấp đúp sign.cmd.
3. Nhập PIN YubiKey khi Windows hỏi (ký 3 lần: chương trình, trình gỡ cài, bộ cài).
4. Xong, thư mục outputs\ tự mở ra, gồm:
   - viewshot_<phiên bản>_x64-setup.exe     bộ cài (cài cho người dùng hiện tại, không cần quyền admin)
   - viewshot_<phiên bản>_portable_x64.exe  bản chạy ngay không cần cài
   - SHA256SUMS.txt                         mã băm để người dùng đối chiếu
   - viewshot_<phiên bản>_windows_signed.zip  gói 3 tệp trên để đăng lên GitHub Releases

Cần có trên máy
- YubiKey Smart Card Minidriver (Yubico). Thiếu cái này thì chứng thư không có khoá.
- signtool.exe: script tự tìm trong Windows SDK; không có thì tự tải gói Microsoft.Windows.SDK.BuildTools từ nuget.org.
- Mạng Internet (dấu thời gian ts.ssl.com).

Nội dung bộ kit
- app\           viewshot.exe chưa ký (CI build), biểu tượng, bộ cài WebView2 của Microsoft
- installer\     kịch bản NSIS tạo bộ cài
- tools\nsis\    NSIS (makensis) để đóng gói, giấy phép zlib/libpng
- sign.cmd / sign.ps1, version.txt

Lỗi thường gặp
- "Không thấy chứng thư": cắm lại YubiKey; chạy  certutil -user -repairstore My 4B629BAA80EF44A0E3DAACDACC5F1822016D255F
- "HasPrivateKey = False": cài YubiKey Smart Card Minidriver, kiểm dịch vụ SCardSvr và CertPropSvc đang chạy.
- Ký thất bại vì timestamp: kiểm tra mạng rồi chạy lại.

Mã nguồn: https://github.com/nhcntcom-rgb/viewshot
