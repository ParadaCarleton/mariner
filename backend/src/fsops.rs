//! Core filesystem operations: listing, stat, mkdir, rename, copy, move,
//! delete, symlink. Copy/move/delete report progress through the ops registry
//! and support conflict resolution (ask / replace / skip / keep-both).

use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

use crate::mime;
use crate::ops::{ConflictItem, ConflictPolicy, OpStatus, Registry};
use crate::trash;

// ---------------------------------------------------------------------------
// Entries
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct Entry {
    pub name: String,
    pub path: String,
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    pub mtime: u64,
    pub mode: String,
    pub mime: String,
    pub hidden: bool,
}

pub fn stat_entry(path: &Path) -> std::io::Result<Entry> {
    let meta = fs::symlink_metadata(path)?;
    entry_from_meta(path, &meta)
}

pub fn entry_from_meta(path: &Path, meta: &fs::Metadata) -> std::io::Result<Entry> {
    let is_symlink = meta.file_type().is_symlink();
    let (is_dir, size) = if is_symlink {
        // Follow the link to classify; size stays the link's own.
        match fs::metadata(path) {
            Ok(m) => (m.is_dir(), 0u64),
            Err(_) => (false, 0u64),
        }
    } else {
        (meta.is_dir(), meta.len())
    };
    let mtime = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let name = path
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| path.to_string_lossy().into_owned());
    let hidden = name.starts_with('.') && name != "." && name != "..";
    Ok(Entry {
        name,
        path: path.to_string_lossy().into_owned(),
        is_dir,
        is_symlink,
        size,
        mtime,
        mode: format_mode(meta),
        mime: mime::mime_of(path, is_dir),
        hidden,
    })
}

fn format_mode(meta: &fs::Metadata) -> String {
    use std::os::unix::fs::PermissionsExt;
    let m = meta.permissions().mode();
    let mut s = String::with_capacity(10);
    s.push(if meta.file_type().is_dir() {
        'd'
    } else if meta.file_type().is_symlink() {
        'l'
    } else {
        '-'
    });
    for shift in [6, 3, 0] {
        let bits = (m >> shift) & 0o7;
        s.push(if bits & 0o4 != 0 { 'r' } else { '-' });
        s.push(if bits & 0o2 != 0 { 'w' } else { '-' });
        s.push(if bits & 0o1 != 0 { 'x' } else { '-' });
    }
    s
}

// ---------------------------------------------------------------------------
// Listing
// ---------------------------------------------------------------------------

pub fn list_dir(path: &Path, show_hidden: bool) -> std::io::Result<Vec<Entry>> {
    let mut entries = Vec::new();
    for item in fs::read_dir(path)? {
        let item = match item {
            Ok(i) => i,
            Err(_) => continue,
        };
        let entry_path = item.path();
        let meta = match fs::symlink_metadata(&entry_path) {
            Ok(m) => m,
            Err(_) => continue,
        };
        let entry = match entry_from_meta(&entry_path, &meta) {
            Ok(e) => e,
            Err(_) => continue,
        };
        if entry.hidden && !show_hidden {
            continue;
        }
        entries.push(entry);
    }
    Ok(entries)
}

pub enum SortKey {
    Name,
    Size,
    Type,
    Modified,
}

pub fn sort_entries(entries: &mut [Entry], key: &SortKey, asc: bool) {
    let cmp = |a: &Entry, b: &Entry| -> std::cmp::Ordering {
        match (a.is_dir, b.is_dir) {
            (true, false) => return std::cmp::Ordering::Less,
            (false, true) => return std::cmp::Ordering::Greater,
            _ => {}
        }
        let ord = match key {
            SortKey::Name => a.name.to_lowercase().cmp(&b.name.to_lowercase()),
            SortKey::Size => a.size.cmp(&b.size),
            SortKey::Type => a.mime.cmp(&b.mime).then_with(|| a.name.cmp(&b.name)),
            SortKey::Modified => a.mtime.cmp(&b.mtime),
        };
        if asc {
            ord
        } else {
            ord.reverse()
        }
    };
    entries.sort_by(|a, b| cmp(a, b));
}

