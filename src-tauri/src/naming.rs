//! File names for saved captures.

use chrono::{DateTime, Local};
use std::path::{Path, PathBuf};

/// Patterns offered in Settings (chrono strftime syntax).
pub const PATTERNS: &[&str] = &[
    "viewshot_%Y-%m-%d_%H-%M-%S",
    "viewshot_%Y%m%d_%H%M%S",
    "%Y-%m-%d %H.%M.%S",
    "Screenshot %Y-%m-%d at %H.%M.%S",
];

pub fn base_name(pattern: &str, at: &DateTime<Local>) -> String {
    let p = if PATTERNS.contains(&pattern) { pattern } else { PATTERNS[0] };
    at.format(p).to_string()
}

/// A path in `folder` that does not exist yet: name.ext, name (2).ext, ...
pub fn unique_path(folder: &Path, base: &str, ext: &str, exists: impl Fn(&Path) -> bool) -> PathBuf {
    let mut path = folder.join(format!("{base}.{ext}"));
    let mut n = 2;
    while exists(&path) {
        path = folder.join(format!("{base} ({n}).{ext}"));
        n += 1;
    }
    path
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    #[test]
    fn patterns() {
        let t = Local.with_ymd_and_hms(2026, 11, 29, 9, 5, 7).unwrap();
        assert_eq!(base_name(PATTERNS[0], &t), "viewshot_2026-11-29_09-05-07");
        assert_eq!(base_name(PATTERNS[1], &t), "viewshot_20261129_090507");
        assert_eq!(base_name(PATTERNS[3], &t), "Screenshot 2026-11-29 at 09.05.07");
        assert_eq!(base_name("bogus %Y", &t), "viewshot_2026-11-29_09-05-07");
    }

    #[test]
    fn unique() {
        let taken = ["a.png", "a (2).png"];
        let p = unique_path(Path::new("/x"), "a", "png", |p| taken.contains(&p.file_name().unwrap().to_str().unwrap()));
        assert_eq!(p.file_name().unwrap(), "a (3).png");
    }
}
