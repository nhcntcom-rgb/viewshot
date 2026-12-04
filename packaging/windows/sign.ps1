<#
viewshot: ký số bằng YubiKey (chứng thư SSL.com OV của NTCOM CO., LTD) và xuất bộ cài.

Chạy sign.cmd (nhấp đúp) hoặc:  powershell -ExecutionPolicy Bypass -File sign.ps1
Kết quả: thư mục outputs\ gồm bộ cài, bản portable, SHA256SUMS.txt và một file zip.
Windows sẽ hỏi PIN của YubiKey khi ký (3 chữ ký: app, trình gỡ cài, bộ cài).
#>
param(
  [string]$Thumbprint = "AEC2AE7C0866DC174A5DBBB2F3CAB9940BCAF0EB",
  [string]$TimestampUrl = "http://ts.ssl.com"
)
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
Set-Location $root
$Version = (Get-Content (Join-Path $root "version.txt") -Raw).Trim()

function Step($msg) { Write-Host ""; Write-Host "==> $msg" -ForegroundColor Cyan }
function Fail($msg) { Write-Host ""; Write-Host "LỖI: $msg" -ForegroundColor Red; exit 1 }

Write-Host "viewshot $Version - ký số và đóng gói bộ cài Windows" -ForegroundColor Green

# 1. Chứng thư trên YubiKey
Step "Kiểm tra chứng thư ký mã trên YubiKey"
$script:machineStore = $false
function Get-SigningCert {
  foreach ($store in "Cert:\CurrentUser\My", "Cert:\LocalMachine\My") {
    $c = Get-ChildItem $store -ErrorAction SilentlyContinue | Where-Object Thumbprint -eq $Thumbprint | Select-Object -First 1
    if ($c) { $script:machineStore = ($store -like "*LocalMachine*"); return $c }
  }
  return $null
}

# Tìm nguyên nhân khi Windows chưa thấy chứng thư; trả về true nếu đã sửa được gì đó đáng thử lại.
function Show-Diagnosis {
  Write-Host ""
  Write-Host "  Chẩn đoán:" -ForegroundColor Yellow
  $fixed = $false
  foreach ($svc in "SCardSvr", "CertPropSvc") {
    $s = Get-Service $svc -ErrorAction SilentlyContinue
    if (-not $s) { Write-Host "   - Dịch vụ ${svc}: không có trên máy"; continue }
    if ($s.Status -ne "Running") {
      try {
        if ($s.StartType -eq "Disabled") { Set-Service $svc -StartupType Manual -ErrorAction Stop }
        Start-Service $svc -ErrorAction Stop
        Write-Host "   - Dịch vụ ${svc}: đang tắt, đã bật lên" -ForegroundColor Green
        $fixed = $true
      } catch {
        Write-Host "   - Dịch vụ ${svc}: đang tắt, KHÔNG bật được (chạy sign.cmd bằng Run as administrator)" -ForegroundColor Red
      }
    } else {
      Write-Host "   - Dịch vụ ${svc}: đang chạy"
    }
  }
  $driver = Get-ChildItem "HKLM:\SOFTWARE\Microsoft\Cryptography\Calais\SmartCards" -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match "YubiKey" }
  if ($driver) {
    Write-Host "   - YubiKey Smart Card Minidriver: đã cài"
  } else {
    Write-Host "   - YubiKey Smart Card Minidriver: CHƯA CÀI" -ForegroundColor Red
    Write-Host "     Tải bản Windows x64 tại https://www.yubico.com/support/download/smart-card-drivers-tools/ , cài xong rút cắm lại YubiKey."
  }
  $readers = @(Get-PnpDevice -Class SmartCardReader -PresentOnly -ErrorAction SilentlyContinue)
  if ($readers.Count -gt 0) {
    Write-Host ("   - Đầu đọc thẻ: {0}" -f (($readers | ForEach-Object FriendlyName) -join "; "))
  } else {
    Write-Host "   - Đầu đọc thẻ: không thấy YubiKey (kiểm tra đã cắm chưa, thử cổng USB khác)" -ForegroundColor Red
  }
  $scinfo = (certutil -scinfo -silent 2>&1 | Out-String) -replace "\s", ""
  if ($scinfo -match $Thumbprint) {
    Write-Host "   - Chứng thư ${Thumbprint}: CÓ trên YubiKey, nhưng Windows chưa nạp vào kho"
  } elseif ($scinfo -match "(?i)YubiKey") {
    Write-Host "   - YubiKey đọc được nhưng không thấy chứng thư $Thumbprint trên khoá này (cắm nhầm khoá?)" -ForegroundColor Red
  }
  return $fixed
}

# Không thấy đúng vân tay: tự tìm chứng thư ký mã của NTCOM còn hạn, có khoá (chứng thư được cấp lại có vân tay mới).
function Find-NtcomCodeSigningCert {
  foreach ($store in "Cert:\CurrentUser\My", "Cert:\LocalMachine\My") {
    $c = Get-ChildItem $store -CodeSigningCert -ErrorAction SilentlyContinue |
      Where-Object { $_.HasPrivateKey -and $_.NotAfter -gt (Get-Date) -and $_.Subject -match "NTCOM" } |
      Sort-Object NotAfter -Descending | Select-Object -First 1
    if ($c) { $script:machineStore = ($store -like "*LocalMachine*"); return $c }
  }
  return $null
}

