mod capture;
mod hotkey_text;
mod version;
mod layout;
mod naming;
mod ocr;
mod platform;
mod settings;
mod updater;

use serde::Serialize;
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU32, Ordering};
use std::sync::{Mutex, OnceLock};
use tauri::ipc::{InvokeBody, Request};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri_plugin_opener::OpenerExt;
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, RunEvent, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Shortcut, ShortcutState};

use capture::Frame;
use settings::Settings;

// MARK: state

struct Pin {
    png: Vec<u8>,
    text: Option<String>,
}

#[derive(Clone, Serialize)]
struct OcrOut {
    text: String,
    markdown: Option<String>,
}

#[derive(Default)]
struct AppState {
    frame: Mutex<Option<Frame>>,
    pins: Mutex<HashMap<u32, Pin>>,
    texts: Mutex<HashMap<u32, OcrOut>>,
    next_id: AtomicU32,
    pins_hidden: AtomicBool,
    capturing: AtomicBool,
    /// The overlay is on screen and should be sending heartbeats.
    overlay_live: AtomicBool,
    /// Time of the overlay's last heartbeat (ms since the Unix epoch).
    last_ping: AtomicI64,
    /// The main thread is watched until this time (ms since the Unix epoch), as
    /// well as during a capture: a stuck web view can block it.
    watch_until: AtomicI64,
    /// A file dialog is open: it may hold the main thread on purpose.
    dialog_open: AtomicBool,
    settings: Mutex<Settings>,
    /// Hotkeys currently registered with the system, and their action.
    registered: Mutex<Vec<(Shortcut, String)>>,
    /// Tray menu items per action with their base title, to show the current hotkey.
    menu_items: Mutex<HashMap<String, (MenuItem<tauri::Wry>, String)>>,
}

impl AppState {
    fn id(&self) -> u32 {
        self.next_id.fetch_add(1, Ordering::Relaxed) + 1
    }
    fn settings(&self) -> Settings {
        self.settings.lock().unwrap().clone()
    }
}

// MARK: text

fn is_vi() -> bool {
    static VI: OnceLock<bool> = OnceLock::new();
    *VI.get_or_init(|| sys_locale::get_locale().map(|l| l.starts_with("vi")).unwrap_or(false))
}

fn t(vi: &'static str, en: &'static str) -> &'static str {
    if is_vi() { vi } else { en }
}

// MARK: images

fn encode_png(rgba: &[u8], w: u32, h: u32) -> Result<Vec<u8>, String> {
    let mut out = Vec::new();
    {
        let mut enc = png::Encoder::new(&mut out, w, h);
        enc.set_color(png::ColorType::Rgba);
        enc.set_depth(png::BitDepth::Eight);
        enc.set_compression(png::Compression::Fast);
        let mut wr = enc.write_header().map_err(|e| e.to_string())?;
        wr.write_image_data(rgba).map_err(|e| e.to_string())?;
    }
    Ok(out)
}

/// PNG to 8-bit RGBA.
fn decode_png(data: &[u8]) -> Result<(Vec<u8>, u32, u32), String> {
    let mut dec = png::Decoder::new(std::io::Cursor::new(data));
    dec.set_transformations(png::Transformations::normalize_to_color8() | png::Transformations::ALPHA);
    let mut reader = dec.read_info().map_err(|e| e.to_string())?;
    let mut buf = vec![0; reader.output_buffer_size()];
    let info = reader.next_frame(&mut buf).map_err(|e| e.to_string())?;
    buf.truncate(info.buffer_size());
    let (w, h) = (info.width, info.height);
    let rgba = match info.color_type {
        png::ColorType::Rgba => buf,
        png::ColorType::GrayscaleAlpha => buf.chunks_exact(2).flat_map(|p| [p[0], p[0], p[0], p[1]]).collect(),
        png::ColorType::Rgb => buf.chunks_exact(3).flat_map(|p| [p[0], p[1], p[2], 255]).collect(),
        png::ColorType::Grayscale => buf.iter().flat_map(|&g| [g, g, g, 255]).collect(),
        _ => return Err("unsupported PNG".into()),
    };
    Ok((rgba, w, h))
}

fn write_image(path: &Path, png_data: &[u8]) -> Result<(), String> {
    let ext = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
    if ext == "jpg" || ext == "jpeg" {
        let (rgba, w, h) = decode_png(png_data)?;
        let enc = jpeg_encoder::Encoder::new_file(path, 92).map_err(|e| e.to_string())?;
        enc.encode(&rgba, w as u16, h as u16, jpeg_encoder::ColorType::Rgba).map_err(|e| e.to_string())
    } else {
        std::fs::write(path, png_data).map_err(|e| e.to_string())
    }
}

/// Puts the image on the clipboard, retrying for up to 3 s: another app can hold
/// the clipboard for a while.
fn copy_png_to_clipboard(app: &AppHandle, png_data: &[u8]) -> Result<(), String> {
    let (rgba, w, h) = decode_png(png_data)?;
    let mut wait = 20;
    let start = std::time::Instant::now();
    loop {
        match set_clipboard_image(app, png_data, &rgba, w, h) {
            Ok(()) => return Ok(()),
            Err(e) if start.elapsed() < std::time::Duration::from_secs(3) => {
                log_line(app, &format!("copy retry: {e}"));
                std::thread::sleep(std::time::Duration::from_millis(wait));
                wait = (wait * 2).min(400);
            }
            Err(e) => return Err(e),
        }
    }
}

/// Windows: everything is prepared before the clipboard is opened, so it stays
/// open only for the copies. arboard re-encoded a PNG while holding it open
/// (about 650 ms for a 6K shot), and SetClipboardData then failed with error
/// 1418 (clipboard not open). The clipboard is opened for one of our windows,
/// as Windows expects when data is set after EmptyClipboard.
#[cfg(windows)]
fn set_clipboard_image(app: &AppHandle, png: &[u8], rgba: &[u8], w: u32, h: u32) -> Result<(), String> {
    use clipboard_win::{formats::CF_DIBV5, raw, register_format, Clipboard};
    let dib = dib_v5(rgba, w, h);
    let png_format = register_format("PNG").map(|f| f.get());
    let owner = overlay(app).and_then(|w| w.hwnd().ok()).map(|h| h.0 as _).unwrap_or(std::ptr::null_mut());
    let _open = Clipboard::new_attempts_for(owner, 10).map_err(|e| format!("open clipboard: {e}"))?;
    raw::empty().map_err(|e| format!("empty clipboard: {e}"))?;
    // PNG first: many apps take the first format they understand.
    if let Some(f) = png_format {
        raw::set_without_clear(f, png).map_err(|e| format!("set PNG: {e}"))?;
    }
    raw::set_without_clear(CF_DIBV5, &dib).map_err(|e| format!("set DIBV5: {e}"))
}