// ---------------------------------------------------------------------------
// mkdir / rename / delete / symlink
// ---------------------------------------------------------------------------

pub fn mkdir(path: &Path) -> std::io::Result<()> {
    fs::create_dir(path)
}

pub fn rename(from: &Path, to: &Path) -> std::io::Result<()> {
    fs::rename(from, to)
}

pub fn create_symlink(target: &Path, link: &Path) -> std::io::Result<()> {
    std::os::unix::fs::symlink(target, link)
}

/// Delete paths (recursively). `to_trash` moves them to the trash instead.
/// Returns a summary. Runs inside a worker thread when part of an op.
pub fn delete_paths(
    paths: &[PathBuf],
    to_trash: bool,
    registry: Option<&Registry>,
    op_id: u64,
) -> std::io::Result<DeleteSummary> {
    let mut summary = DeleteSummary::default();
    if let Some(reg) = registry {
        let mut total_items: u64 = 0;
        for p in paths {
            total_items += count_items(p);
        }
        reg.set_total(op_id, total_items, 0);
    }
    for p in paths {
        if let Some(reg) = registry {
            if reg.is_cancelled(op_id) {
                reg.finish(op_id, OpStatus::Cancelled, None);
                return Ok(summary);
            }
        }
        let name = p
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let res = if to_trash {
            trash::move_to_trash(p)
        } else {
            remove_path(p)
        };
        match res {
            Ok(_) => {
                summary.deleted += 1;
                summary.deleted_names.push(name);
            }
            Err(e) => {
                summary.errors.push(format!("{}: {}", p.display(), e));
            }
        }
        if let Some(reg) = registry {
            reg.progress(op_id, summary.deleted, 0);
        }
    }
    Ok(summary)
}

#[derive(Default)]
pub struct DeleteSummary {
    pub deleted: u64,
    pub deleted_names: Vec<String>,
    pub errors: Vec<String>,
}

fn remove_path(p: &Path) -> std::io::Result<()> {
    let meta = fs::symlink_metadata(p)?;
    if meta.is_dir() && !meta.file_type().is_symlink() {
        fs::remove_dir_all(p)
    } else {
        fs::remove_file(p)
    }
}

fn count_items(p: &Path) -> u64 {
    let meta = match fs::symlink_metadata(p) {
        Ok(m) => m,
        Err(_) => return 1,
    };
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return 1;
    }
    let mut count = 1u64;
    if let Ok(rd) = fs::read_dir(p) {
        for item in rd.flatten() {
            count += count_items(&item.path());
        }
    }
    count
}

// ---------------------------------------------------------------------------
// Copy / move
// ---------------------------------------------------------------------------

pub struct CopyContext<'a> {
    pub registry: Option<&'a Registry>,
    pub op_id: u64,
    pub policy: ConflictPolicy,
    pub apply_to_all: bool,
    pub done_items: u64,
    pub done_bytes: u64,
}

impl<'a> CopyContext<'a> {
    fn check_cancel(&self) -> bool {
        match self.registry {
            Some(reg) => reg.is_cancelled(self.op_id),
            None => false,
        }
    }

    fn report(&self) {
        if let Some(reg) = self.registry {
            reg.progress(self.op_id, self.done_items, self.done_bytes);
        }
    }

    /// Resolve what to do when `dest` already exists.
    fn resolve_conflict(&mut self, src: &Path, dest: &Path, is_dir: bool) -> ConflictPolicy {
        if self.apply_to_all {
            return self.policy;
        }
        if self.policy != ConflictPolicy::Ask {
            return self.policy;
        }
        if let Some(reg) = self.registry {
            let conflicts = vec![ConflictItem {
                src: src.to_string_lossy().into_owned(),
                dest: dest.to_string_lossy().into_owned(),
                is_dir,
            }];
            let policy = reg.ask_conflicts(self.op_id, conflicts);
            self.policy = policy;
            // If the user picked a single-item action, keep asking for others
            // (unless apply-to-all was chosen; the registry records that).
            if let Some(op) = reg.get(self.op_id) {
                self.apply_to_all = op.lock().unwrap().apply_to_all;
            }
            policy
        } else {
            ConflictPolicy::Skip
        }
    }
}

