//! In-app update from GitHub Releases: download this system's package, check its
//! SHA-256 against the release's SHA256SUMS and its code signature (NTCOM on
//! Windows, notarized Developer ID of the same team on macOS), then install and
//! restart. No extra update key: trust comes from the code signatures.

use serde::Serialize;
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter};

pub const RELEASES_API: &str = "https://api.github.com/repos/nhcntcom-rgb/viewshot/releases/latest";

#[derive(Clone, Serialize)]
pub struct Progress {
    pub stage: &'static str,
    pub done: u64,
    pub total: u64,
}

fn agent(current: &str) -> String {
    format!("viewshot/{current}")
}

/// The latest published release, or None when there is none yet.
pub fn latest_release(current: &str) -> Result<Option<serde_json::Value>, String> {
    let resp = ureq::get(RELEASES_API)
        .set("User-Agent", &agent(current))
        .set("Accept", "application/vnd.github+json")
        .timeout(Duration::from_secs(10))
        .call();
    let body = match resp {
        Ok(r) => r.into_string().map_err(|e| e.to_string())?,
        Err(ureq::Error::Status(404, _)) => return Ok(None),
        Err(e) => return Err(e.to_string()),
    };
    serde_json::from_str(&body).map(Some).map_err(|e| e.to_string())
}

fn asset_url(release: &serde_json::Value, name: &str) -> Option<String> {
    release["assets"].as_array()?.iter().find(|a| a["name"].as_str() == Some(name))?["browser_download_url"].as_str().map(String::from)
}

/// Hash for `name` in a SHA256SUMS file ("<hex>  <name>" lines, as written by shasum and the signing kits).
pub fn sum_for(sums: &str, name: &str) -> Option<String> {
    sums.lines().find_map(|l| {
        let mut it = l.split_whitespace();
        let hash = it.next()?;
        let file = it.last()?.trim_start_matches('*');
        (file == name && hash.len() == 64).then(|| hash.to_ascii_lowercase())
    })
}

fn download(app: &AppHandle, url: &str, dest: &Path, current: &str) -> Result<String, String> {
    let resp = ureq::get(url).set("User-Agent", &agent(current)).timeout(Duration::from_secs(900)).call().map_err(|e| e.to_string())?;
    let total: u64 = resp.header("Content-Length").and_then(|v| v.parse().ok()).unwrap_or(0);
    let mut reader = resp.into_reader();
    let mut file = std::fs::File::create(dest).map_err(|e| e.to_string())?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 64 * 1024];
    let (mut done, mut last) = (0u64, Instant::now());
    loop {
        let n = reader.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        file.write_all(&buf[..n]).map_err(|e| e.to_string())?;
        hasher.update(&buf[..n]);
        done += n as u64;
        if last.elapsed() > Duration::from_millis(150) {
            last = Instant::now();
            let _ = app.emit_to("settings", "update-progress", Progress { stage: "download", done, total });
        }
    }
    let _ = app.emit_to("settings", "update-progress", Progress { stage: "download", done, total: total.max(done) });
    Ok(hasher.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

fn stage(app: &AppHandle, stage: &'static str) {
    let _ = app.emit_to("settings", "update-progress", Progress { stage, done: 0, total: 0 });
}

#[cfg(windows)]
fn hidden(cmd: &mut Command) -> &mut Command {
    use std::os::windows::process::CommandExt;
    cmd.creation_flags(0x0800_0000) // CREATE_NO_WINDOW
}

/// Authenticode must be valid and signed by NTCOM.
#[cfg(windows)]
fn verify_windows(file: &Path) -> Result<(), String> {
    let path = file.display().to_string().replace('\'', "''");
    let script = format!("$s = Get-AuthenticodeSignature -LiteralPath '{path}'; '{{0}}|{{1}}' -f $s.Status, $s.SignerCertificate.Subject");
    let out = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", &script])).output().map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
    let (status, subject) = text.split_once('|').unwrap_or((text.as_str(), ""));
    if status != "Valid" {
        return Err(format!("chữ ký số của tệp tải về không hợp lệ ({status})"));
    }
    if !subject.contains("NTCOM") {
        return Err(format!("tệp tải về không do NTCOM ký ({subject})"));
    }
    Ok(())
}

#[cfg(target_os = "macos")]
fn team_of(bundle: &Path) -> Option<String> {
    let out = Command::new("codesign").args(["-dv", "--verbose=2"]).arg(bundle).output().ok()?;
    String::from_utf8_lossy(&out.stderr)
        .lines()
        .find_map(|l| l.strip_prefix("TeamIdentifier="))
        .map(|t| t.trim().to_string())
        .filter(|t| t != "not set")
}

/// Code signature valid, accepted by Gatekeeper (notarized), same team as the running app.
#[cfg(target_os = "macos")]
fn verify_macos(new_app: &Path, current: &Path) -> Result<(), String> {
    let ok = |args: &[&str]| Command::new(args[0]).args(&args[1..]).arg(new_app).status().map(|s| s.success()).unwrap_or(false);
    if !ok(&["codesign", "--verify", "--deep", "--strict"]) {
        return Err("chữ ký của bản tải về không hợp lệ".into());
    }
    if !ok(&["spctl", "-a", "-t", "exec"]) {
        return Err("bản tải về chưa được Apple công chứng (Gatekeeper từ chối)".into());
    }
    if let Some(team) = team_of(current) {
        if team_of(new_app).as_deref() != Some(team.as_str()) {
            return Err("bản tải về không cùng nhà phát triển với bản đang cài".into());
        }
    }
    Ok(())
}

#[cfg(target_os = "macos")]
fn current_bundle() -> Result<PathBuf, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    exe.ancestors().find(|p| p.extension().map(|e| e == "app").unwrap_or(false)).map(Path::to_path_buf).ok_or_else(|| "không tìm thấy gói viewshot.app".into())
}

