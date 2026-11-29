use crate::layout::TextBox;
use objc2::encode::{Encode, Encoding};
use objc2::rc::{Allocated, Retained};
use objc2::runtime::AnyObject;
use objc2::{class, msg_send};
use objc2_foundation::{NSArray, NSData, NSDictionary, NSString};

#[link(name = "Vision", kind = "framework")]
extern "C" {}

#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
struct CGRect {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

unsafe impl Encode for CGRect {
    const ENCODING: Encoding = Encoding::Struct(
        "CGRect",
        &[
            Encoding::Struct("CGPoint", &[Encoding::Double, Encoding::Double]),
            Encoding::Struct("CGSize", &[Encoding::Double, Encoding::Double]),
        ],
    );
}

pub fn recognize(png: &[u8], language: &str) -> Result<Vec<TextBox>, String> {
    unsafe {
        let request: Retained<AnyObject> = msg_send![class!(VNRecognizeTextRequest), new];
        let _: () = msg_send![&*request, setRecognitionLevel: 0isize]; // accurate
        let _: () = msg_send![&*request, setUsesLanguageCorrection: true];
        let wanted: Vec<&str> = if language == "auto" { vec!["vi-VT", "en-US", "zh-Hans", "ja-JP", "ko-KR"] } else { vec![language] };
        let supported: Option<Retained<NSArray<NSString>>> =
            msg_send![&*request, supportedRecognitionLanguagesAndReturnError: std::ptr::null_mut::<*mut AnyObject>()];
        let supported: Vec<String> = supported.map(|a| a.iter().map(|s| s.to_string()).collect()).unwrap_or_default();
        let langs: Vec<Retained<NSString>> =
            wanted.iter().filter(|l| supported.iter().any(|s| s == *l)).map(|l| NSString::from_str(l)).collect();
        if !langs.is_empty() {
            let arr = NSArray::from_retained_slice(&langs);
            let _: () = msg_send![&*request, setRecognitionLanguages: &*arr];
        }
        if language == "auto" {
            let _: () = msg_send![&*request, setAutomaticallyDetectsLanguage: true];
        }

        let data = NSData::with_bytes(png);
        let options = NSDictionary::<NSString, AnyObject>::new();
        let handler: Allocated<AnyObject> = msg_send![class!(VNImageRequestHandler), alloc];
        let handler: Retained<AnyObject> = msg_send![handler, initWithData: &*data, options: &*options];
        let requests = NSArray::from_retained_slice(&[request.clone()]);
        let ok: bool = msg_send![&*handler, performRequests: &*requests, error: std::ptr::null_mut::<*mut AnyObject>()];
        if !ok {
            return Err("Vision could not read this image".into());
        }

        let results: Option<Retained<NSArray<AnyObject>>> = msg_send![&*request, results];
        let mut out = Vec::new();
        for obs in results.map(|r| r.to_vec()).unwrap_or_default() {
            let candidates: Retained<NSArray<AnyObject>> = msg_send![&*obs, topCandidates: 1usize];
            let Some(best) = candidates.to_vec().into_iter().next() else { continue };
            let text: Retained<NSString> = msg_send![&*best, string];
            let b: CGRect = msg_send![&*obs, boundingBox];
            // Vision boxes are normalized with a bottom-left origin; flip to top-left.
            out.push(TextBox::new(text.to_string(), b.x, 1.0 - b.y - b.h, b.w, b.h));
        }
        Ok(out)
    }
}
