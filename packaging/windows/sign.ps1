<#
viewshot: ký số bằng YubiKey (chứng thư SSL.com OV của NTCOM CO., LTD) và xuất bộ cài.

Chạy sign.cmd (nhấp đúp) hoặc:  powershell -ExecutionPolicy Bypass -File sign.ps1
Kết quả: thư mục outputs\ gồm bộ cài, bản portable, SHA256SUMS.txt và một file zip.
Windows sẽ hỏi PIN của YubiKey khi ký (3 chữ ký: app, trình gỡ cài, bộ cài).
#>
param(
  [string]$Thumbprint = "4B629BAA80EF44A0E3DAACDACC5F1822016D255F",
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
function Get-SigningCert { Get-ChildItem Cert:\CurrentUser\My | Where-Object Thumbprint -eq $Thumbprint | Select-Object -First 1 }
$cert = Get-SigningCert
if (-not $cert -or -not $cert.HasPrivateKey) {
  Write-Host "  Chưa thấy chứng thư có khoá, thử nạp lại từ YubiKey (certutil -user -repairstore)..."
  certutil -user -repairstore My $Thumbprint | Out-Null
  $cert = Get-SigningCert
}
if (-not $cert) { Fail "Không thấy chứng thư $Thumbprint. Cắm YubiKey, cài YubiKey Smart Card Minidriver, rút cắm lại rồi chạy lại." }
if (-not $cert.HasPrivateKey) { Fail "Có chứng thư nhưng không truy cập được khoá trên YubiKey (HasPrivateKey = False). Cài YubiKey Smart Card Minidriver và kiểm tra dịch vụ SCardSvr, CertPropSvc." }
if ($cert.NotAfter -lt (Get-Date)) { Fail "Chứng thư đã hết hạn ngày $($cert.NotAfter)." }
Write-Host "  $($cert.Subject)"
Write-Host "  Hiệu lực đến: $($cert.NotAfter)"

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
  & $signtool sign /sha1 $Thumbprint /fd sha256 /tr $TimestampUrl /td sha256 /d "viewshot" /du "https://github.com/nhcntcom-rgb/viewshot" $file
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
$signLine = "`"$signtool`" sign /sha1 $Thumbprint /fd sha256 /tr $TimestampUrl /td sha256 /d viewshot"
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
Write-Host ""
Write-Host "XONG. Bộ cài đã ký nằm trong: $out" -ForegroundColor Green
Start-Process explorer.exe $out
