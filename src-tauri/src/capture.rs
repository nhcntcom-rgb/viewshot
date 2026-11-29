//! Freezes the monitor under the cursor and lists window frames for window detection.

use serde::Serialize;
use xcap::{Monitor, Window};

/// Rect in logical units, relative to the captured monitor's top-left corner.
#[derive(Clone, Debug, Serialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

/// Where the overlay window goes, in the OS's own window coordinates:
/// physical pixels on Windows, points on macOS.
#[derive(Clone, Copy, Debug, Default)]
pub struct Placement {
    pub x: i32,
    pub y: i32,
    pub w: u32,
    pub h: u32,
}

pub struct Frame {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub windows: Vec<Rect>,
    pub placement: Placement,
}

fn err(e: impl std::fmt::Display) -> String {
    e.to_string()
}

fn monitor_under_cursor() -> Result<Monitor, String> {
    let (x, y) = crate::platform::cursor_position();
    if let Ok(m) = Monitor::from_point(x, y) {
        return Ok(m);
    }
    let all = Monitor::all().map_err(err)?;
    all.iter()
        .find(|m| m.is_primary().unwrap_or(false))
        .cloned()
        .or_else(|| all.into_iter().next())
        .ok_or_else(|| "no monitor".to_string())
}

/// Logical units per native window unit: Windows works in physical pixels, macOS in points.
fn native_to_logical(scale: f64) -> f64 {
    if cfg!(target_os = "macos") { 1.0 } else { 1.0 / scale }
}

pub fn grab(with_windows: bool) -> Result<Frame, String> {
    let m = monitor_under_cursor()?;
    let placement = Placement {
        x: m.x().map_err(err)?,
        y: m.y().map_err(err)?,
        w: m.width().map_err(err)?,
        h: m.height().map_err(err)?,
    };
    let scale = m.scale_factor().map_err(err)? as f64;
    let windows = if with_windows { list_windows(&placement, native_to_logical(scale)) } else { Vec::new() };
    let img = m.capture_image().map_err(err)?;
    let (width, height) = (img.width(), img.height());
    Ok(Frame { rgba: img.into_raw(), width, height, windows, placement })
}

/// Visible top-level windows of other apps, front to back, clipped to the monitor.
fn list_windows(p: &Placement, k: f64) -> Vec<Rect> {
    let me = std::process::id();
    let skip_apps = ["Window Server", "Dock", "Control Center", "SystemUIServer", "Notification Center"];
    let Ok(all) = Window::all() else { return Vec::new() };
    all.iter()
        .filter_map(|w| {
            if w.pid().ok()? == me || w.is_minimized().unwrap_or(false) {
                return None;
            }
            if let Ok(name) = w.app_name() {
                if skip_apps.contains(&name.as_str()) {
                    return None;
                }
            }
            let (x, y) = (w.x().ok()?, w.y().ok()?);
            let (ww, wh) = (w.width().ok()? as i32, w.height().ok()? as i32);
            // Clip to the monitor.
            let x0 = x.max(p.x);
            let y0 = y.max(p.y);
            let x1 = (x + ww).min(p.x + p.w as i32);
            let y1 = (y + wh).min(p.y + p.h as i32);
            if x1 - x0 < 24 || y1 - y0 < 24 {
                return None;
            }
            Some(Rect {
                x: (x0 - p.x) as f64 * k,
                y: (y0 - p.y) as f64 * k,
                w: (x1 - x0) as f64 * k,
                h: (y1 - y0) as f64 * k,
            })
        })
        .collect()
}
