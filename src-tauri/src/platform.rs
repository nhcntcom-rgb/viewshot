//! Small OS specific helpers.

#[cfg(target_os = "macos")]
mod mac {
    use objc2::runtime::AnyObject;
    use objc2::msg_send;
    use std::ffi::c_void;

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct CGPoint {
        x: f64,
        y: f64,
    }

    #[link(name = "CoreGraphics", kind = "framework")]
    extern "C" {
        fn CGEventCreate(source: *const c_void) -> *mut c_void;
        fn CGEventGetLocation(event: *mut c_void) -> CGPoint;
        fn CGPreflightScreenCaptureAccess() -> bool;
        fn CGRequestScreenCaptureAccess() -> bool;
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        fn CFRelease(cf: *const c_void);
    }

    /// Global position in points, top-left origin (same space as xcap on macOS).
    pub fn cursor_position() -> (i32, i32) {
        unsafe {
            let e = CGEventCreate(std::ptr::null());
            if e.is_null() {
                return (0, 0);
            }
            let p = CGEventGetLocation(e);
            CFRelease(e);
            (p.x as i32, p.y as i32)
        }
    }

    pub fn has_screen_permission() -> bool {
        unsafe { CGPreflightScreenCaptureAccess() }
    }

    pub fn request_screen_permission() {
        unsafe {
            CGRequestScreenCaptureAccess();
        }
    }

    /// Puts the overlay above the menu bar and the Dock, on every Space.
    pub fn raise_overlay(window: &tauri::WebviewWindow) {
        if let Ok(ptr) = window.ns_window() {
            let w = ptr as *mut AnyObject;
            if w.is_null() {
                return;
            }
            unsafe {
                let w = &*w;
                let _: () = msg_send![w, setLevel: 1000isize]; // NSScreenSaverWindowLevel
                // canJoinAllSpaces | stationary | fullScreenAuxiliary
                let _: () = msg_send![w, setCollectionBehavior: (1usize << 0) | (1usize << 4) | (1usize << 8)];
            }
        }
    }
}

#[cfg(target_os = "macos")]
pub use mac::*;

#[cfg(windows)]
pub fn cursor_position() -> (i32, i32) {
    use windows::Win32::Foundation::POINT;
    use windows::Win32::UI::WindowsAndMessaging::GetCursorPos;
    let mut p = POINT::default();
    unsafe {
        if GetCursorPos(&mut p).is_err() {
            return (0, 0);
        }
    }
    (p.x, p.y)
}

#[cfg(not(any(windows, target_os = "macos")))]
pub fn cursor_position() -> (i32, i32) {
    (0, 0)
}

#[cfg(not(target_os = "macos"))]
pub fn has_screen_permission() -> bool {
    true
}

#[cfg(not(target_os = "macos"))]
pub fn request_screen_permission() {}

#[cfg(not(target_os = "macos"))]
pub fn raise_overlay(_window: &tauri::WebviewWindow) {}

/// Ends this process at once. Normal exit can wait on the stuck thread.
#[cfg(windows)]
pub fn kill_self() -> ! {
    use windows::Win32::System::Threading::{GetCurrentProcess, TerminateProcess};
    unsafe {
        let _ = TerminateProcess(GetCurrentProcess(), 3);
    }
    std::process::exit(3)
}

#[cfg(not(windows))]
pub fn kill_self() -> ! {
    std::process::exit(3)
}

/// Waits up to `ms` for the process `pid` to end.
#[cfg(windows)]
pub fn wait_for_exit(pid: u32, ms: u32) {
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::System::Threading::{OpenProcess, WaitForSingleObject, PROCESS_SYNCHRONIZE};
    unsafe {
        if let Ok(h) = OpenProcess(PROCESS_SYNCHRONIZE, false, pid) {
            WaitForSingleObject(h, ms);
            let _ = CloseHandle(h);
        }
    }
}

#[cfg(not(windows))]
pub fn wait_for_exit(pid: u32, ms: u32) {
    let alive = || std::process::Command::new("kill").args(["-0", &pid.to_string()]).output().map(|o| o.status.success()).unwrap_or(false);
    let end = std::time::Instant::now() + std::time::Duration::from_millis(ms as u64);
    while alive() && std::time::Instant::now() < end {
        std::thread::sleep(std::time::Duration::from_millis(100));
    }
}
