# Clean-room notes

viewshot is an independent implementation (Windows and macOS, Tauri 2: Rust + HTML canvas). It shares no code with
[sniplite](https://github.com/MrTangLuyao/sniplite) (Windows, C and x86-64 assembly, MIT).

## What was used as the specification

Only public, user-facing behaviour described in sniplite's README (revision `d25ccaf`, 1.5.1):

- the feature list (capture, pins, drawing tools, mosaic, spotlight, magnifier, text recognition, long screenshots),
- the default shortcut table (F1, Shift+F1, F3, Shift+F3, F4, Shift+F4, Enter, save, pin, middle click, OCR, arrows/WASD, wheel, double-click),
- the FAQ answers on where files are saved, file name patterns and "also save each capture".

## What was not used

- No source file under `src/` (C, assembly, `.inc`) was read or translated.
- No resource, icon, image, string table or translation was copied.

## How it maps to each system

| Behaviour | Implementation |
| --- | --- |
| Freeze the screen under the cursor | `xcap` crate (Windows Graphics Capture / GDI, macOS CoreGraphics / ScreenCaptureKit) |
| Window under the mouse | `xcap` window list, clipped to the monitor |
| Global hotkeys | `tauri-plugin-global-shortcut` |
| Overlay, drawing tools, magnifier | one reusable borderless always-on-top webview, HTML canvas |
| Text recognition | Windows.Media.Ocr (`windows` crate) / Apple Vision (`objc2`), on device; no ONNX or PaddleOCR module |
| Pins | borderless always-on-top webview windows |
| Settings | one JSON file in the app config folder |

History: v0.1 was a macOS-only Swift app (tag `swift-v0.1`, branch `archive/swift-macos`), also clean-room.

The upstream MIT license does not apply to this code base because nothing was copied; sniplite is credited as the inspiration.
