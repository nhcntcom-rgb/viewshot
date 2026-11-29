//! Human readable hotkey labels ("Control+Shift+KeyA" -> "Ctrl+Shift+A", or "⌃⇧A" on macOS).

pub fn pretty(accel: &str, mac: bool) -> String {
    if accel.trim().is_empty() {
        return String::new();
    }
    let parts: Vec<String> = accel
        .split('+')
        .map(|t| {
            let t = t.trim();
            let l = t.to_ascii_lowercase();
            let s = match l.as_str() {
                "control" | "ctrl" => if mac { "⌃" } else { "Ctrl" },
                "alt" | "option" => if mac { "⌥" } else { "Alt" },
                "shift" => if mac { "⇧" } else { "Shift" },
                "super" | "cmd" | "command" | "meta" => if mac { "⌘" } else { "Win" },
                "printscreen" => "PrtSc",
                "escape" => "Esc",
                "space" => "Space",
                "pause" => "Pause",
                "backquote" => "`",
                "minus" => "-",
                "equal" => "=",
                "arrowup" => "↑",
                "arrowdown" => "↓",
                "arrowleft" => "←",
                "arrowright" => "→",
                _ => "",
            };
            if !s.is_empty() {
                s.to_string()
            } else if l.len() == 4 && l.starts_with("key") {
                t[3..].to_ascii_uppercase()
            } else if l.starts_with("digit") {
                t[5..].to_string()
            } else if l.starts_with("numpad") {
                format!("Num{}", &t[6..])
            } else {
                t.to_string()
            }
        })
        .collect();
    parts.join(if mac { "" } else { "+" })
}

#[cfg(test)]
mod tests {
    use super::pretty;

    #[test]
    fn windows_labels() {
        assert_eq!(pretty("Control+Shift+KeyA", false), "Ctrl+Shift+A");
        assert_eq!(pretty("PrintScreen", false), "PrtSc");
        assert_eq!(pretty("Shift+F1", false), "Shift+F1");
        assert_eq!(pretty("Alt+Control+Digit1", false), "Alt+Ctrl+1");
        assert_eq!(pretty("", false), "");
    }

    #[test]
    fn mac_labels() {
        assert_eq!(pretty("Alt+Super+Digit1", true), "⌥⌘1");
        assert_eq!(pretty("Shift+Alt+Super+Digit4", true), "⇧⌥⌘4");
    }
}
