//! Settings kept in one JSON file in the app config folder; delete it to get the defaults back.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::PathBuf;
use tauri::{AppHandle, Manager};

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    /// Empty means the desktop.
    pub save_folder: String,
    pub last_save_folder: String,
    pub name_pattern: String,
    pub jpeg: bool,
    /// Also write every copied or pinned capture into the save folder.
    pub auto_save: bool,
    pub magnifier: bool,
    /// "auto" or a BCP-47 tag such as "vi" / "en-US".
    pub ocr_language: String,
    pub autostart: bool,
    /// action -> accelerator ("Shift+F1", "PrintScreen"); missing means the default, "" means none.
    pub hotkeys: BTreeMap<String, String>,
    /// Ask GitHub once a day whether there is a newer version.
    pub check_updates: bool,
    /// Unix time of the last automatic update check.
    pub last_update_check: i64,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            save_folder: String::new(),
            last_save_folder: String::new(),
            name_pattern: crate::naming::PATTERNS[0].into(),
            jpeg: false,
            auto_save: false,
            magnifier: true,
            ocr_language: "auto".into(),
            autostart: false,
            hotkeys: BTreeMap::new(),
            check_updates: true,
            last_update_check: 0,
        }
    }
}

fn file(app: &AppHandle) -> Option<PathBuf> {
    app.path().app_config_dir().ok().map(|d| d.join("settings.json"))
}

pub fn load(app: &AppHandle) -> Settings {
    file(app)
        .and_then(|f| std::fs::read_to_string(f).ok())
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

pub fn save(app: &AppHandle, s: &Settings) -> Result<(), String> {
    let f = file(app).ok_or("no config folder")?;
    if let Some(dir) = f.parent() {
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    std::fs::write(f, serde_json::to_string_pretty(s).unwrap()).map_err(|e| e.to_string())
}

impl Settings {
    pub fn save_dir(&self, app: &AppHandle) -> PathBuf {
        let p = PathBuf::from(&self.save_folder);
        if !self.save_folder.is_empty() && p.is_dir() {
            return p;
        }
        app.path().desktop_dir().unwrap_or_else(|_| std::env::temp_dir())
    }

    /// Folder the save dialog opens in: the last one used, else the default save folder, else Pictures.
    pub fn dialog_dir(&self, app: &AppHandle) -> PathBuf {
        let last = PathBuf::from(&self.last_save_folder);
        if !self.last_save_folder.is_empty() && last.is_dir() {
            return last;
        }
        if !self.save_folder.is_empty() {
            return self.save_dir(app);
        }
        app.path().picture_dir().unwrap_or_else(|_| self.save_dir(app))
    }
}
