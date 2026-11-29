//! On-device text recognition: Windows.Media.Ocr on Windows, Apple Vision on macOS.

use crate::layout::TextBox;

#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

/// `png` is the image file, `rgba` its decoded pixels.
#[allow(unused_variables)]
pub fn recognize(png: &[u8], rgba: &[u8], width: u32, height: u32, language: &str) -> Result<Vec<TextBox>, String> {
    #[cfg(target_os = "macos")]
    return macos::recognize(png, language);
    #[cfg(windows)]
    return windows::recognize(rgba, width, height, language);
    #[cfg(not(any(windows, target_os = "macos")))]
    Err("text recognition is not available on this system".into())
}
