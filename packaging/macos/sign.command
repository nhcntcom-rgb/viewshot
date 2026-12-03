#!/bin/bash
# viewshot: ký Developer ID, công chứng (notarize) với Apple và đóng gói DMG trên macOS.
# Chạy:  bash sign.command   (hoặc chuột phải > Open)
# Kết quả: outputs/ gồm DMG, app.zip, SHA256SUMS.txt; tự tải lên GitHub Release nếu đã đăng nhập gh,
# và chép vào OneDrive WikiAI/Projects/WikiAI_OS/viewshot/signed/<phiên bản>/macos nếu có.
# Biến tuỳ chọn: IDENTITY="Developer ID Application: ..." NOTARY_PROFILE=viewshot-notary
#                SKIP_NOTARY=1 (chỉ ký), NO_OPEN=1, NO_UPLOAD=1
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"
VERSION="$(tr -d ' \n\r' < version.txt)"
REPO="nhcntcom-rgb/viewshot"
PROFILE="${NOTARY_PROFILE:-viewshot-notary}"

step() { printf '\n\033[36m==> %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32mOK\033[0m %s\n' "$1"; }
fail() { printf '\n\033[31mLỖI: %s\033[0m\n' "$1"; exit 1; }

# Apple's notary and ticket servers must resolve: a DNS filter, VPN or stale
# cache that blocks them makes stapling fail after the notarization succeeded.
APPLE_HOSTS="appstoreconnect.apple.com api.apple-cloudkit.com"
DNS_HELP="Máy Mac không tra được tên máy chủ Apple (lỗi DNS). Thử lần lượt:
  1. Xoá bộ nhớ DNS:  sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder
  2. Tắt VPN hoặc phần mềm chặn quảng cáo/lọc DNS (AdGuard, NextDNS, Little Snitch...)
  3. Đổi DNS của Wi-Fi sang 1.1.1.1 và 8.8.8.8 (Cài đặt hệ thống > Wi-Fi > Chi tiết > DNS),
     hoặc dùng mạng khác (phát Wi-Fi từ điện thoại)
  Kiểm tra:  dscacheutil -q host -a name api.apple-cloudkit.com   (phải thấy ip_address)
rồi chạy lại sign.command."
resolves() { dscacheutil -q host -a name "$1" 2>/dev/null | grep -q '^ip_address'; }
check_dns() {
  local bad=""
  for h in $APPLE_HOSTS; do resolves "$h" || bad="$bad $h"; done
  [ -z "$bad" ] && return 0
  printf '  Không tra được:%s\n' "$bad"
  return 1
}

# Stapling fetches the ticket from Apple; right after notarization it can lag,
# and a network hiccup fails it. Try for about two minutes.
staple() {
  local f="$1" i
  for i in 1 2 3 4 5 6 7 8; do
    if xcrun stapler staple "$f" 2>&1 | sed 's/^/  /'; [ "${PIPESTATUS[0]}" -eq 0 ]; then
      return 0
    fi
    printf '  Thử lại lần %s sau 15 giây...\n' "$i"
    check_dns || true
    sleep 15
  done
  return 1
}

printf '\033[32mviewshot %s - ký số và đóng gói bản macOS\033[0m\n' "$VERSION"

step "Kiểm tra công cụ"
for t in codesign hdiutil ditto shasum xattr; do command -v "$t" >/dev/null || fail "Thiếu $t."; done
xcrun --find notarytool >/dev/null 2>&1 || fail "Thiếu notarytool. Cài Xcode Command Line Tools: xcode-select --install"
xcrun --find stapler >/dev/null 2>&1 || fail "Thiếu stapler (Xcode Command Line Tools)."
ok "codesign, notarytool, stapler, hdiutil"

step "Tìm chứng thư Developer ID Application trong Keychain"
IDENTITY="${IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning | grep 'Developer ID Application' | head -1 | sed -E 's/^[^"]*"(.*)"$/\1/')"
fi
[ -n "$IDENTITY" ] || fail "Không thấy chứng thư 'Developer ID Application' trong Keychain.
  Vào developer.apple.com > Certificates > tạo 'Developer ID Application', tải về và nhấp đúp để cài vào Keychain
  (hoặc Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application). Rồi chạy lại."
