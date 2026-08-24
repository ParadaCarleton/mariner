//! Persistent app config: a JSON blob stored under the user data dir
//! (`~/.local/share/mariner/config.json`). The UI reads it on startup and
//! merges updates; used for window geometry, view prefs, recent folders…

use std::path::PathBuf;

use crate::json::Json;

pub fn data_dir() -> PathBuf {
    let base = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .or_else(|| crate::fsops::home_dir().map(|h| h.join(".local/share")))
        .unwrap_or_default();
    base.join("mariner")
}

pub fn config_path() -> PathBuf {
    data_dir().join("config.json")
}

pub fn load() -> Json {
    match std::fs::read_to_string(config_path()) {
        Ok(s) => crate::json::parse(&s).unwrap_or(Json::Obj(Vec::new())),
        Err(_) => Json::Obj(Vec::new()),
    }
}

/// Merge `patch` (top-level keys) into the stored config and persist it.
/// Returns the new full config.
pub fn merge(patch: &Json) -> Json {
    let mut config = load();
    if let (Json::Obj(existing), Json::Obj(new_pairs)) = (&mut config, patch) {
        for (k, v) in new_pairs {
            // Replace (or insert) the top-level key.
            if let Some(slot) = existing.iter_mut().find(|(ek, _)| ek == k) {
                slot.1 = v.clone();
            } else {
                existing.push((k.clone(), v.clone()));
            }
        }
    }
    let dir = data_dir();
    let _ = std::fs::create_dir_all(&dir);
    let _ = std::fs::write(config_path(), config.to_string_pretty());
    config
}
