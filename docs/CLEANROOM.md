# Clean-room notes

SnipLite for macOS is an independent implementation. It shares no code with
[sniplite](https://github.com/MrTangLuyao/sniplite) (Windows, C and x86-64 assembly, MIT).

## What was used as the specification

Only public, user-facing behaviour described in sniplite's README (revision `d25ccaf`, 1.5.1):

- the feature list (capture, pins, drawing tools, mosaic, spotlight, magnifier, text recognition, long screenshots),
- the default shortcut table (F1, Shift+F1, F3, Shift+F3, F4, Shift+F4, Enter, save, pin, middle click, OCR, arrows/WASD, wheel, double-click),
- the FAQ answers on where files are saved, file name patterns and "also save each capture".

## What was not used

- No source file under `src/` (C, assembly, `.inc`) was read or translated.
- No resource, icon, image, string table or translation was copied.

## How it maps to macOS

| Behaviour | macOS implementation |
| --- | --- |
| Freeze the screen | ScreenCaptureKit `SCScreenshotManager` (macOS 14+) |
| Window under the mouse | `CGWindowListCopyWindowInfo` frames |
| Global hotkeys | Carbon `RegisterEventHotKey` (no Accessibility permission) |
| Text recognition | Apple Vision `VNRecognizeTextRequest`, on device; no ONNX/PaddleOCR module |
| Pins | borderless non-activating `NSPanel` |
| Settings | `UserDefaults`, SwiftUI form |
| Open at login | `SMAppService.mainApp` |

The upstream MIT license does not apply to this code base because nothing was copied; it is credited here as the inspiration.
