<#
Signs the Windows files of a draft GitHub release with the YubiKey and uploads
them back. Quicker than build-signed.ps1, but the program inside the installer
stays as CI built it; prefer build-signed.ps1 for public releases.

Needs: GitHub CLI (gh auth login), signtool.exe, the YubiKey plugged in.

  powershell -ExecutionPolicy Bypass -File scripts\windows\sign-release.ps1 -Tag v0.2.0
#>
param(
  [Parameter(Mandatory = $true)][string]$Tag,
  [string]$Repo = "nhcntcom-rgb/viewshot",
  [string]$Thumbprint = "AEC2AE7C0866DC174A5DBBB2F3CAB9940BCAF0EB"
)
$ErrorActionPreference = "Stop"
$dir = Join-Path $env:TEMP "viewshot-$Tag"
Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
gh release download $Tag --repo $Repo --pattern "*.exe" --pattern "*.msi" --dir $dir
foreach ($f in Get-ChildItem $dir\*) {
  signtool sign /sha1 $Thumbprint /fd sha256 /tr http://ts.ssl.com /td sha256 /v $f.FullName
  if ($LASTEXITCODE -ne 0) { throw "Signing failed: $($f.Name)" }
  signtool verify /pa /q $f.FullName
  if ($LASTEXITCODE -ne 0) { throw "Verify failed: $($f.Name)" }
}
gh release upload $Tag (Get-ChildItem $dir\*).FullName --repo $Repo --clobber
Write-Host "Signed and uploaded. Publish the draft at https://github.com/$Repo/releases"
