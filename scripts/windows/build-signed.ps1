<#
Builds viewshot on Windows and signs the app, the installer and the uninstaller
with the NTCOM code signing certificate on the YubiKey (SSL.com OV).

Needs: Rust (rustup), Node.js 20+, Visual Studio Build Tools (C++), signtool.exe on PATH
(Windows SDK), YubiKey Smart Card Minidriver, the YubiKey plugged in. Windows asks for the PIN.

  powershell -ExecutionPolicy Bypass -File scripts\windows\build-signed.ps1
#>
param(
  [string]$Thumbprint = "4B629BAA80EF44A0E3DAACDACC5F1822016D255F"
)
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..\..")

if (-not (Get-Command signtool -ErrorAction SilentlyContinue)) { throw "signtool.exe not found on PATH (install the Windows SDK)." }
$cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object Thumbprint -eq $Thumbprint
if (-not $cert) { throw "Certificate $Thumbprint not in CurrentUser\My. Plug in the YubiKey, then: certutil -user -repairstore My $Thumbprint" }
if (-not $cert.HasPrivateKey) { throw "Certificate found but no private key: install the YubiKey Smart Card Minidriver and replug the key." }

$config = "src-tauri\tauri.windows-sign.json"
if ($Thumbprint -ne "4B629BAA80EF44A0E3DAACDACC5F1822016D255F") {
  $config = Join-Path $env:TEMP "viewshot-sign.json"
  (Get-Content "src-tauri\tauri.windows-sign.json" -Raw) -replace "4B629BAA80EF44A0E3DAACDACC5F1822016D255F", $Thumbprint | Set-Content $config
}

npm install
npx tauri build --config $config

$out = "dist"
New-Item -ItemType Directory -Force $out | Out-Null
Copy-Item src-tauri\target\release\bundle\nsis\*.exe, src-tauri\target\release\bundle\msi\*.msi $out -Force
Copy-Item src-tauri\target\release\viewshot.exe (Join-Path $out "viewshot_portable_x64.exe") -Force
Get-ChildItem $out\* | ForEach-Object {
  signtool verify /pa /q $_.FullName
  if ($LASTEXITCODE -ne 0) { throw "Not signed: $($_.Name)" }
  Write-Host "Signed OK: $($_.Name)"
}
