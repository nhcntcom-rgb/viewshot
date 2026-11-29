# Signing viewshot

## macOS: Developer ID + notarization (in CI)

Set these repository secrets (Settings > Secrets and variables > Actions). Without them CI builds an ad-hoc signed app.

| Secret | Value |
| --- | --- |
| `APPLE_CERTIFICATE` | base64 of the exported "Developer ID Application" certificate with its key (.p12): `base64 -i cert.p12 \| pbcopy` |
| `APPLE_CERTIFICATE_PASSWORD` | password chosen when exporting the .p12 |
| `APPLE_SIGNING_IDENTITY` | e.g. `Developer ID Application: NTCOM CO., LTD (TEAMID1234)` (`security find-identity -v -p codesigning`) |
| `APPLE_API_ISSUER` | App Store Connect > Users and Access > Integrations > Keys: Issuer ID |
| `APPLE_API_KEY` | the Key ID of that key (role Developer) |
| `APPLE_API_KEY_P8` | full text of the downloaded `AuthKey_XXXX.p8` |

The Tauri bundler imports the certificate into a temporary keychain, signs with the hardened runtime, notarizes and staples the app and the DMG.

## Windows: SSL.com OV certificate on the YubiKey (on a PC)

The private key never leaves the YubiKey, so Windows signing cannot run on GitHub's machines. On the PC with the key:

- **Signing kit (recommended, nothing to install):** every CI run uploads the artifact `viewshot-windows-sign-kit`
  (unsigned `viewshot.exe`, the NSIS script, NSIS, `sign.cmd`/`sign.ps1`). Unzip it, double-click `sign.cmd`,
  enter the YubiKey PIN. It signs the program, builds the installer, signs the installer and its uninstaller,
  verifies every signature and writes `outputs\` (setup.exe, portable exe, SHA256SUMS.txt, a zip).
- Full signed build (app, installer, uninstaller, MSI, portable): `scripts\windows\build-signed.ps1`
- Or sign the files of a draft release made by CI: `scripts\windows\sign-release.ps1 -Tag v0.2.0`

Certificate: subject "NTCOM CO., LTD", SHA-1 thumbprint `AEC2AE7C0866DC174A5DBBB2F3CAB9940BCAF0EB`, validity: check with `certutil -user -store My AEC2AE7C0866DC174A5DBBB2F3CAB9940BCAF0EB`; timestamps from `http://ts.ssl.com`.

## Release steps

1. Bump `version` in `src-tauri/tauri.conf.json`, `src-tauri/Cargo.toml`, `package.json`.
2. `git tag v0.x.y && git push origin v0.x.y`: CI builds both systems and makes a draft release (macOS signed and notarized when the secrets exist).
3. On the YubiKey PC: sign the Windows files (build-signed.ps1, upload with `gh release upload --clobber`, or sign-release.ps1).
4. Publish the draft.

## In-app updates

Settings > Update installs a newer release by itself. It looks for these exact file names on the
latest published release, so keep them as the kits write them:

| System | Package | Checksums |
| --- | --- | --- |
| Windows, installed | `viewshot_<ver>_x64-setup.exe` (run with `/S`, restarts the app) | `SHA256SUMS.txt` |
| Windows, portable | `viewshot_<ver>_portable_x64.exe` (replaces the running exe) | `SHA256SUMS.txt` |
| macOS | `viewshot_<ver>_macos_universal.app.zip` (replaces the app bundle) | `SHA256SUMS-macos.txt` |

Before installing, the app checks the SHA-256 against the checksums file and the code signature:
Authenticode valid and signed by NTCOM on Windows; on macOS a valid signature accepted by Gatekeeper
(notarized) from the same Team ID as the installed app. Any mismatch stops the update.
