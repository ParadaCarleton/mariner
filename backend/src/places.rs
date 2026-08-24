//! Sidebar places: home, XDG user dirs, root, trash, mounted volumes.

use std::path::{Path, PathBuf};

use crate::fsops;
use crate::json::Json;
use crate::trash;

pub fn xdg_user_dir(name: &str) -> Option<PathBuf> {
    // Check the well-known env vars first.
    let env_key = match name {
        "desktop" => "XDG_DESKTOP_DIR",
        "documents" => "XDG_DOCUMENTS_DIR",
        "download" => "XDG_DOWNLOAD_DIR",
        "music" => "XDG_MUSIC_DIR",
        "pictures" => "XDG_PICTURES_DIR",
        "videos" => "XDG_VIDEOS_DIR",
        "publicshare" => "XDG_PUBLICSHARE_DIR",
        "templates" => "XDG_TEMPLATES_DIR",
        _ => return None,
    };
    if let Ok(v) = std::env::var(env_key) {
        return Some(PathBuf::from(v));
    }
    // Fall back to ~/.config/user-dirs.dirs.
    let home = fsops::home_dir()?;
    let file = home.join(".config/user-dirs.dirs");
    let content = std::fs::read_to_string(file).ok()?;
    let key = format!("XDG_{}_DIR", env_key.trim_start_matches("XDG_").trim_end_matches("_DIR"));
    for line in content.lines() {
        let line = line.trim();
        if let Some(rest) = line.strip_prefix(&format!("{}=", key)) {
            let value = rest.trim().trim_matches('"');
            if value == "$HOME" {
                return Some(home.clone());
            }
            if let Some(rel) = value.strip_prefix("$HOME/") {
                return Some(home.join(rel));
            }
            return Some(PathBuf::from(value));
        }
    }
    // Defaults.
    let default = match name {
        "desktop" => "Desktop",
        "documents" => "Documents",
        "download" => "Downloads",
        "music" => "Music",
        "pictures" => "Pictures",
        "videos" => "Videos",
        "publicshare" => "Public",
        "templates" => "Templates",
        _ => return None,
    };
    Some(home.join(default))
}

/// The sidebar places list (excluding mounts, which are appended separately).
pub fn places() -> Vec<Json> {
    let mut out = Vec::new();
    let home = fsops::home_dir();

    if let Some(h) = &home {
        out.push(place("home", "Home", h, "home"));
    }
    for (id, name) in [
        ("desktop", "Desktop"),
        ("documents", "Documents"),
        ("download", "Downloads"),
        ("music", "Music"),
        ("pictures", "Pictures"),
        ("videos", "Videos"),
    ] {
        if let Some(p) = xdg_user_dir(id) {
            if p.exists() {
                out.push(place(id, name, &p, "folder"));
            }
        }
    }
    out.push(place("computer", "Computer", &PathBuf::from("/"), "computer"));

    // Trash.
    let (count, size) = trash::trash_stats();
    let trash_place = Json::Obj(vec![
        ("id".to_string(), Json::from("trash")),
        ("name".to_string(), Json::from("Trash")),
        ("path".to_string(), Json::from(trash::trash_dir().to_string_lossy().into_owned())),
        ("kind".to_string(), Json::from("trash")),
        ("icon".to_string(), Json::from("delete")),
        ("trashCount".to_string(), Json::from(count)),
        ("trashSize".to_string(), Json::from(size)),
    ]);
    out.push(trash_place);
    out
}

fn place(id: &str, name: &str, path: &Path, icon: &str) -> Json {
    Json::Obj(vec![
        ("id".to_string(), Json::from(id)),
        ("name".to_string(), Json::from(name)),
        ("path".to_string(), Json::from(path.to_string_lossy().into_owned())),
        ("kind".to_string(), Json::from("place")),
        ("icon".to_string(), Json::from(icon)),
    ])
}

/// Mounted volumes from /proc/mounts (Linux). Non-Linux returns empty.
pub fn mounts() -> Vec<Json> {
    let mut out = Vec::new();
    let content = match std::fs::read_to_string("/proc/mounts") {
        Ok(c) => c,
        Err(_) => return out,
    };
    let pseudo = [
        "proc", "sysfs", "devpts", "devtmpfs", "cgroup", "cgroup2", "securityfs",
        "pstore", "bpf", "autofs", "mqueue", "debugfs", "tracefs", "fusectl",
        "configfs", "hugetlbfs", "ramfs", "rpc_pipefs", "binfmt_misc", "efivarfs",
        "nsfs", "squashfs",
    ];
    let mut seen = std::collections::HashSet::new();
    for line in content.lines() {
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.len() < 3 {
            continue;
        }
        let fstype = fields[2];
        let mountpoint = fields[1];
        if pseudo.contains(&fstype) {
            continue;
        }
        if !seen.insert(mountpoint.to_string()) {
            continue;
        }
        // Only show mount points that are real directories.
        let path = PathBuf::from(mountpoint);
        if !path.is_dir() {
            continue;
        }
        let (total, free) = fsops::fs_usage(&path).unwrap_or((0, 0));
        let label = mountpoint_label(mountpoint);
        out.push(Json::Obj(vec![
            ("id".to_string(), Json::from(format!("mount:{}", mountpoint))),
            ("name".to_string(), Json::from(label)),
            ("path".to_string(), Json::from(mountpoint)),
            ("kind".to_string(), Json::from("mount")),
            ("icon".to_string(), Json::from("hard_drive")),
            ("totalBytes".to_string(), Json::from(total)),
            ("freeBytes".to_string(), Json::from(free)),
        ]));
    }
    out
}

fn mountpoint_label(mountpoint: &str) -> String {
    if mountpoint == "/" {
        return "Root".to_string();
    }
    let name = mountpoint
        .rsplit('/')
        .find(|s| !s.is_empty())
        .unwrap_or(mountpoint);
    let pretty = name.replace('\\', " ").replace("040", " ");
    if pretty.is_empty() {
        mountpoint.to_string()
    } else {
        pretty
    }
}
