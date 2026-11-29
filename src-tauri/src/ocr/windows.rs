use crate::layout::TextBox;
use windows::core::HSTRING;
use windows::Globalization::Language;
use windows::Graphics::Imaging::{BitmapAlphaMode, BitmapPixelFormat, SoftwareBitmap};
use windows::Media::Ocr::OcrEngine;
use windows::Security::Cryptography::CryptographicBuffer;

fn err(e: windows::core::Error) -> String {
    e.message().to_string()
}

fn engine(language: &str) -> Result<OcrEngine, String> {
    let by_tag = |tag: &str| -> windows::core::Result<OcrEngine> {
        OcrEngine::TryCreateFromLanguage(&Language::CreateLanguage(&HSTRING::from(tag))?)
    };
    let first = if language == "auto" { OcrEngine::TryCreateFromUserProfileLanguages() } else { by_tag(language) };
    first.or_else(|_| OcrEngine::TryCreateFromUserProfileLanguages()).or_else(|_| by_tag("en-US")).map_err(|_| {
        "No OCR language is installed. Add one in Settings > Time & language > Language (with Optical character recognition).".to_string()
    })
}

pub fn recognize(rgba: &[u8], width: u32, height: u32, language: &str) -> Result<Vec<TextBox>, String> {
    let max = OcrEngine::MaxImageDimension().map_err(err)?;
    if width > max || height > max {
        return Err(format!("The selection is larger than {max} pixels, the OCR limit of Windows."));
    }
    let mut bgra = rgba.to_vec();
    for px in bgra.chunks_exact_mut(4) {
        px.swap(0, 2);
    }
    let buffer = CryptographicBuffer::CreateFromByteArray(&bgra).map_err(err)?;
    let bitmap = SoftwareBitmap::CreateCopyWithAlphaFromBuffer(&buffer, BitmapPixelFormat::Bgra8, width as i32, height as i32, BitmapAlphaMode::Premultiplied)
        .map_err(err)?;
    let result = engine(language)?.RecognizeAsync(&bitmap).map_err(err)?.get().map_err(err)?;
    let lines = result.Lines().map_err(err)?;
    let (fw, fh) = (width as f64, height as f64);
    let mut out = Vec::new();
    for i in 0..lines.Size().map_err(err)? {
        let line = lines.GetAt(i).map_err(err)?;
        let words = line.Words().map_err(err)?;
        let (mut x0, mut y0, mut x1, mut y1) = (f64::MAX, f64::MAX, f64::MIN, f64::MIN);
        for j in 0..words.Size().map_err(err)? {
            let r = words.GetAt(j).map_err(err)?.BoundingRect().map_err(err)?;
            x0 = x0.min(r.X as f64);
            y0 = y0.min(r.Y as f64);
            x1 = x1.max((r.X + r.Width) as f64);
            y1 = y1.max((r.Y + r.Height) as f64);
        }
        if x0 > x1 {
            continue;
        }
        out.push(TextBox::new(line.Text().map_err(err)?.to_string(), x0 / fw, y0 / fh, (x1 - x0) / fw, (y1 - y0) / fh));
    }
    Ok(out)
}