#[cfg(not(windows))]
fn set_clipboard_image(_app: &AppHandle, _png: &[u8], rgba: &[u8], w: u32, h: u32) -> Result<(), String> {
    let image = arboard::ImageData { width: w as usize, height: h as usize, bytes: std::borrow::Cow::Borrowed(rgba) };
    arboard::Clipboard::new().and_then(|mut cb| cb.set_image(image)).map_err(|e| e.to_string())
}

/// CF_DIBV5 data: BITMAPV5HEADER, then 32-bit BGRA rows bottom-up (Word and
/// WordPad cannot paste a top-down DIB).
#[cfg_attr(not(windows), allow(dead_code))]
fn dib_v5(rgba: &[u8], w: u32, h: u32) -> Vec<u8> {
    let mut out = Vec::with_capacity(124 + rgba.len());
    let u32le = |out: &mut Vec<u8>, v: u32| out.extend_from_slice(&v.to_le_bytes());
    u32le(&mut out, 124); // bV5Size
    u32le(&mut out, w); // bV5Width
    u32le(&mut out, h); // bV5Height (positive: bottom-up)
    out.extend_from_slice(&1u16.to_le_bytes()); // bV5Planes
    out.extend_from_slice(&32u16.to_le_bytes()); // bV5BitCount
    u32le(&mut out, 3); // bV5Compression = BI_BITFIELDS
    u32le(&mut out, 4 * w * h); // bV5SizeImage
    for _ in 0..4 {
        u32le(&mut out, 0); // pels per meter x/y, colours used/important
    }
    for mask in [0x00ff_0000, 0x0000_ff00, 0x0000_00ff, 0xff00_0000] {
        u32le(&mut out, mask); // red, green, blue, alpha masks
    }
    u32le(&mut out, 0x7352_4742); // bV5CSType = LCS_sRGB
    out.extend_from_slice(&[0; 36 + 12]); // endpoints, gamma
    u32le(&mut out, 4); // bV5Intent = LCS_GM_IMAGES
    for _ in 0..3 {
        u32le(&mut out, 0); // profile data, profile size, reserved
    }
    let row = 4 * w as usize;
    for y in (0..h as usize).rev() {
        for p in rgba[y * row..(y + 1) * row].chunks_exact(4) {
            out.extend_from_slice(&[p[2], p[1], p[0], p[3]]);
        }
    }
    out
}

fn save_to_folder(app: &AppHandle, png_data: &[u8]) -> Result<std::path::PathBuf, String> {
    let s = app.state::<AppState>().settings();
    let dir = s.save_dir(app);
    let base = naming::base_name(&s.name_pattern, &chrono::Local::now());
    let path = naming::unique_path(&dir, &base, if s.jpeg { "jpg" } else { "png" }, |p| p.exists());
    write_image(&path, png_data)?;
    Ok(path)
}

fn auto_save(app: &AppHandle, png_data: &[u8]) {
    if app.state::<AppState>().settings().auto_save {
        if let Err(e) = save_to_folder(app, png_data) {
            eprintln!("viewshot: auto save failed: {e}");
        }
    }
}

fn save_with_dialog(app: &AppHandle, png_data: &[u8]) -> Result<bool, String> {
    let state = app.state::<AppState>();
    let s = state.settings();
    let name = format!("{}.{}", naming::base_name(&s.name_pattern, &chrono::Local::now()), if s.jpeg { "jpg" } else { "png" });
    state.dialog_open.store(true, Ordering::SeqCst);
    let picked = app
        .dialog()
        .file()
        .set_directory(s.dialog_dir(app))
        .set_file_name(name)
        .add_filter("PNG", &["png"])
        .add_filter("JPEG", &["jpg", "jpeg"])
        .blocking_save_file();
    state.dialog_open.store(false, Ordering::SeqCst);
    let Some(picked) = picked else { return Ok(false) };
    let path = picked.into_path().map_err(|e| e.to_string())?;
    write_image(&path, png_data)?;
    if let Some(dir) = path.parent() {
        let mut st = state.settings.lock().unwrap();
        st.last_save_folder = dir.to_string_lossy().into_owned();
        let _ = settings::save(app, &st);
    }
    Ok(true)
}

fn raw_body(request: &Request<'_>) -> Result<Vec<u8>, String> {
    match request.body() {
        InvokeBody::Raw(b) => Ok(b.clone()),
        _ => Err("expected raw image bytes".into()),
    }
}

fn header_f64(request: &Request<'_>, name: &str) -> f64 {
    request.headers().get(name).and_then(|v| v.to_str().ok()).and_then(|v| v.parse().ok()).unwrap_or(0.0)
}

// MARK: windows

fn overlay(app: &AppHandle) -> Option<WebviewWindow> {
    app.get_webview_window("overlay")
}

