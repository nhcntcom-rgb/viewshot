mod capture;
mod layout;
mod naming;
mod ocr;
mod platform;
mod settings;

use serde::Serialize;
use std::borrow::Cow;
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Mutex, OnceLock};
use tauri::ipc::{InvokeBody, Request};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, RunEvent, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};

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
    settings: Mutex<Settings>,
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

fn copy_png_to_clipboard(png_data: &[u8]) -> Result<(), String> {
    let (rgba, w, h) = decode_png(png_data)?;
    let mut cb = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    cb.set_image(arboard::ImageData { width: w as usize, height: h as usize, bytes: Cow::Owned(rgba) }).map_err(|e| e.to_string())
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
    let picked = app
        .dialog()
        .file()
        .set_directory(s.dialog_dir(app))
        .set_file_name(name)
        .add_filter("PNG", &["png"])
        .add_filter("JPEG", &["jpg", "jpeg"])
        .blocking_save_file();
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

/// Shows a short notice near the bottom right corner.
fn toast(app: &AppHandle, message: &str) {
    let app2 = app.clone();
    let message = message.to_string();
    let _ = app.run_on_main_thread(move || {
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
    let _ = app.run_on_main_thread(move || {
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
    let _ = app.run_on_main_thread(move || {
        let _ = WebviewWindowBuilder::new(&app2, format!("text-{id}"), WebviewUrl::App(format!("text.html?id={id}").into()))
            .title(t("viewshot - Chữ trong ảnh", "viewshot - Text"))
            .always_on_top(true)
            .position(x, y)
            .inner_size(440.0, 340.0)
            .build();
    });
}

fn open_settings(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("settings") {
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    let _ = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("settings.html".into()))
        .title(t("viewshot - Cài đặt", "viewshot - Settings"))
        .inner_size(580.0, 680.0)
        .resizable(true)
        .center()
        .build()
        .map(|w| w.set_focus());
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
    std::thread::spawn(move || match capture::grab(true) {
        Ok(frame) => {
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
        "settings" => open_settings(app),
        "quit" => app.exit(0),
        _ => {}
    }
}

// MARK: shortcuts

struct Hotkey {
    shortcut: Shortcut,
    action: &'static str,
    label: &'static str,
}

fn hotkeys() -> &'static [Hotkey] {
    static LIST: OnceLock<Vec<Hotkey>> = OnceLock::new();
    LIST.get_or_init(|| {
        // Option+Command on macOS, Ctrl+Alt on Windows: work on keyboards where F-keys need fn.
        let alt = if cfg!(target_os = "macos") { Modifiers::ALT | Modifiers::SUPER } else { Modifiers::ALT | Modifiers::CONTROL };
        let (a1, a2, a3, a4, a3s, a4s) = if cfg!(target_os = "macos") {
            ("⌥⌘1", "⌥⌘2", "⌥⌘3", "⌥⌘4", "⇧⌥⌘3", "⇧⌥⌘4")
        } else {
            ("Ctrl+Alt+1", "Ctrl+Alt+2", "Ctrl+Alt+3", "Ctrl+Alt+4", "Ctrl+Alt+Shift+3", "Ctrl+Alt+Shift+4")
        };
        let k = |m: Option<Modifiers>, c: Code, action, label| Hotkey { shortcut: Shortcut::new(m, c), action, label };
        vec![
            k(None, Code::F1, "capture", "F1"),
            k(Some(alt), Code::Digit1, "capture", a1),
            k(Some(Modifiers::SHIFT), Code::F1, "quick", "Shift+F1"),
            k(Some(alt), Code::Digit2, "quick", a2),
            k(None, Code::F3, "pin-clipboard", "F3"),
            k(Some(alt), Code::Digit3, "pin-clipboard", a3),
            k(Some(Modifiers::SHIFT), Code::F3, "toggle-pins", "Shift+F3"),
            k(Some(alt | Modifiers::SHIFT), Code::Digit3, "toggle-pins", a3s),
            k(None, Code::F4, "ocr", "F4"),
            k(Some(alt), Code::Digit4, "ocr", a4),
            k(Some(Modifiers::SHIFT), Code::F4, "ocr-copy", "Shift+F4"),
            k(Some(alt | Modifiers::SHIFT), Code::Digit4, "ocr-copy", a4s),
        ]
    })
}

fn labels_for(action: &str) -> String {
    hotkeys().iter().filter(|h| h.action == action).map(|h| h.label).collect::<Vec<_>>().join(" / ")
}

// MARK: commands (overlay)

#[tauri::command]
fn overlay_ready(app: AppHandle) {
    if let Some(w) = overlay(&app) {
        let _ = w.show();
        platform::raise_overlay(&w);
        let _ = w.set_focus();
    }
}

#[tauri::command]
fn overlay_close(app: AppHandle, state: tauri::State<'_, AppState>) {
    if let Some(w) = overlay(&app) {
        let _ = w.hide();
    }
    *state.frame.lock().unwrap() = None;
    state.capturing.store(false, Ordering::SeqCst);
}

#[tauri::command]
fn overlay_hide(app: AppHandle) {
    if let Some(w) = overlay(&app) {
        let _ = w.hide();
    }
}

#[tauri::command]
async fn copy_image(app: AppHandle, request: Request<'_>) -> Result<(), String> {
    let png = raw_body(&request)?;
    copy_png_to_clipboard(&png)?;
    auto_save(&app, &png);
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
fn show_toast(app: AppHandle, message: String) {
    toast(&app, &message);
}

#[tauri::command]
fn run_action(app: AppHandle, action: String) {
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
    copy_png_to_clipboard(&pin_png(&app, id)?)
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
    shortcuts: Vec<(String, String)>,
    platform: &'static str,
}

#[tauri::command]
fn get_settings(app: AppHandle, state: tauri::State<'_, AppState>) -> SettingsView {
    let s = state.settings();
    let now = chrono::Local::now();
    SettingsView {
        save_dir: s.save_dir(&app).to_string_lossy().into_owned(),
        patterns: naming::PATTERNS.iter().map(|p| (p.to_string(), naming::base_name(p, &now))).collect(),
        shortcuts: ["capture", "quick", "pin-clipboard", "toggle-pins", "ocr", "ocr-copy"].iter().map(|a| (a.to_string(), labels_for(a))).collect(),
        platform: if cfg!(target_os = "macos") { "macos" } else if cfg!(windows) { "windows" } else { "other" },
        settings: s,
    }
}

#[tauri::command]
fn set_settings(app: AppHandle, state: tauri::State<'_, AppState>, settings: Settings) -> Result<(), String> {
    use tauri_plugin_autostart::ManagerExt;
    let old = state.settings();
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
    let start = app.state::<AppState>().settings().save_dir(&app);
    app.dialog().file().set_directory(start).blocking_pick_folder().and_then(|p| p.into_path().ok()).map(|p| p.to_string_lossy().into_owned())
}

// MARK: app

pub fn run() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| open_settings(app)))
        .plugin(tauri_plugin_dialog::init())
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
        .setup(|app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);

            let handle = app.handle().clone();
            *app.state::<AppState>().settings.lock().unwrap() = settings::load(&handle);
            create_overlay(&handle)?;

            let item = |id: &str, label: String| MenuItem::with_id(app, id, label, true, None::<&str>);
            let with_keys = |title: &str, action: &str| format!("{title}\t{}", labels_for(action));
            let menu = Menu::with_items(
                app,
                &[
                    &item("capture", with_keys(t("Chụp màn hình", "Capture"), "capture"))?,
                    &item("quick", with_keys(t("Chụp nhanh vào tệp", "Quick capture to file"), "quick"))?,
                    &item("ocr", with_keys(t("Chụp và đọc chữ", "Capture and read text"), "ocr"))?,
                    &item("ocr-copy", with_keys(t("Chụp và sao chép chữ", "Capture and copy text"), "ocr-copy"))?,
                    &PredefinedMenuItem::separator(app)?,
                    &item("pin-clipboard", with_keys(t("Ghim ảnh/chữ đã sao chép", "Pin copied image or text"), "pin-clipboard"))?,
                    &item("toggle-pins", with_keys(t("Ẩn / hiện mọi ghim", "Hide / show all pins"), "toggle-pins"))?,
                    &item("close-pins", t("Đóng mọi ghim", "Close all pins").into())?,
                    &PredefinedMenuItem::separator(app)?,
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

            app.handle().plugin(
                tauri_plugin_global_shortcut::Builder::new()
                    .with_handler(|app, shortcut, event| {
                        if event.state() == ShortcutState::Pressed {
                            if let Some(h) = hotkeys().iter().find(|h| &h.shortcut == shortcut) {
                                dispatch(app, h.action);
                            }
                        }
                    })
                    .build(),
            )?;
            let failed: Vec<&str> = hotkeys().iter().filter(|h| app.global_shortcut().register(h.shortcut).is_err()).map(|h| h.label).collect();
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
            overlay_ready, overlay_close, overlay_hide, copy_image, save_image, pin_image, ocr_image, ocr_copy, copy_text, show_toast, run_action,
            pin_info, pin_copy, pin_save, pin_ocr, get_text, get_settings, set_settings, choose_folder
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
