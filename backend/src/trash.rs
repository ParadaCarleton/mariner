//! XDG Trash support: move files to the user trash, list, restore, empty.
//!
//! Layout: `$XDG_DATA_HOME/Trash/files/<name>` + `Trash/info/<name>.trashinfo`
//! with `[Trash Info]` / `Path=` (URL-encoded) / `DeletionDate=` (ISO 8601).

use std::fs;
use std::path::{Path, PathBuf};

use crate::http::url_encode;

pub fn trash_dir() -> PathBuf {
    let data_home = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .or_else(|| crate::fsops::home_dir().map(|h| h.join(".local/share")))
        .unwrap_or_default();
    data_home.join("Trash")
}

fn files_dir() -> PathBuf {
    trash_dir().join("files")
}

fn info_dir() -> PathBuf {
    trash_dir().join("info")
}

#[derive(Debug, Clone)]
pub struct TrashItem {
    pub name: String,
    pub path: String,     // current location inside the trash (files/<name>)
    pub orig_path: String,
    pub deleted_at: String,
    pub size: u64,
}

/// Move a path into the trash. Falls back to copy+delete across devices.
pub fn move_to_trash(p: &Path) -> std::io::Result<()> {
    let files = files_dir();
    let info = info_dir();
    fs::create_dir_all(&files)?;
    fs::create_dir_all(&info)?;

    let name = p
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let (trashed_name, _) = unique_trash_name(&files, &name);

    let dest = files.join(&trashed_name);
    match fs::rename(p, &dest) {
        Ok(_) => {}
        Err(e) if e.raw_os_error() == Some(18) /* EXDEV */ => {
            copy_recursive(p, &dest)?;
            remove_recursive(p)?;
        }
        Err(e) => return Err(e),
    }

    let orig = p.to_string_lossy();
    let now = iso8601_now();
    let info_content = format!(
        "[Trash Info]\nPath={}\nDeletionDate={}\n",
        url_encode(&orig),
        now
    );
    let info_file = info.join(format!("{}.trashinfo", trashed_name));
    fs::write(&info_file, info_content)?;
    Ok(())
}

fn unique_trash_name(dir: &Path, name: &str) -> (String, usize) {
    if !dir.join(name).exists() {
        return (name.to_string(), 0);
    }
    // Insert a counter before the extension, like `file (1).txt`.
    let (stem, ext) = match name.rfind('.') {
        Some(i) if i > 0 => (&name[..i], &name[i..]),
        _ => (name, ""),
    };
    let mut n = 1;
    loop {
        let candidate = format!("{} ({}).trashed{}", stem, n, ext);
        if !dir.join(&candidate).exists() {
            return (candidate, n);
        }
        n += 1;
    }
}

fn copy_recursive(src: &Path, dest: &Path) -> std::io::Result<()> {
    let meta = fs::symlink_metadata(src)?;
    if meta.is_dir() && !meta.file_type().is_symlink() {
        fs::create_dir_all(dest)?;
        for item in fs::read_dir(src)? {
            let item = item?;
            copy_recursive(&item.path(), &dest.join(item.file_name()))?;
        }
        Ok(())
    } else {
        fs::copy(src, dest).map(|_| ())
    }
}

fn remove_recursive(p: &Path) -> std::io::Result<()> {
    let meta = fs::symlink_metadata(p)?;
    if meta.is_dir() && !meta.file_type().is_symlink() {
        fs::remove_dir_all(p)
    } else {
        fs::remove_file(p)
    }
}

pub fn list_trash() -> Vec<TrashItem> {
    let mut items = Vec::new();
    let files = files_dir();
    let info = info_dir();
    let info_entries = match fs::read_dir(&info) {
        Ok(rd) => rd.flatten().collect::<Vec<_>>(),
        Err(_) => return items,
    };
    for info_entry in info_entries {
        let info_name = info_entry.file_name().to_string_lossy().into_owned();
        if !info_name.ends_with(".trashinfo") {
            continue;
        }
        let file_name = info_name.trim_end_matches(".trashinfo");
        let content = match fs::read_to_string(info_entry.path()) {
            Ok(c) => c,
            Err(_) => continue,
        };
        let orig_path = parse_trashinfo(&content);
        let deleted_at = parse_deletion_date(&content);
        let path = files.join(file_name);
        let size = fs::metadata(&path)
            .map(|m| if m.is_dir() { dir_size(&path) } else { m.len() })
            .unwrap_or(0);
        items.push(TrashItem {
            name: file_name.to_string(),
            path: path.to_string_lossy().into_owned(),
            orig_path,
            deleted_at,
            size,
        });
    }
    items.sort_by(|a, b| a.name.cmp(&b.name));
    items
}

fn parse_trashinfo(content: &str) -> String {
    for line in content.lines() {
        if let Some(v) = line.strip_prefix("Path=") {
            return percent_decode(v);
        }
    }
    String::new()
}