$cert = Get-SigningCert
if (-not $cert -or -not $cert.HasPrivateKey) {
  $auto = Find-NtcomCodeSigningCert
  if ($auto) {
    Write-Host "  Không thấy vân tay $Thumbprint, dùng chứng thư ký mã NTCOM tìm được: $($auto.Thumbprint)" -ForegroundColor Yellow
    $Thumbprint = $auto.Thumbprint
    $cert = $auto
  }
}
if (-not $cert -or -not $cert.HasPrivateKey) {
  Write-Host "  Chưa thấy chứng thư có khoá, thử nạp lại từ YubiKey (certutil -user -repairstore)..."
  certutil -user -repairstore My $Thumbprint | Out-Null
  $cert = Get-SigningCert
}
$attempt = 0
while ((-not $cert -or -not $cert.HasPrivateKey) -and $attempt -lt 3) {
  $attempt++
  [void](Show-Diagnosis)
  Write-Host ""
  $answer = Read-Host "  Sửa xong mục báo đỏ (nếu có), RÚT RA CẮM LẠI YubiKey, đợi 5 giây rồi nhấn Enter để thử lại (gõ q để thoát)"
  if ($answer -eq "q") { exit 1 }
  certutil -user -repairstore My $Thumbprint | Out-Null
  $cert = Get-SigningCert
  if (-not $cert) { $cert = Find-NtcomCodeSigningCert; if ($cert) { $Thumbprint = $cert.Thumbprint } }
}
if (-not $cert) { Fail "Vẫn không thấy chứng thư $Thumbprint. Gửi ảnh màn hình phần Chẩn đoán ở trên cho bộ phận kỹ thuật." }
if (-not $cert.HasPrivateKey) { Fail "Có chứng thư nhưng không truy cập được khoá trên YubiKey (HasPrivateKey = False). Cài YubiKey Smart Card Minidriver rồi rút cắm lại khoá." }
if ($cert.NotAfter -lt (Get-Date)) { Fail "Chứng thư đã hết hạn ngày $($cert.NotAfter)." }
Write-Host "  $($cert.Subject)"
Write-Host "  Vân tay: $Thumbprint"
Write-Host "  Hiệu lực đến: $($cert.NotAfter)"
if ($script:machineStore) { Write-Host "  (nằm trong kho LocalMachine)" }

# 2. signtool
Step "Tìm signtool.exe"
function Find-SignTool {
  $cmd = Get-Command signtool.exe -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $local = Join-Path $root "tools\signtool\signtool.exe"
  if (Test-Path $local) { return $local }
  $kits = Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\bin"
  if (Test-Path $kits) {
    $f = Get-ChildItem $kits -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue |
      Where-Object { $_.FullName -match '\\x64\\' } | Sort-Object FullName -Descending | Select-Object -First 1
    if ($f) { return $f.FullName }
  }
  Write-Host "  Không có sẵn, tải Microsoft.Windows.SDK.BuildTools từ nuget.org..."
  $zip = Join-Path $env:TEMP "sdk-buildtools.zip"
  $dir = Join-Path $env:TEMP "sdk-buildtools"
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  Invoke-WebRequest "https://www.nuget.org/api/v2/package/Microsoft.Windows.SDK.BuildTools" -OutFile $zip -UseBasicParsing
  Expand-Archive $zip $dir -Force
  $f = Get-ChildItem $dir -Recurse -Filter signtool.exe | Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1
  if (-not $f) { return $null }
  New-Item -ItemType Directory -Force (Split-Path $local) | Out-Null
  Copy-Item (Join-Path $f.DirectoryName "*") (Split-Path $local) -Recurse -Force
  return $local
}
$signtool = Find-SignTool
if (-not $signtool) { Fail "Không tìm được signtool.exe. Cài Windows SDK (thành phần Signing Tools) rồi chạy lại." }
Write-Host "  $signtool"

function Sign-File($file) {
  $sm = @(); if ($script:machineStore) { $sm = @("/sm") }
  & $signtool sign @sm /sha1 $Thumbprint /fd sha256 /tr $TimestampUrl /td sha256 /d "viewshot" /du "https://github.com/nhcntcom-rgb/viewshot" $file
  if ($LASTEXITCODE -ne 0) { Fail "Ký thất bại: $file" }
}
function Test-Signed($file) {
  & $signtool verify /pa /q $file | Out-Null
  return ($LASTEXITCODE -eq 0)
}

# 3. Ký chương trình
$work = Join-Path $root "work"
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $work | Out-Null
Copy-Item (Join-Path $root "app\*") $work -Recurse -Force
Step "Ký viewshot.exe (nhập PIN YubiKey nếu được hỏi)"
Sign-File (Join-Path $work "viewshot.exe")