/// Recursively copy `src` to `dest`. `dest` is the final destination path
/// (already resolved, may or may not exist).
pub fn copy_path(src: &Path, dest: &Path, ctx: &mut CopyContext) -> std::io::Result<()> {
    if ctx.check_cancel() {
        return Err(std::io::Error::new(std::io::ErrorKind::Interrupted, "cancelled"));
    }
    let meta = fs::symlink_metadata(src)?;
    let is_symlink = meta.file_type().is_symlink();
    let is_dir = !is_symlink && meta.is_dir();

    if is_dir {
        if dest.exists() {
            match ctx.resolve_conflict(src, dest, true) {
                ConflictPolicy::Skip => {
                    ctx.done_items += 1;
                    return Ok(());
                }
                ConflictPolicy::KeepBoth => {
                    let unique = unique_path(dest);
                    return copy_path(src, &unique, ctx);
                }
                ConflictPolicy::Replace => {
                    // Merge: recurse into the existing directory.
                    copy_dir_contents(src, dest, ctx)?;
                    ctx.done_items += 1;
                    return Ok(());
                }
                ConflictPolicy::Ask => {
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::Other,
                        "unresolved conflict",
                    ));
                }
            }
        }
        fs::create_dir_all(dest)?;
        copy_dir_contents(src, dest, ctx)?;
        ctx.done_items += 1;
        ctx.report();
        Ok(())
    } else if is_symlink {
        let target = fs::read_link(src)?;
        if dest.exists() {
            match ctx.resolve_conflict(src, dest, false) {
                ConflictPolicy::Skip => {
                    ctx.done_items += 1;
                    return Ok(());
                }
                ConflictPolicy::KeepBoth => {
                    return copy_path(src, &unique_path(dest), ctx);
                }
                _ => {
                    let _ = fs::remove_file(dest);
                }
            }
        }
        if let Some(parent) = dest.parent() {
            let _ = fs::create_dir_all(parent);
        }
        std::os::unix::fs::symlink(&target, dest)?;
        ctx.done_items += 1;
        ctx.report();
        Ok(())
    } else {
        if dest.exists() {
            match ctx.resolve_conflict(src, dest, false) {
                ConflictPolicy::Skip => {
                    ctx.done_items += 1;
                    return Ok(());
                }
                ConflictPolicy::KeepBoth => {
                    return copy_path(src, &unique_path(dest), ctx);
                }
                _ => {
                    let _ = fs::remove_file(dest);
                }
            }
        }
        if let Some(parent) = dest.parent() {
            let _ = fs::create_dir_all(parent);
        }
        copy_file(src, dest, ctx)?;
        ctx.done_items += 1;
        ctx.report();
        Ok(())
    }
}

fn copy_dir_contents(src: &Path, dest: &Path, ctx: &mut CopyContext) -> std::io::Result<()> {
    for item in fs::read_dir(src)? {
        let item = item?;
        let child_src = item.path();
        let name = item.file_name();
        let child_dest = dest.join(&name);
        copy_path(&child_src, &child_dest, ctx)?;
    }
    Ok(())
}

fn copy_file(src: &Path, dest: &Path, ctx: &mut CopyContext) -> std::io::Result<()> {
    let mut reader = fs::File::open(src)?;
    let mut writer = fs::File::create(dest)?;
    let mut buf = vec![0u8; 256 * 1024];
    loop {
        let n = reader.read(&mut buf)?;
        if n == 0 {
            break;
        }
        writer.write_all(&buf[..n])?;
        ctx.done_bytes += n as u64;
        // Report every ~1 MiB to avoid lock contention.
        if ctx.done_bytes % (1024 * 1024) < 256 * 1024 {
            ctx.report();
        }
    }
    // Preserve the modification time.
    if let Ok(meta) = fs::metadata(src) {
        if let Ok(t) = meta.modified() {
            let _ = fs::File::options().write(true).open(dest).and_then(|f| {
                f.set_modified(t)
            });
        }
    }
    Ok(())
}