fn parse_deletion_date(content: &str) -> String {
    for line in content.lines() {
        if let Some(v) = line.strip_prefix("DeletionDate=") {
            return v.to_string();
        }
    }
    String::new()
}

fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hex = |b: u8| -> Option<u8> {
                match b {
                    b'0'..=b'9' => Some(b - b'0'),
                    b'a'..=b'f' => Some(b - b'a' + 10),
                    b'A'..=b'F' => Some(b - b'A' + 10),
                    _ => None,
                }
            };
            match (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                (Some(h), Some(l)) => {
                    out.push((h << 4) | l);
                    i += 3;
                    continue;
                }
                _ => {}
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Restore items by their recorded original path. Returns (restored, errors).
pub fn restore(paths: &[String]) -> (Vec<String>, Vec<String>) {
    let mut restored = Vec::new();
    let mut errors = Vec::new();
    let items = list_trash();
    for orig in paths {
        match items.iter().find(|i| &i.orig_path == orig) {
            None => errors.push(format!("{}: not found in trash", orig)),
            Some(item) => {
                let target = PathBuf::from(orig);
                if let Err(e) = restore_one(item, &target) {
                    errors.push(format!("{}: {}", orig, e));
                } else {
                    restored.push(orig.clone());
                }
            }
        }
    }
    (restored, errors)
}

fn restore_one(item: &TrashItem, target: &Path) -> std::io::Result<()> {
    let src = PathBuf::from(&item.path);
    if !src.exists() {
        return Err(std::io::Error::new(std::io::ErrorKind::NotFound, "missing in trash"));
    }
    if let Some(parent) = target.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    if target.exists() {
        let unique = crate::fsops::unique_path(target);
        fs::rename(&src, &unique)?;
        // Also move the .trashinfo next to it so listing stays consistent.
        let info_src = info_dir().join(format!("{}.trashinfo", item.name));
        let _ = fs::remove_file(info_src);
    } else {
        fs::rename(&src, target)?;
        let info_src = info_dir().join(format!("{}.trashinfo", item.name));
        let _ = fs::remove_file(info_src);
    }
    Ok(())
}

pub fn empty_trash() -> std::io::Result<usize> {
    let mut removed = 0;
    for dir in [files_dir(), info_dir()] {
        if let Ok(rd) = fs::read_dir(&dir) {
            for entry in rd.flatten() {
                let p = entry.path();
                if p.is_dir() && !fs::symlink_metadata(&p).map(|m| m.file_type().is_symlink()).unwrap_or(false) {
                    let _ = fs::remove_dir_all(&p);
                } else {
                    let _ = fs::remove_file(&p);
                }
                removed += 1;
            }
        }
    }
    Ok(removed)
}

pub fn trash_stats() -> (u64, u64) {
    let items = list_trash();
    let count = items.len() as u64;
    let size: u64 = items.iter().map(|i| i.size).sum();
    (count, size)
}

fn dir_size(p: &Path) -> u64 {
    let mut total = 0u64;
    if let Ok(rd) = fs::read_dir(p) {
        for item in rd.flatten() {
            let path = item.path();
            let meta = fs::symlink_metadata(&path).ok();
            match meta {
                Some(m) if m.is_dir() && !m.file_type().is_symlink() => total += dir_size(&path),
                Some(m) => total += m.len(),
                None => {}
            }
        }
    }
    total
}

fn iso8601_now() -> String {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    // Convert to a readable UTC timestamp without chrono.
    let days = now / 86400;
    let secs_of_day = now % 86400;
    let (y, m, d) = civil_from_days(days as i64);
    let (hh, mm, ss) = (secs_of_day / 3600, (secs_of_day % 3600) / 60, secs_of_day % 60);
    format!("{:04}-{:02}-{:02}T{:02}:{:02}:{:02}", y, m, d, hh, mm, ss)
}

/// Howard Hinnant's civil-from-days algorithm (public domain).
fn civil_from_days(z: i64) -> (i64, u32, u32) {
    let z = z + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = (z - era * 146097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let y = yoe as i64 + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (if m <= 2 { y + 1 } else { y }, m, d)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_trashinfo_path() {
        let content = "[Trash Info]\nPath=/home/user/My%20File.txt\nDeletionDate=2024-01-01T00:00:00\n";
        assert_eq!(parse_trashinfo(content), "/home/user/My File.txt");
        assert_eq!(parse_deletion_date(content), "2024-01-01T00:00:00");
    }

    #[test]
    fn civil_days() {
        // 1970-01-01
        assert_eq!(civil_from_days(0), (1970, 1, 1));
        // 2024-03-01 is 19783 days after 1970-01-01.
        assert_eq!(civil_from_days(19783), (2024, 3, 1));
        assert_eq!(civil_from_days(19782), (2024, 2, 29));
    }
}