/// Removes what a previous portable update left behind.
pub fn cleanup() {
    #[cfg(windows)]
    if let Ok(exe) = std::env::current_exe() {
        let _ = std::fs::remove_file(exe.with_extension("exe.old"));
    }
}

/// Downloads, verifies and installs the latest release, then restarts the app.
pub fn install(app: &AppHandle) -> Result<(), String> {
    let current = app.package_info().version.to_string();
    let release = latest_release(&current)?.ok_or("chưa có bản phát hành")?;
    let tag = release["tag_name"].as_str().unwrap_or("").trim_start_matches('v').to_string();
    if !crate::version::is_newer(&tag, &current) {
        return Err("đang dùng bản mới nhất".into());
    }
    let dir: PathBuf = std::env::temp_dir().join(format!("viewshot-update-{tag}"));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;

    #[cfg(windows)]
    let (exe, installed) = {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let installed = exe.parent().map(|d| d.join("uninstall.exe").exists()).unwrap_or(false);
        (exe, installed)
    };
    #[cfg(windows)]
    let (name, sums_name) = if installed { (format!("viewshot_{tag}_x64-setup.exe"), "SHA256SUMS.txt") } else { (format!("viewshot_{tag}_portable_x64.exe"), "SHA256SUMS.txt") };
    #[cfg(target_os = "macos")]
    let (name, sums_name) = (format!("viewshot_{tag}_macos_universal.app.zip"), "SHA256SUMS-macos.txt");
    #[cfg(not(any(windows, target_os = "macos")))]
    return Err("tự cập nhật chưa hỗ trợ hệ điều hành này".into());

    #[cfg(any(windows, target_os = "macos"))]
    {
        let url = asset_url(&release, &name).ok_or_else(|| format!("bản phát hành thiếu tệp {name}"))?;
        let sums_url = asset_url(&release, sums_name).ok_or_else(|| format!("bản phát hành thiếu tệp {sums_name}"))?;
        let sums = ureq::get(&sums_url).set("User-Agent", &agent(&current)).timeout(Duration::from_secs(30)).call().map_err(|e| e.to_string())?.into_string().map_err(|e| e.to_string())?;
        let expected = sum_for(&sums, &name).ok_or_else(|| format!("{sums_name} không có mã băm của {name}"))?;

        let file = dir.join(&name);
        let got = download(app, &url, &file, &current)?;
        stage(app, "verify");
        if got != expected {
            return Err("mã SHA-256 của tệp tải về không khớp, đã huỷ cập nhật".into());
        }

        #[cfg(windows)]
        {
            verify_windows(&file)?;
            stage(app, "install");
            if installed {
                // The installer closes this app, installs silently and starts the new version.
                hidden(Command::new(&file).arg("/S")).spawn().map_err(|e| e.to_string())?;
            } else {
                // A running exe can be renamed but not overwritten.
                let old = exe.with_extension("exe.old");
                let _ = std::fs::remove_file(&old);
                std::fs::rename(&exe, &old).map_err(|e| e.to_string())?;
                if let Err(e) = std::fs::copy(&file, &exe) {
                    let _ = std::fs::rename(&old, &exe);
                    return Err(e.to_string());
                }
                // Start the new exe once this one has quit (single instance).
                let cmd = format!("ping -n 3 127.0.0.1 >NUL & start \"\" \"{}\"", exe.display());
                hidden(Command::new("cmd").args(["/C", &cmd])).spawn().map_err(|e| e.to_string())?;
            }
        }

        #[cfg(target_os = "macos")]
        {
            let bundle = current_bundle()?;
            let unpack = dir.join("app");
            let st = Command::new("ditto").args(["-x", "-k"]).arg(&file).arg(&unpack).status().map_err(|e| e.to_string())?;
            if !st.success() {
                return Err("không giải nén được bản tải về".into());
            }
            let new_app = unpack.join("viewshot.app");
            verify_macos(&new_app, &bundle)?;
            stage(app, "install");
            let backup = dir.join("viewshot-old.app");
            let mv = |a: &Path, b: &Path| Command::new("mv").arg(a).arg(b).status().map(|s| s.success()).unwrap_or(false);
            if !mv(&bundle, &backup) {
                return Err(format!("không ghi được vào {} (cần quyền ghi thư mục Applications)", bundle.parent().map(|p| p.display().to_string()).unwrap_or_default()));
            }
            if !mv(&new_app, &bundle) {
                let _ = mv(&backup, &bundle);
                return Err("không thay được app, đã giữ nguyên bản cũ".into());
            }
            let cmd = format!("sleep 1; open '{}'", bundle.display().to_string().replace('\'', "'\\''"));
            Command::new("sh").args(["-c", &cmd]).spawn().map_err(|e| e.to_string())?;
        }

        app.exit(0);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::sum_for;

    #[test]
    fn sums() {
        let s = "AAA  other.exe\n0123456789abcdef0123456789ABCDEF0123456789abcdef0123456789abcdef  viewshot_0.5.0_x64-setup.exe\r\n";
        assert_eq!(sum_for(s, "viewshot_0.5.0_x64-setup.exe").unwrap(), "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef");
        assert!(sum_for(s, "missing.exe").is_none());
        assert!(sum_for(s, "other.exe").is_none());
    }
}