/// Compute total byte size for a set of sources (for progress bars).
pub fn total_bytes(paths: &[PathBuf]) -> u64 {
    let mut total = 0u64;
    for p in paths {
        total += tree_bytes(p);
    }
    total
}

fn tree_bytes(p: &Path) -> u64 {
    let meta = match fs::symlink_metadata(p) {
        Ok(m) => m,
        Err(_) => return 0,
    };
    if !meta.is_dir() || meta.file_type().is_symlink() {
        return meta.len();
    }
    let mut total = 0u64;
    if let Ok(rd) = fs::read_dir(p) {
        for item in rd.flatten() {
            total += tree_bytes(&item.path());
        }
    }
    total
}

/// Append a numeric suffix until the path is free: `name.txt` → `name (1).txt`.
pub fn unique_path(p: &Path) -> PathBuf {
    if !p.exists() {
        return p.to_path_buf();
    }
    let parent = p.parent().map(|x| x.to_path_buf()).unwrap_or_default();
    let stem = p
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let ext = p
        .extension()
        .map(|e| e.to_string_lossy().into_owned())
        .unwrap_or_default();
    let mut n = 1;
    loop {
        let name = if ext.is_empty() {
            format!("{} (copy {})", stem, n)
        } else {
            format!("{} (copy {}).{}", stem, n, ext)
        };
        let candidate = parent.join(&name);
        if !candidate.exists() {
            return candidate;
        }
        n += 1;
    }
}

/// Copy several sources into `dest_dir`.
pub fn copy_into(
    sources: &[PathBuf],
    dest_dir: &Path,
    registry: Option<&Registry>,
    op_id: u64,
    policy: ConflictPolicy,
    apply_all: bool,
) -> std::io::Result<()> {
    let mut ctx = CopyContext {
        registry,
        op_id,
        policy,
        apply_to_all: apply_all,
        done_items: 0,
        done_bytes: 0,
    };
    let bytes = total_bytes(sources);
    let items: u64 = sources.iter().map(|p| count_items(p)).sum();
    if let Some(reg) = registry {
        reg.set_total(op_id, items, bytes);
        reg.set_message(op_id, "Copying…");
    }
    for src in sources {
        if ctx.check_cancel() {
            return Err(std::io::Error::new(std::io::ErrorKind::Interrupted, "cancelled"));
        }
        let name = src
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let dest = dest_dir.join(&name);
        if let Err(e) = copy_path(src, &dest, &mut ctx) {
            if e.kind() == std::io::ErrorKind::Interrupted {
                return Err(e);
            }
            if let Some(reg) = registry {
                reg.set_message(op_id, &format!("Error copying {}: {}", name, e));
            }
            return Err(e);
        }
    }
    Ok(())
}

/// Move several sources into `dest_dir`: rename within a filesystem, else
/// copy + delete. Handles cross-device moves and conflict resolution.
pub fn move_into(
    sources: &[PathBuf],
    dest_dir: &Path,
    registry: Option<&Registry>,
    op_id: u64,
    policy: ConflictPolicy,
    apply_all: bool,
) -> std::io::Result<()> {
    let bytes = total_bytes(sources);
    let items: u64 = sources.iter().map(|p| count_items(p)).sum();
    if let Some(reg) = registry {
        reg.set_total(op_id, items, bytes);
        reg.set_message(op_id, "Moving…");
    }
    let mut ctx = CopyContext {
        registry,
        op_id,
        policy,
        apply_to_all: apply_all,
        done_items: 0,
        done_bytes: 0,
    };
    for src in sources {
        if ctx.check_cancel() {
            return Err(std::io::Error::new(std::io::ErrorKind::Interrupted, "cancelled"));
        }
        let name = src
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let dest = dest_dir.join(&name);
        if dest.exists() {
            let is_dir = fs::metadata(src).map(|m| m.is_dir()).unwrap_or(false);
            match ctx.resolve_conflict(src, &dest, is_dir) {
                ConflictPolicy::Skip => {
                    ctx.done_items += 1;
                    continue;
                }
                ConflictPolicy::KeepBoth => {
                    let unique = unique_path(&dest);
                    if let Err(_) = try_rename(src, &unique) {
                        if let Err(e2) = copy_path(src, &unique, &mut ctx) {
                            return Err(e2);
                        }
                        let _ = remove_path(src);
                    }
                    ctx.done_items += 1;
                    continue;
                }
                _ => {
                    let _ = fs::remove_dir_all(&dest).or_else(|_| fs::remove_file(&dest));
                }
            }
        }
        match try_rename(src, &dest) {
            Ok(_) => {
                ctx.done_items += 1;
                ctx.report();
            }
            Err(e) if e.raw_os_error() == Some(18) /* EXDEV */ => {
                // Cross-device: copy then remove.
                match copy_path(src, &dest, &mut ctx) {
                    Ok(_) => {
                        let _ = remove_path(src);
                    }
                    Err(e2) => return Err(e2),
                }
            }
            Err(e) => {
                return Err(e);
            }
        }
    }
    Ok(())
}