fn create_overlay(app: &AppHandle) -> tauri::Result<()> {
    WebviewWindowBuilder::new(app, "overlay", WebviewUrl::App("overlay.html".into()))
        .title("viewshot")
        .decorations(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .visible(false)
        .focused(false)
        .build()?;
    Ok(())
}

/// Runs `f` on the main thread from a fresh event-loop turn. Window work must go
/// through here: run_on_main_thread called on the main thread runs `f` at once,
/// inside the current command or event handler, and on Windows a web view built
/// there never finishes (a blank white window, IPC stuck).
fn on_main_later(app: &AppHandle, f: impl FnOnce() + Send + 'static) {
    let app = app.clone();
    std::thread::spawn(move || {
        let _ = app.run_on_main_thread(f);
    });
}

/// Shows a short notice near the bottom right corner.
fn toast(app: &AppHandle, message: &str) {
    let app2 = app.clone();
    let message = message.to_string();
    on_main_later(app, move || {
        if let Some(w) = app2.get_webview_window("toast") {
            let _ = w.close();
        }
        let (w, h) = (380.0, 64.0);
        let (mut x, mut y) = (40.0, 40.0);
        if let Ok(Some(m)) = app2.primary_monitor() {
            let s = m.scale_factor();
            x = m.position().x as f64 / s + m.size().width as f64 / s - w - 24.0;
            y = m.position().y as f64 / s + m.size().height as f64 / s - h - 72.0;
        }
        let url = format!("toast.html?m={}", urlencode(&message));
        let _ = WebviewWindowBuilder::new(&app2, "toast", WebviewUrl::App(url.into()))
            .title("viewshot")
            .decorations(false)
            .resizable(false)
            .always_on_top(true)
            .skip_taskbar(true)
            .focused(false)
            .position(x, y)
            .inner_size(w, h)
            .build();
    });
}

fn urlencode(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

fn open_pin(app: &AppHandle, png: Vec<u8>, text: Option<String>, x: f64, y: f64, w: f64, h: f64) {
    let state = app.state::<AppState>();
    let id = state.id();
    state.pins.lock().unwrap().insert(id, Pin { png, text });
    state.pins_hidden.store(false, Ordering::Relaxed);
    let app2 = app.clone();
    on_main_later(app, move || {
        let _ = WebviewWindowBuilder::new(&app2, format!("pin-{id}"), WebviewUrl::App(format!("pin.html?id={id}").into()))
            .title("viewshot pin")
            .decorations(false)
            .resizable(false)
            .always_on_top(true)
            .skip_taskbar(true)
            .visible_on_all_workspaces(true)
            .focused(false)
            .position(x, y)
            .inner_size(w.max(24.0), h.max(24.0))
            .build();
        for w in app2.webview_windows().values().filter(|w| w.label().starts_with("pin-")) {
            let _ = w.show();
        }
    });
}

fn open_text(app: &AppHandle, out: OcrOut, x: f64, y: f64) {
    let state = app.state::<AppState>();
    let id = state.id();
    state.texts.lock().unwrap().insert(id, out);
    let app2 = app.clone();
    on_main_later(app, move || {
        let _ = WebviewWindowBuilder::new(&app2, format!("text-{id}"), WebviewUrl::App(format!("text.html?id={id}").into()))
            .title(t("viewshot - Chữ trong ảnh", "viewshot - Text"))
            .always_on_top(true)
            .position(x, y)
            .inner_size(440.0, 340.0)
            .build();
    });
}

fn open_settings(app: &AppHandle, tab: Option<&str>) {
    if let Some(w) = app.get_webview_window("settings") {
        if let Some(tab) = tab {
            let _ = w.eval(&format!("show('{tab}'); if ('{tab}' === 'update') document.getElementById('checknow').click();"));
        }
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    let page = match tab { Some(t) => format!("settings.html#{t}"), None => "settings.html".into() };
    // Opened from the tray menu or a hotkey handler: build it on a fresh turn.
    let app2 = app.clone();
    on_main_later(app, move || {
        if app2.get_webview_window("settings").is_some() {
            return;
        }
        let _ = WebviewWindowBuilder::new(&app2, "settings", WebviewUrl::App(page.into()))
            .title(t("viewshot - Cài đặt", "viewshot - Settings"))
            .inner_size(620.0, 560.0)
            .resizable(false)
            .center()
            .build()
            .map(|w| w.set_focus());
    });
}

// MARK: actions

fn begin_capture(app: &AppHandle, intent: &'static str) {
    let state = app.state::<AppState>();
    if state.capturing.swap(true, Ordering::SeqCst) {
        return;
    }
    if !platform::has_screen_permission() {
        platform::request_screen_permission();
        state.capturing.store(false, Ordering::SeqCst);
        toast(app, t("Cần bật quyền Ghi màn hình cho viewshot trong Cài đặt hệ thống, rồi mở lại app.",
                     "Turn on Screen Recording for viewshot in System Settings, then reopen the app."));
        return;
    }
    let app = app.clone();
    std::thread::spawn(move || match { let t0 = std::time::Instant::now(); capture::grab(true).map(|f| (f, t0.elapsed())) } {
        Ok((frame, took)) => {
            log_line(&app, &format!("capture: {}x{} in {} ms", frame.width, frame.height, took.as_millis()));
            let p = frame.placement;
            let payload = serde_json::json!({
                "width": frame.width, "height": frame.height, "windows": frame.windows, "intent": intent,
                "magnifier": app.state::<AppState>().settings().magnifier,
            });
            *app.state::<AppState>().frame.lock().unwrap() = Some(frame);
            let app2 = app.clone();
            let _ = app.run_on_main_thread(move || {
                let Some(w) = overlay(&app2) else { return };
                if cfg!(target_os = "macos") {
                    let _ = w.set_position(tauri::LogicalPosition::new(p.x as f64, p.y as f64));
                    let _ = w.set_size(tauri::LogicalSize::new(p.w as f64, p.h as f64));
                } else {
                    let _ = w.set_position(tauri::PhysicalPosition::new(p.x, p.y));
                    let _ = w.set_size(tauri::PhysicalSize::new(p.w, p.h));
                }
                let _ = app2.emit_to("overlay", "capture", payload);
            });
        }
        Err(e) => {
            app.state::<AppState>().capturing.store(false, Ordering::SeqCst);
            toast(&app, &format!("{}: {e}", t("Không chụp được màn hình", "Capture failed")));
        }
    });
}

fn quick_capture(app: &AppHandle) {
    if !platform::has_screen_permission() {
        platform::request_screen_permission();
        return;
    }
    let app = app.clone();
    std::thread::spawn(move || {
        let r = capture::grab(false).and_then(|f| encode_png(&f.rgba, f.width, f.height)).and_then(|png| save_to_folder(&app, &png));
        match r {
            Ok(p) => toast(&app, &format!("{}: {}", t("Đã lưu", "Saved"), p.file_name().unwrap_or_default().to_string_lossy())),
            Err(e) => toast(&app, &e),
        }
    });
}

fn pin_clipboard(app: &AppHandle) {
    let Ok(mut cb) = arboard::Clipboard::new() else { return };
    let scale = app.primary_monitor().ok().flatten().map(|m| m.scale_factor()).unwrap_or(1.0);
    let center = |w: f64, h: f64| -> (f64, f64) {
        match app.primary_monitor().ok().flatten() {
            Some(m) => {
                let s = m.scale_factor();
                (m.position().x as f64 / s + (m.size().width as f64 / s - w) / 2.0, m.position().y as f64 / s + (m.size().height as f64 / s - h) / 2.0)
            }
            None => (100.0, 100.0),
        }
    };
    if let Ok(img) = cb.get_image() {
        if let Ok(png) = encode_png(&img.bytes, img.width as u32, img.height as u32) {
            let (w, h) = (img.width as f64 / scale, img.height as f64 / scale);
            let (x, y) = center(w, h);
            open_pin(app, png, None, x, y, w, h);
            return;
        }
    }
    if let Ok(text) = cb.get_text() {
        let text = text.trim().to_string();
        if !text.is_empty() {
            let (x, y) = center(360.0, 160.0);
            open_pin(app, Vec::new(), Some(text), x, y, 360.0, 160.0);
            return;
        }
    }
    toast(app, t("Clipboard không có ảnh hay chữ để ghim.", "Nothing to pin on the clipboard."));
}

fn toggle_pins(app: &AppHandle) {
    let state = app.state::<AppState>();
    let hide = !state.pins_hidden.fetch_xor(true, Ordering::Relaxed);
    for w in app.webview_windows().values().filter(|w| w.label().starts_with("pin-")) {
        let _ = if hide { w.hide() } else { w.show() };
    }
}

fn close_pins(app: &AppHandle) {
    for w in app.webview_windows().values().filter(|w| w.label().starts_with("pin-")) {
        let _ = w.close();
    }
}

fn dispatch(app: &AppHandle, action: &str) {
    match action {
        "capture" => begin_capture(app, "normal"),
        "quick" => quick_capture(app),
        "ocr" => begin_capture(app, "readText"),
        "ocr-copy" => begin_capture(app, "copyText"),
        "pin-clipboard" => pin_clipboard(app),
        "toggle-pins" => toggle_pins(app),
        "close-pins" => close_pins(app),
        "settings" => open_settings(app, None),
        "update" => open_settings(app, Some("update")),
        "quit" => app.exit(0),
        _ => {}
    }
}

// MARK: shortcuts

const ACTIONS: &[&str] = &["capture", "quick", "pin-clipboard", "toggle-pins", "ocr", "ocr-copy"];

/// Defaults: the F-keys of the original on Windows; Option+Command+digit on macOS,
/// where F-keys need fn.
fn default_hotkey(action: &str) -> &'static str {
    let mac = cfg!(target_os = "macos");
    match action {
        "capture" => if mac { "Alt+Super+Digit1" } else { "F1" },
        "quick" => if mac { "Alt+Super+Digit2" } else { "Shift+F1" },
        "pin-clipboard" => if mac { "Alt+Super+Digit3" } else { "F3" },
        "toggle-pins" => if mac { "Shift+Alt+Super+Digit3" } else { "Shift+F3" },
        "ocr" => if mac { "Alt+Super+Digit4" } else { "F4" },
        "ocr-copy" => if mac { "Shift+Alt+Super+Digit4" } else { "Shift+F4" },
        _ => "",
    }
}

fn hotkey_for(s: &Settings, action: &str) -> String {
    s.hotkeys.get(action).cloned().unwrap_or_else(|| default_hotkey(action).to_string())
}

fn label(accel: &str) -> String {
    hotkey_text::pretty(accel, cfg!(target_os = "macos"))
}

#[derive(Clone, Serialize)]
struct HotkeyStatus {
    action: String,
    accel: String,
    label: String,
    default_label: String,
    /// false when the keys are taken by another app or used twice.
    ok: bool,
}

/// Registers the hotkeys from the settings, replacing the current ones.
fn apply_hotkeys(app: &AppHandle) -> Vec<HotkeyStatus> {
    let gs = app.global_shortcut();
    let _ = gs.unregister_all();
    let state = app.state::<AppState>();
    let settings = state.settings();
    let mut registered: Vec<(Shortcut, String)> = Vec::new();
    let mut out = Vec::new();
    for &action in ACTIONS {
        let accel = hotkey_for(&settings, action);
        let ok = accel.is_empty()
            || match accel.parse::<Shortcut>() {
                Ok(sc) if !registered.iter().any(|(r, _)| *r == sc) => {
                    let done = gs.register(sc).is_ok();
                    if done {
                        registered.push((sc, action.to_string()));
                    }
                    done
                }
                _ => false,
            };
        out.push(HotkeyStatus { action: action.into(), label: label(&accel), default_label: label(default_hotkey(action)), accel, ok });
    }
    *state.registered.lock().unwrap() = registered;
    for st in &out {
        if let Some((item, title)) = state.menu_items.lock().unwrap().get(&st.action) {
            let text = if st.label.is_empty() { title.clone() } else { format!("{title}\t{}", st.label) };
            let _ = item.set_text(text);
        }
    }
    out
}

// MARK: commands (overlay)

fn now_ms() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

/// Appends a line to viewshot.log in the app log folder (kept under 1 MB).
fn log_line(app: &AppHandle, msg: &str) {
    if let Ok(dir) = app.path().app_log_dir() {
        let _ = std::fs::create_dir_all(&dir);
        let file = dir.join("viewshot.log");
        if std::fs::metadata(&file).map(|m| m.len() > 1_000_000).unwrap_or(false) {
            let _ = std::fs::rename(&file, dir.join("viewshot.old.log"));
        }
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&file) {
            use std::io::Write;
            let _ = writeln!(f, "{} v{} {}", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"), app.package_info().version, msg);
        }
    }
}

/// Esc while capturing is taken system-wide, so the capture can always be left,
/// even when the overlay page has stopped responding.
fn escape_key() -> Shortcut {
    Shortcut::new(None, Code::Escape)
}

fn handle_escape(app: &AppHandle) {
    let state = app.state::<AppState>();
    if !state.overlay_live.load(Ordering::SeqCst) {
        return;
    }
    if now_ms() - state.last_ping.load(Ordering::SeqCst) < 2500 {
        // The page is alive: let it handle Esc (cancel a note, or close).
        let _ = app.emit_to("overlay", "overlay-escape", ());
    } else {
        force_close_overlay(app, "Esc while the overlay was not responding");
    }
}

/// Hides a stuck overlay and reloads its page (a crashed renderer is recreated).
fn force_close_overlay(app: &AppHandle, why: &str) {
    let state = app.state::<AppState>();
    if !state.overlay_live.swap(false, Ordering::SeqCst) {
        return;
    }
    log_line(app, &format!("overlay force-closed: {why}"));
    if let Ok(mut f) = state.frame.try_lock() {
        *f = None;
    }
    state.capturing.store(false, Ordering::SeqCst);
    state.watch_until.store(now_ms() + 60_000, Ordering::SeqCst);
    // Window work is queued to the main thread, so the watchdog never waits on it
    // (unregistering a hotkey from another thread blocks until the main thread
    // answers). No toast: opening a new web view while the web view engine was
    // stuck left a blank white box and hung the whole app.
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || {
        let _ = app2.global_shortcut().unregister(escape_key());
        if let Some(w) = overlay(&app2) {
            let _ = w.hide();
            let _ = w.reload();
        }
    });
}

/// True when the main thread runs a task within `wait`.
fn main_thread_alive(app: &AppHandle, wait: std::time::Duration) -> bool {
    let (tx, rx) = std::sync::mpsc::channel();
    if app.run_on_main_thread(move || { let _ = tx.send(()); }).is_err() {
        return false;
    }
    rx.recv_timeout(wait).is_ok()
}

/// Starts a fresh copy of the app and ends this one at once. Used when the main
/// thread is stuck: nothing else can bring the windows back.
fn relaunch(app: &AppHandle, why: &str) -> ! {
    log_line(app, &format!("app restarted: {why}"));
    if let Ok(exe) = std::env::current_exe() {
        let _ = std::process::Command::new(exe).arg(format!("{RELAUNCHED}{}", std::process::id())).spawn();
    }
    platform::kill_self()
}

const RELAUNCHED: &str = "--relaunched=";

fn overlay_started(app: &AppHandle) {
    let state = app.state::<AppState>();
    state.last_ping.store(now_ms(), Ordering::SeqCst);
    state.overlay_live.store(true, Ordering::SeqCst);
    let _ = app.global_shortcut().register(escape_key());
}

fn overlay_stopped(app: &AppHandle) {
    let state = app.state::<AppState>();
    state.overlay_live.store(false, Ordering::SeqCst);
    let _ = app.global_shortcut().unregister(escape_key());
}

#[tauri::command]
fn overlay_ready(app: AppHandle) {
    if let Some(w) = overlay(&app) {
        let _ = w.show();
        platform::raise_overlay(&w);
        let _ = w.set_focus();
    }
    overlay_started(&app);
}

#[tauri::command]
fn overlay_close(app: AppHandle, state: tauri::State<'_, AppState>) {
    overlay_stopped(&app);
    if let Some(w) = overlay(&app) {
        let _ = w.hide();
    }
    *state.frame.lock().unwrap() = None;
    state.capturing.store(false, Ordering::SeqCst);
}

#[tauri::command]
fn overlay_hide(app: AppHandle) {
    overlay_stopped(&app);
    if let Some(w) = overlay(&app) {
        let _ = w.hide();
    }
}

/// Heartbeat from the overlay page while a capture is on screen.
#[tauri::command]
fn overlay_ping(state: tauri::State<'_, AppState>) {
    state.last_ping.store(now_ms(), Ordering::SeqCst);
}

/// Errors from the web pages, kept in viewshot.log for diagnosis.
#[tauri::command]
fn log_error(app: AppHandle, message: String) {
    log_line(&app, &format!("ui error: {}", message.chars().take(2000).collect::<String>()));
}

/// Steps of a capture from the overlay page, kept in viewshot.log so the next
/// problem shows where it stopped.
#[tauri::command]
async fn log_event(app: AppHandle, message: String) {
    log_line(&app, &format!("overlay: {}", message.chars().take(300).collect::<String>()));
}

/// The overlay lost its canvas (graphics driver reset): close it cleanly.
#[tauri::command]
fn overlay_crashed(app: AppHandle, reason: String) {
    force_close_overlay(&app, &reason);
}

#[tauri::command]
fn open_logs(app: AppHandle) -> Result<(), String> {
    let dir = app.path().app_log_dir().map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    app.opener().open_path(dir.to_string_lossy().to_string(), None::<&str>).map_err(|e| e.to_string())
}

#[tauri::command]
async fn copy_image(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let png = raw_body(&request)?;
    let t0 = std::time::Instant::now();
    if let Err(e) = copy_png_to_clipboard(&app, &png) {
        log_line(&app, &format!("copy failed after {} ms: {e}", t0.elapsed().as_millis()));
        // Keep the shot: save it to the folder so nothing is lost.
        return Err(match save_to_folder(&app, &png) {
            Ok(p) => format!("{} {}", t("Không chép được vào clipboard. Đã lưu ảnh:", "Could not copy to the clipboard. Saved as:"), p.file_name().unwrap_or_default().to_string_lossy()),
            Err(_) => format!("{}: {e}", t("Không chép được vào clipboard", "Could not copy")),
        });
    }
    auto_save(&app, &png);
    log_line(&app, &format!("copy: {} KB in {} ms", png.len() / 1024, t0.elapsed().as_millis()));
    Ok(())
}

#[tauri::command]
async fn save_image(app: AppHandle, request: Request<'_>) -> Result<bool, String> {
    let png = raw_body(&request)?;
    save_with_dialog(&app, &png)
}

/// Pins the image at x, y (logical, relative to the overlay window).
#[tauri::command]
async fn pin_image(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let png = raw_body(&request)?;
    let (x, y, w, h) = (header_f64(&request, "x"), header_f64(&request, "y"), header_f64(&request, "w"), header_f64(&request, "h"));
    let (ox, oy) = match overlay(&app) {
        Some(win) => {
            let s = win.scale_factor().unwrap_or(1.0);
            let p = win.outer_position().unwrap_or_default();
            (p.x as f64 / s, p.y as f64 / s)
        }
        None => (0.0, 0.0),
    };
    auto_save(&app, &png);
    open_pin(&app, png, None, ox + x, oy + y, w, h);
    Ok(())
}

fn run_ocr(app: &AppHandle, png: &[u8]) -> Result<OcrOut, String> {
    let (rgba, w, h) = decode_png(png)?;
    let lang = app.state::<AppState>().settings().ocr_language;
    let boxes = ocr::recognize(png, &rgba, w, h, &lang)?;
    Ok(OcrOut { text: layout::plain_text(&boxes, true), markdown: layout::markdown_table(&boxes) })
}

/// Reads the text and shows it beside x, y (logical screen position).
#[tauri::command]
async fn ocr_image(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let png = raw_body(&request)?;
    let (x, y) = (header_f64(&request, "x"), header_f64(&request, "y"));
    let out = run_ocr(&app, &png)?;
    open_text(&app, out, x, y);
    Ok(())
}

/// Reads the text and copies it straight away.
#[tauri::command]
async fn ocr_copy(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let png = raw_body(&request)?;
    let out = run_ocr(&app, &png)?;
    if out.text.trim().is_empty() {
        toast(&app, t("Không tìm thấy chữ trong vùng chọn.", "No text found in the selection."));
    } else {
        arboard::Clipboard::new().and_then(|mut c| c.set_text(out.text)).map_err(|e| e.to_string())?;
        toast(&app, t("Đã sao chép chữ", "Text copied"));
    }
    Ok(())
}

#[tauri::command]
async fn show_toast(app: AppHandle, message: String) {
    toast(&app, &message);
}

#[tauri::command]
async fn run_action(app: AppHandle, action: String) {
    dispatch(&app, &action);
}

#[tauri::command]
fn copy_text(text: String) -> Result<(), String> {
    arboard::Clipboard::new().and_then(|mut c| c.set_text(text)).map_err(|e| e.to_string())
}

// MARK: commands (pins, text panel)

#[derive(Serialize)]
struct PinInfo {
    text: Option<String>,
}

#[tauri::command]
fn pin_info(id: u32, state: tauri::State<'_, AppState>) -> Option<PinInfo> {
    state.pins.lock().unwrap().get(&id).map(|p| PinInfo { text: p.text.clone() })
}

fn pin_png(app: &AppHandle, id: u32) -> Result<Vec<u8>, String> {
    app.state::<AppState>().pins.lock().unwrap().get(&id).map(|p| p.png.clone()).filter(|p| !p.is_empty()).ok_or_else(|| "no image".into())
}

#[tauri::command]
async fn pin_copy(app: AppHandle, id: u32) -> Result<(), String> {
    copy_png_to_clipboard(&app, &pin_png(&app, id)?)
}

#[tauri::command]
async fn pin_save(app: AppHandle, id: u32) -> Result<bool, String> {
    save_with_dialog(&app, &pin_png(&app, id)?)
}

#[tauri::command]
async fn pin_ocr(app: AppHandle, id: u32, x: f64, y: f64) -> Result<(), String> {
    let out = run_ocr(&app, &pin_png(&app, id)?)?;
    open_text(&app, out, x, y);
    Ok(())
}

#[tauri::command]
fn get_text(id: u32, state: tauri::State<'_, AppState>) -> Option<OcrOut> {
    state.texts.lock().unwrap().get(&id).cloned()
}

// MARK: commands (settings)

#[derive(Serialize)]
struct SettingsView {
    settings: Settings,
    save_dir: String,
    patterns: Vec<(String, String)>,
    platform: &'static str,
    version: String,
}

#[tauri::command]
fn get_settings(app: AppHandle, state: tauri::State<'_, AppState>) -> SettingsView {
    let s = state.settings();
    let now = chrono::Local::now();
    SettingsView {
        save_dir: s.save_dir(&app).to_string_lossy().into_owned(),
        patterns: naming::PATTERNS.iter().map(|p| (p.to_string(), naming::base_name(p, &now))).collect(),
        version: app.package_info().version.to_string(),
        platform: if cfg!(target_os = "macos") { "macos" } else if cfg!(windows) { "windows" } else { "other" },
        settings: s,
    }
}

#[tauri::command]
fn set_settings(app: AppHandle, state: tauri::State<'_, AppState>, settings: Settings) -> Result<(), String> {
    use tauri_plugin_autostart::ManagerExt;
    let old = state.settings();
    // Hotkeys and the update timestamp have their own commands; keep them.
    let mut settings = settings;
    settings.hotkeys = old.hotkeys.clone();
    settings.last_update_check = old.last_update_check;
    if old.autostart != settings.autostart {
        let al = app.autolaunch();
        if settings.autostart { al.enable() } else { al.disable() }.map_err(|e| e.to_string())?;
    }
    settings::save(&app, &settings)?;
    *state.settings.lock().unwrap() = settings;
    Ok(())
}

#[tauri::command]
async fn choose_folder(app: AppHandle) -> Option<String> {
    let state = app.state::<AppState>();
    let start = state.settings().save_dir(&app);
    state.dialog_open.store(true, Ordering::SeqCst);
    let picked = app.dialog().file().set_directory(start).blocking_pick_folder();
    state.dialog_open.store(false, Ordering::SeqCst);
    picked.and_then(|p| p.into_path().ok()).map(|p| p.to_string_lossy().into_owned())
}

// MARK: commands (hotkeys, update, links)

#[tauri::command]
fn get_hotkeys(app: AppHandle) -> Vec<HotkeyStatus> {
    apply_hotkeys(&app)
}

#[tauri::command]
fn set_hotkey(app: AppHandle, state: tauri::State<'_, AppState>, action: String, accel: String) -> Result<Vec<HotkeyStatus>, String> {
    if !ACTIONS.contains(&action.as_str()) {
        return Err("unknown action".into());
    }
    let accel = accel.trim().to_string();
    if !accel.is_empty() && accel.parse::<Shortcut>().is_err() {
        return Err(format!("{}: {accel}", t("Tổ hợp phím không hợp lệ", "Invalid key combination")));
    }
    {
        let mut s = state.settings.lock().unwrap();
        s.hotkeys.insert(action, accel);
        settings::save(&app, &s)?;
    }
    Ok(apply_hotkeys(&app))
}

#[tauri::command]
fn reset_hotkeys(app: AppHandle, state: tauri::State<'_, AppState>) -> Result<Vec<HotkeyStatus>, String> {
    {
        let mut s = state.settings.lock().unwrap();
        s.hotkeys.clear();
        settings::save(&app, &s)?;
    }
    Ok(apply_hotkeys(&app))
}

/// Lets the settings window catch keys that are registered as hotkeys while one is being edited.
#[tauri::command]
fn pause_hotkeys(app: AppHandle, paused: bool) -> Option<Vec<HotkeyStatus>> {
    if paused {
        let _ = app.global_shortcut().unregister_all();
        app.state::<AppState>().registered.lock().unwrap().clear();
        None
    } else {
        Some(apply_hotkeys(&app))
    }
}

const RELEASES_PAGE: &str = "https://github.com/nhcntcom-rgb/viewshot/releases/latest";

#[derive(Serialize)]
struct UpdateInfo {
    current: String,
    latest: Option<String>,
    newer: bool,
    url: String,
    notes: String,
    published: String,
    /// The release carries a package this system can install by itself.
    installable: bool,
}

/// Asks GitHub for the latest release; only reads, nothing is sent.
fn fetch_update(current: &str) -> Result<UpdateInfo, String> {
    let Some(v) = updater::latest_release(current)? else {
        return Ok(UpdateInfo { current: current.into(), latest: None, newer: false, url: RELEASES_PAGE.into(), notes: String::new(), published: String::new(), installable: false });
    };
    let tag = v["tag_name"].as_str().unwrap_or("").to_string();
    let ver = tag.trim_start_matches('v').to_string();
    let names: Vec<&str> = v["assets"].as_array().map(|a| a.iter().filter_map(|x| x["name"].as_str()).collect()).unwrap_or_default();
    let wanted: &[String] = if cfg!(target_os = "macos") {
        &[format!("viewshot_{ver}_macos_universal.app.zip")]
    } else {
        &[format!("viewshot_{ver}_x64-setup.exe"), format!("viewshot_{ver}_portable_x64.exe")]
    };
    Ok(UpdateInfo {
        current: current.into(),
        newer: !tag.is_empty() && version::is_newer(&tag, current),
        installable: (cfg!(windows) || cfg!(target_os = "macos")) && wanted.iter().any(|w| names.contains(&w.as_str())),
        latest: if tag.is_empty() { None } else { Some(ver) },
        url: v["html_url"].as_str().unwrap_or(RELEASES_PAGE).to_string(),
        notes: v["body"].as_str().unwrap_or("").chars().take(2000).collect(),
        published: v["published_at"].as_str().unwrap_or("").chars().take(10).collect(),
    })
}

/// Downloads, verifies, installs the new version and restarts.
#[tauri::command]
async fn install_update(app: AppHandle) -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(move || updater::install(&app)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn check_update(app: AppHandle) -> Result<UpdateInfo, String> {
    let current = app.package_info().version.to_string();
    tauri::async_runtime::spawn_blocking(move || fetch_update(&current)).await.map_err(|e| e.to_string())?
}

/// Once a day, when allowed in Settings: a notice if there is a newer version.
fn auto_update_check(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_secs(20));
        let state = app.state::<AppState>();
        let now = chrono::Local::now().timestamp();
        let s = state.settings();
        if !s.check_updates || now - s.last_update_check < 86_400 {
            return;
        }
        let current = app.package_info().version.to_string();
        if let Ok(info) = fetch_update(&current) {
            {
                let mut st = state.settings.lock().unwrap();
                st.last_update_check = now;
                let _ = settings::save(&app, &st);
            }
            if info.newer {
                let v = info.latest.unwrap_or_default();
                toast(&app, &format!("{} {v}. {}", t("Đã có viewshot", "viewshot"), t("Mở Cài đặt > Cập nhật để cập nhật ngay.", "is available: Settings > Update.")));
            }
        }
    });
}