ok "$IDENTITY"
TEAM="$(printf '%s' "$IDENTITY" | sed -nE 's/.*\(([A-Z0-9]{10})\)$/\1/p')"

if [ "$IDENTITY" != "-" ] && [ -z "${SKIP_NOTARY:-}" ]; then
  step "Kiểm tra mạng tới máy chủ Apple"
  if ! check_dns; then
    if sudo -n true 2>/dev/null; then sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder; sleep 2; fi
    check_dns || fail "$DNS_HELP"
  fi
  ok "tra được $APPLE_HOSTS"
  step "Thông tin công chứng (notarytool, hồ sơ '$PROFILE')"
  if xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    ok "đã có, lưu trong Keychain"
  else
    echo "  Lần đầu cần lưu thông tin công chứng vào Keychain (lần sau không hỏi lại). Chọn cách:"
    echo "    1) Khoá API App Store Connect (tệp AuthKey_XXXXXXXXXX.p8) - khuyên dùng, không cần mật khẩu Apple ID"
    echo "    2) Apple ID + mật khẩu ứng dụng (app-specific password)"
    saved=""
    for attempt in 1 2 3; do
      read -r -p "  Chọn 1 hoặc 2: " MODE
      if [ "$MODE" = "1" ]; then
        echo "  Tạo khoá: App Store Connect > Users and Access > Integrations > App Store Connect API > +, vai trò Developer."
        read -r -p "  Kéo tệp AuthKey_....p8 vào cửa sổ này rồi Enter: " P8
        # Terminal escapes spaces when a file is dropped; strip quotes, escapes and trailing blanks.
        P8="$(printf '%s' "$P8" | sed -e "s/^[\"']//" -e "s/[\"'][[:space:]]*$//" -e 's/\\ / /g' -e 's/[[:space:]]*$//')"
        [ -f "$P8" ] || { echo "  Không thấy tệp: $P8"; continue; }
        KID="$(basename "$P8" | sed -nE 's/^AuthKey_([A-Z0-9]+)\.p8$/\1/p')"
        if [ -n "$KID" ]; then echo "  Key ID: $KID"; else read -r -p "  Key ID: " KID; fi
        read -r -p "  Issuer ID (dạng xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx): " ISSUER
        if xcrun notarytool store-credentials "$PROFILE" --key "$P8" --key-id "$KID" --issuer "$ISSUER"; then saved=1; break; fi
        echo "  Không lưu được: kiểm tra Key ID, Issuer ID và tệp .p8 (khoá phải còn hiệu lực)."
      elif [ "$MODE" = "2" ]; then
        echo "  Mật khẩu ứng dụng tạo tại https://account.apple.com > Đăng nhập và bảo mật > Mật khẩu ứng dụng."
        read -r -p "  Apple ID (email chính của tài khoản thuộc team ${TEAM:-?}): " APPLE_ID
        [ -n "$TEAM" ] || read -r -p "  Team ID (10 ký tự): " TEAM
        if xcrun notarytool store-credentials "$PROFILE" --apple-id "$APPLE_ID" --team-id "$TEAM"; then saved=1; break; fi
        echo "  Apple báo sai thông tin (401). Thường do: Apple ID không thuộc team $TEAM, mật khẩu ứng dụng tạo"
        echo "  trên Apple ID khác, nhập email phụ thay vì email chính, hoặc Apple ID do tổ chức quản lý. Thử cách 1."
      fi
    done
    [ -n "$saved" ] || fail "Chưa lưu được thông tin công chứng. Chạy lại khi đã có khoá API hoặc đúng Apple ID của team ${TEAM:-?}."
    ok "đã lưu vào Keychain, lần sau không hỏi lại"
  fi
fi

step "Ký viewshot.app (hardened runtime + timestamp)"
WORK="$ROOT/work"
rm -rf "$WORK" && mkdir -p "$WORK/dmg"
APP="$WORK/dmg/viewshot.app"
ditto "app/viewshot.app" "$APP"
xattr -cr "$APP"
TS="--timestamp"; [ "$IDENTITY" = "-" ] && TS="--timestamp=none"
# Nested code first (inside-out), then the bundle.
while IFS= read -r -d '' f; do
  if file "$f" | grep -q 'Mach-O' && [ "$f" != "$APP/Contents/MacOS/viewshot" ]; then
    codesign --force --options runtime $TS --sign "$IDENTITY" "$f"
  fi