fn try_rename(src: &Path, dest: &Path) -> std::io::Result<()> {
    if let Some(parent) = dest.parent() {
        let _ = fs::create_dir_all(parent);
    }
    fs::rename(src, dest)
}

// ---------------------------------------------------------------------------
// Shared helpers used by other modules
// ---------------------------------------------------------------------------

/// Resolve a user-supplied path, optionally restricted to a root directory.
/// Returns the canonical-ish absolute path.
pub fn resolve_path(root: Option<&Path>, raw: &str) -> std::io::Result<PathBuf> {
    let raw = raw.trim();
    if raw.is_empty() {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "empty path",
        ));
    }
    let candidate = match root {
        Some(root) => {
            let trimmed = raw.strip_prefix('/').unwrap_or(raw);
            root.join(trimmed)
        }
        None => PathBuf::from(raw),
    };
    let expanded = expand_tilde(&candidate);
    // Canonicalize the deepest existing ancestor, then append the rest.
    let mut path = expanded.clone();
    let mut suffix: Vec<std::ffi::OsString> = Vec::new();
    loop {
        match fs::canonicalize(&path) {
            Ok(canon) => {
                let mut out = canon;
                for s in suffix.iter().rev() {
                    out.push(s);
                }
                if let Some(root) = root {
                    let root_canon = fs::canonicalize(root)?;
                    if !out.starts_with(&root_canon) {
                        return Err(std::io::Error::new(
                            std::io::ErrorKind::PermissionDenied,
                            "path escapes root",
                        ));
                    }
                }
                return Ok(out);
            }
            Err(_) => {
                match path.file_name() {
                    Some(name) => {
                        suffix.push(name.to_os_string());
                        path.pop();
                    }
                    None => {
                        return Err(std::io::Error::new(
                            std::io::ErrorKind::NotFound,
                            format!("no such path: {}", raw),
                        ));
                    }
                }
            }
        }
    }
}

fn expand_tilde(p: &Path) -> PathBuf {
    let s = p.to_string_lossy();
    if s == "~" {
        return home_dir().unwrap_or_else(|| p.to_path_buf());
    }
    if let Some(rest) = s.strip_prefix("~/") {
        let mut out = home_dir().unwrap_or_default();
        out.push(rest);
        return out;
    }
    p.to_path_buf()
}

pub fn home_dir() -> Option<PathBuf> {
    std::env::var_os("HOME").map(PathBuf::from)
}

/// Total + free bytes for a path's filesystem, via `df -Pk` (portable to
/// Linux/macOS without libc bindings).
pub fn fs_usage(path: &Path) -> Option<(u64, u64)> {
    let output = std::process::Command::new("df")
        .args(["-Pk", path.to_str().unwrap_or("/")])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout);
    // Header line, then: Filesystem 1024-blocks Used Available Capacity Mounted on
    let mut lines = text.lines();
    let _header = lines.next()?;
    let line = lines.next()?;
    let fields: Vec<&str> = line.split_whitespace().collect();
    if fields.len() < 4 {
        return None;
    }
    let total_kb: u64 = fields.get(1)?.parse().ok()?;
    let avail_kb: u64 = fields.get(3)?.parse().ok()?;
    Some((total_kb * 1024, avail_kb * 1024))
}