/// Opens a link from the About and Update tabs in the default browser or app.
#[tauri::command]
fn open_link(app: AppHandle, url: String) -> Result<(), String> {
    let allowed = ["https://", "mailto:", "tel:"];
    if !allowed.iter().any(|p| url.starts_with(p)) {
        return Err("link not allowed".into());
    }
    app.opener().open_url(url, None::<&str>).map_err(|e| e.to_string())
}

// MARK: app

pub fn run() {
    // Started by relaunch(): let the stuck copy finish ending first, or the
    // single-instance check would hand over to it.
    let relaunched = std::env::args().find_map(|a| a.strip_prefix(RELAUNCHED).and_then(|p| p.parse::<u32>().ok()));
    if let Some(pid) = relaunched {
        platform::wait_for_exit(pid, 10_000);
    }
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| open_settings(app, None)))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, None))
        .manage(AppState::default())
        // Serves the frozen screen as raw RGBA, and pinned images as PNG.
        .register_uri_scheme_protocol("shot", |ctx, request| {
            let app = ctx.app_handle();
            let path = request.uri().path().trim_start_matches('/').to_string();
            let state = app.state::<AppState>();
            let (body, kind): (Vec<u8>, &str) = if path == "frame" {
                (state.frame.lock().unwrap().as_ref().map(|f| f.rgba.clone()).unwrap_or_default(), "application/octet-stream")
            } else if let Some(id) = path.strip_prefix("pin/").and_then(|s| s.parse::<u32>().ok()) {
                (state.pins.lock().unwrap().get(&id).map(|p| p.png.clone()).unwrap_or_default(), "image/png")
            } else {
                (Vec::new(), "text/plain")
            };
            tauri::http::Response::builder()
                .status(if body.is_empty() { 404 } else { 200 })
                .header("Content-Type", kind)
                .header("Access-Control-Allow-Origin", "*")
                .header("Cache-Control", "no-store")
                .body(body)
                .unwrap()
        })
        .setup(move |app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            updater::cleanup();

            let handle = app.handle().clone();
            *app.state::<AppState>().settings.lock().unwrap() = settings::load(&handle);
            create_overlay(&handle)?;

            let item = |id: &str, label: String| MenuItem::with_id(app, id, label, true, None::<&str>);
            let keyed: Vec<(&str, &str)> = vec![
                ("capture", t("Chụp màn hình", "Capture")),
                ("quick", t("Chụp nhanh vào tệp", "Quick capture to file")),
                ("ocr", t("Chụp và đọc chữ", "Capture and read text")),
                ("ocr-copy", t("Chụp và sao chép chữ", "Capture and copy text")),
                ("pin-clipboard", t("Ghim ảnh/chữ đã sao chép", "Pin copied image or text")),
                ("toggle-pins", t("Ẩn / hiện mọi ghim", "Hide / show all pins")),
            ];
            let mut items = HashMap::new();
            for (id, title) in &keyed {
                items.insert(id.to_string(), (item(id, title.to_string())?, title.to_string()));
            }
            let get = |id: &str| items[id].0.clone();
            let menu = Menu::with_items(
                app,
                &[
                    &get("capture"),
                    &get("quick"),
                    &get("ocr"),
                    &get("ocr-copy"),
                    &PredefinedMenuItem::separator(app)?,
                    &get("pin-clipboard"),
                    &get("toggle-pins"),
                    &item("close-pins", t("Đóng mọi ghim", "Close all pins").into())?,
                    &PredefinedMenuItem::separator(app)?,
                    &item("update", t("Kiểm tra cập nhật…", "Check for updates…").into())?,
                    &item("settings", t("Cài đặt…", "Settings…").into())?,
                    &item("quit", t("Thoát viewshot", "Quit viewshot").into())?,
                ],
            )?;
            let mut tray = TrayIconBuilder::with_id("main")
                .tooltip("viewshot")
                .menu(&menu)
                .show_menu_on_left_click(true)
                .on_menu_event(|app, event| dispatch(app, event.id().as_ref()));
            if let Some(icon) = app.default_window_icon() {
                tray = tray.icon(icon.clone());
            }
            tray.build(app)?;
            *app.state::<AppState>().menu_items.lock().unwrap() = items;

            app.handle().plugin(
                tauri_plugin_global_shortcut::Builder::new()
                    .with_handler(|app, shortcut, event| {
                        if event.state() == ShortcutState::Pressed {
                            if *shortcut == escape_key() {
                                handle_escape(app);
                                return;
                            }
                            let action = app.state::<AppState>().registered.lock().unwrap().iter().find(|(s, _)| s == shortcut).map(|(_, a)| a.clone());
                            if let Some(action) = action {
                                dispatch(app, &action);
                            }
                        }
                    })
                    .build(),
            )?;
            let failed: Vec<String> = apply_hotkeys(&handle).into_iter().filter(|h| !h.ok).map(|h| h.label).collect();
            auto_update_check(&handle);
            // Watchdog: an overlay that stops sending heartbeats is closed, so a
            // stuck renderer can never keep the screen covered.
            // While capturing (and for a minute after a forced close) the main
            // thread is watched too: if it stays stuck for 10 s the app restarts
            // itself instead of leaving the hotkeys dead.
            let wd = handle.clone();
            std::thread::spawn(move || {
                let mut stuck_since: Option<std::time::Instant> = None;
                loop {
                    std::thread::sleep(std::time::Duration::from_millis(1000));
                    let st = wd.state::<AppState>();
                    let watch = (st.capturing.load(Ordering::SeqCst) || now_ms() < st.watch_until.load(Ordering::SeqCst))
                        && !st.dialog_open.load(Ordering::SeqCst);
                    if !watch || main_thread_alive(&wd, std::time::Duration::from_secs(2)) {
                        stuck_since = None;
                    } else if stuck_since.get_or_insert_with(std::time::Instant::now).elapsed() >= std::time::Duration::from_secs(10) {
                        relaunch(&wd, "main thread not responding for 10 s");
                    }
                    if st.overlay_live.load(Ordering::SeqCst) && now_ms() - st.last_ping.load(Ordering::SeqCst) > 6000 {
                        force_close_overlay(&wd, "no heartbeat for 6 s");
                    }
                }
            });
            if relaunched.is_some() {
                toast(&handle, t("viewshot vừa bị treo nên đã tự khởi động lại. Chụp tiếp được ngay.", "viewshot stopped responding and restarted itself. You can capture again."));
            }
            if !failed.is_empty() {
                toast(&handle, &format!("{}{}", t("Phím tắt đã bị app khác dùng: ", "Hotkeys taken by another app: "), failed.join(", ")));
            }
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::Destroyed = event {
                let state = window.state::<AppState>();
                let label = window.label();
                if let Some(id) = label.strip_prefix("pin-").and_then(|s| s.parse().ok()) {
                    state.pins.lock().unwrap().remove(&id);
                } else if let Some(id) = label.strip_prefix("text-").and_then(|s| s.parse().ok()) {
                    state.texts.lock().unwrap().remove(&id);
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            overlay_ready, overlay_close, overlay_hide, overlay_ping, overlay_crashed, log_error, log_event, open_logs, copy_image, save_image, pin_image, ocr_image, ocr_copy, copy_text, show_toast, run_action,
            pin_info, pin_copy, pin_save, pin_ocr, get_text, get_settings, set_settings, choose_folder,
            get_hotkeys, set_hotkey, reset_hotkeys, pause_hotkeys, check_update, install_update, open_link
        ])
        .build(tauri::generate_context!())
        .expect("error while building viewshot");

    app.run(|_app, event| {
        // Keep running in the tray when the last visible window closes.
        if let RunEvent::ExitRequested { api, code, .. } = event {
            if code.is_none() {
                api.prevent_exit();
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::dib_v5;

    #[test]
    fn dib_v5_header_and_bottom_up_bgra() {
        // 1 x 2 image: top pixel red, bottom pixel blue.
        let rgba = [255, 0, 0, 255, 0, 0, 255, 128];
        let d = dib_v5(&rgba, 1, 2);
        assert_eq!(d.len(), 124 + 8);
        assert_eq!(u32::from_le_bytes(d[0..4].try_into().unwrap()), 124);
        assert_eq!(i32::from_le_bytes(d[8..12].try_into().unwrap()), 2);
        assert_eq!(u32::from_le_bytes(d[16..20].try_into().unwrap()), 3);
        assert_eq!(u32::from_le_bytes(d[56..60].try_into().unwrap()), 0x7352_4742);
        assert_eq!(u32::from_le_bytes(d[108..112].try_into().unwrap()), 4);
        // Bottom row first, BGRA.
        assert_eq!(&d[124..128], &[255, 0, 0, 128]);
        assert_eq!(&d[128..132], &[0, 0, 255, 255]);
    }
}