# 4. Đóng gói bộ cài, ký bộ cài và trình gỡ cài
Step "Đóng gói bộ cài và ký (bộ cài + trình gỡ cài)"
$setupName = "viewshot_${Version}_x64-setup.exe"
$setup = Join-Path $work $setupName
$smFlag = if ($script:machineStore) { "/sm " } else { "" }
$signLine = "`"$signtool`" sign $smFlag/sha1 $Thumbprint /fd sha256 /tr $TimestampUrl /td sha256 /d viewshot"
$defs = Join-Path $work "signdefs.nsh"
Set-Content $defs -Encoding ASCII -Value @(
  "!finalize '$signLine `"%1`"'",
  "!uninstfinalize '$signLine `"%1`"'"
)
$makensis = Join-Path $root "tools\nsis\makensis.exe"
& $makensis /V2 "/DVERSION=$Version" "/DSRC=$work" "/DOUTFILE=$setup" "/DSIGNDEFS=$defs" (Join-Path $root "installer\viewshot.nsi")
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $setup)) { Fail "Đóng gói bộ cài thất bại (makensis)." }

# 5. Kiểm tra chữ ký
Step "Kiểm tra chữ ký"
$portableName = "viewshot_${Version}_portable_x64.exe"
foreach ($f in @((Join-Path $work "viewshot.exe"), $setup)) {
  if (-not (Test-Signed $f)) { Fail "Chữ ký không hợp lệ: $f" }
  $sig = Get-AuthenticodeSignature $f
  Write-Host ("  OK  {0}  ({1})" -f (Split-Path $f -Leaf), $sig.SignerCertificate.Subject)
}

# 6. Xuất outputs
Step "Xuất kết quả vào outputs\"
$out = Join-Path $root "outputs"
New-Item -ItemType Directory -Force $out | Out-Null
Copy-Item $setup (Join-Path $out $setupName) -Force
Copy-Item (Join-Path $work "viewshot.exe") (Join-Path $out $portableName) -Force
$sums = foreach ($n in @($setupName, $portableName)) { "{0}  {1}" -f (Get-FileHash (Join-Path $out $n) -Algorithm SHA256).Hash.ToLower(), $n }
Set-Content (Join-Path $out "SHA256SUMS.txt") -Encoding ASCII -Value $sums
$zip = Join-Path $out "viewshot_${Version}_windows_signed.zip"
Remove-Item $zip -Force -ErrorAction SilentlyContinue
Compress-Archive -Path (Join-Path $out $setupName), (Join-Path $out $portableName), (Join-Path $out "SHA256SUMS.txt") -DestinationPath $zip
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ""
Get-ChildItem $out | ForEach-Object { Write-Host ("  {0,-48} {1,8:N0} KB" -f $_.Name, ($_.Length / 1KB)) }
Step "Chuyển bộ cài đã ký"
# Signing is done: from here every step is best effort. With "Stop", Windows
# PowerShell turns gh's error text (e.g. "release not found") into a fatal
# error, and the copy to OneDrive was skipped.
$ErrorActionPreference = "Continue"
$files = @((Join-Path $out $setupName), (Join-Path $out $portableName), (Join-Path $out "SHA256SUMS.txt"))
# gh may be installed but not on PATH yet (window opened before the install): try the default folders.
$gh = Get-Command gh -ErrorAction SilentlyContinue
if (-not $gh) {
  foreach ($p in @("$env:ProgramFiles\GitHub CLI\gh.exe", "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe")) {
    if (Test-Path $p) { Set-Alias gh $p -Scope Script; $gh = Get-Command gh -ErrorAction SilentlyContinue; break }
  }
}
if ($gh) {
  & gh auth status *> $null
  if ($LASTEXITCODE -eq 0) {
    & gh release view "v$Version" --repo nhcntcom-rgb/viewshot *> $null
    if ($LASTEXITCODE -eq 0) {
      & gh release upload "v$Version" --repo nhcntcom-rgb/viewshot --clobber @files
      if ($LASTEXITCODE -eq 0) { Write-Host "  OK  đã tải lên GitHub Release v$Version (bản nháp)" -ForegroundColor Green }
    } else { Write-Host "  Chưa có bản phát hành v$Version trên GitHub, bỏ qua bước tải lên." }
  } else { Write-Host "  Chưa đăng nhập GitHub CLI (gh auth login), bỏ qua tải lên GitHub." }
} else { Write-Host "  Chưa cài GitHub CLI (gh), bỏ qua tải lên GitHub." }
$od = if ($env:OneDriveCommercial) { $env:OneDriveCommercial } else { $env:OneDrive }
if ($od -and (Test-Path (Join-Path $od "WikiAI"))) {
  $target = Join-Path $od "WikiAI\Projects\WikiAI_OS\viewshot\signed\$Version\windows"
  New-Item -ItemType Directory -Force $target | Out-Null
  Copy-Item $files $target -Force
  Write-Host "  OK  đã chép vào OneDrive: $target" -ForegroundColor Green
}

Write-Host ""
Write-Host "XONG. Bộ cài đã ký nằm trong: $out" -ForegroundColor Green
Start-Process explorer.exe $out