done < <(find "$APP/Contents" -type f -perm -u+x -print0)
codesign --force --options runtime $TS --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP" 2>&1 | sed 's/^/  /'
ok "đã ký app"

step "Đóng gói DMG và ký DMG"
ln -s /Applications "$WORK/dmg/Applications"
DMG="$WORK/viewshot_${VERSION}_universal.dmg"
hdiutil create -quiet -volname "viewshot $VERSION" -srcfolder "$WORK/dmg" -ov -format UDZO "$DMG"
codesign --force $TS --sign "$IDENTITY" "$DMG"
ok "$(basename "$DMG")"

if [ "$IDENTITY" != "-" ] && [ -z "${SKIP_NOTARY:-}" ]; then
  step "Gửi Apple công chứng (thường 1 đến 10 phút)"
  OUT="$(xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait 2>&1)" || true
  printf '%s\n' "$OUT" | sed 's/^/  /'
  SUB_ID="$(printf '%s\n' "$OUT" | awk '/^ *id:/{print $2; exit}')"
  if ! printf '%s\n' "$OUT" | grep -q 'status: Accepted'; then
    [ -n "$SUB_ID" ] && xcrun notarytool log "$SUB_ID" --keychain-profile "$PROFILE" | sed 's/^/  /' || true
    fail "Apple không chấp nhận bản công chứng (xem log ở trên)."
  fi
  ok "Apple đã chấp nhận ($SUB_ID)"
  step "Đóng dấu công chứng (staple)"
  if ! { staple "$DMG" && staple "$APP"; }; then
    fail "Apple đã công chứng ($SUB_ID) nhưng không đóng dấu được vào bộ cài.
$DNS_HELP"
  fi
  ok "đã đóng dấu DMG và app"
  step "Kiểm tra Gatekeeper"
  spctl -a -t exec -vv "$APP" 2>&1 | sed "s/^/  /" || true
  spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | sed "s/^/  /" || true
fi

step "Xuất kết quả vào outputs/"
OUTD="$ROOT/outputs"
mkdir -p "$OUTD"
cp "$DMG" "$OUTD/"
ZIP="$OUTD/viewshot_${VERSION}_macos_universal.app.zip"
rm -f "$ZIP"
(cd "$WORK/dmg" && ditto -c -k --keepParent viewshot.app "$ZIP")
(cd "$OUTD" && shasum -a 256 "viewshot_${VERSION}_universal.dmg" "viewshot_${VERSION}_macos_universal.app.zip" > SHA256SUMS-macos.txt)
rm -rf "$WORK"
ls -lh "$OUTD" | sed 's/^/  /'

if [ -z "${NO_UPLOAD:-}" ] && [ "$IDENTITY" != "-" ]; then
  step "Chuyển bộ cài đã ký"
  if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
    if gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then
      gh release upload "v$VERSION" --repo "$REPO" --clobber "$OUTD"/viewshot_"$VERSION"_* "$OUTD/SHA256SUMS-macos.txt" && ok "đã tải lên GitHub Release v$VERSION (bản nháp)"
    else
      echo "  Chưa có bản phát hành v$VERSION trên GitHub, bỏ qua bước tải lên."
    fi
  else
    echo "  Chưa đăng nhập GitHub CLI (gh auth login), bỏ qua tải lên GitHub."
  fi
  for d in "$HOME"/Library/CloudStorage/OneDrive-*; do
    if [ -d "$d/WikiAI" ]; then
      T="$d/WikiAI/Projects/WikiAI_OS/viewshot/signed/$VERSION/macos"
      mkdir -p "$T" && cp "$OUTD"/* "$T/" && ok "đã chép vào OneDrive: ${T#$HOME/}"
    fi
  done
fi

printf '\n\033[32mXONG. Bộ cài đã ký nằm trong: %s\033[0m\n' "$OUTD"
[ -n "${NO_OPEN:-}" ] || open "$OUTD"
