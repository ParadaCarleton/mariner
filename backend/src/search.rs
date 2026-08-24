//! Recursive filename + full-text search. Runs breadth-first with caps on
//! entries scanned and results returned so huge trees stay responsive.

use std::collections::VecDeque;
use std::io::Read;
use std::path::{Path, PathBuf};

use crate::fsops::{self, Entry};
use crate::json::Json;

pub struct SearchOptions {
    pub query: String,
    pub contents: bool,
    pub limit: usize,
    pub max_scanned: usize,
    pub show_hidden: bool,
}

pub struct SearchResult {
    pub entry: Entry,
    pub kind: &'static str, // "name" | "contents"
    pub snippet: Option<String>,
    pub score: i64,
}

/// Name-match score: exact > prefix > substring > fuzzy.
pub fn score_name(name: &str, query: &str) -> Option<i64> {
    let name_l = name.to_lowercase();
    let q = query.to_lowercase();
    if name_l == q {
        return Some(1000);
    }
    if let Some(pos) = name_l.find(&q) {
        return Some(if pos == 0 { 800 } else { 600 - pos as i64 });
    }
    // Fuzzy subsequence: query chars in order (gaps penalized lightly).
    let qchars: Vec<char> = q.chars().collect();
    let mut qi = 0usize;
    let mut prev: Option<usize> = None;
    let mut runs = 0usize;
    for (i, c) in name_l.chars().enumerate() {
        if qi < qchars.len() && c == qchars[qi] {
            if let Some(p) = prev {
                if i == p + 1 {
                    runs += 1;
                }
            }
            prev = Some(i);
            qi += 1;
        }
        if qi == qchars.len() {
            return Some(120 + runs as i64 - name_l.len() as i64);
        }
    }
    None
}

pub fn search(root: &Path, opts: &SearchOptions) -> (Vec<SearchResult>, usize, bool) {
    let mut results = Vec::new();
    let mut scanned: usize = 0;
    let mut truncated = false;
    let mut queue: VecDeque<PathBuf> = VecDeque::new();
    queue.push_back(root.to_path_buf());

    let query = opts.query.trim();
    if query.is_empty() {
        return (results, 0, false);
    }

    // Text-ish extensions for full-text search.
    let text_exts = [
        "txt", "md", "log", "json", "yaml", "yml", "toml", "xml", "html", "htm",
        "css", "js", "mjs", "cjs", "ts", "tsx", "py", "rs", "c", "h", "cpp", "hpp",
        "java", "go", "rb", "sh", "bash", "zsh", "conf", "ini", "cfg", "csv", "tsv",
        "sql", "php", "swift", "kt", "lua", "pl", "dart", "gitignore", "env",
    ];

    while let Some(dir) = queue.pop_front() {
        if scanned >= opts.max_scanned {
            truncated = true;
            break;
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(rd) => rd.flatten().collect::<Vec<_>>(),
            Err(_) => continue,
        };
        for item in entries {
            scanned += 1;
            if results.len() >= opts.limit {
                truncated = true;
                break;
            }
            let path = item.path();
            let meta = match std::fs::symlink_metadata(&path) {
                Ok(m) => m,
                Err(_) => continue,
            };
            let is_symlink = meta.file_type().is_symlink();
            let is_dir = !is_symlink && meta.is_dir();
            if is_symlink {
                // Do not follow symlinked dirs (avoids cycles).
                let target_meta = std::fs::metadata(&path).ok();
                if let Some(tm) = target_meta {
                    if tm.is_dir() {
                        continue;
                    }
                }
            }
            let entry = match fsops::entry_from_meta(&path, &meta) {
                Ok(e) => e,
                Err(_) => continue,
            };
            if entry.hidden && !opts.show_hidden {
                continue;
            }

            // Name match.
            if let Some(score) = score_name(&entry.name, query) {
                results.push(SearchResult {
                    entry,
                    kind: "name",
                    snippet: None,
                    score,
                });
                continue;
            }

            // Full-text match.
            if opts.contents && !is_dir {
                let ext = path
                    .extension()
                    .and_then(|e| e.to_str())
                    .map(|e| e.to_ascii_lowercase())
                    .unwrap_or_default();
                let is_textish = text_exts.contains(&ext.as_str())
                    || ext.is_empty()
                    || meta.len() < 64 * 1024; // small unknown files: try anyway
                if is_textish && meta.len() <= 4 * 1024 * 1024 {
                    if let Some(snippet) = contents_snippet(&path, query) {
                        results.push(SearchResult {
                            entry,
                            kind: "contents",
                            snippet: Some(snippet),
                            score: 50,
                        });
                        continue;
                    }
                }
            }

            if is_dir {
                queue.push_back(path);
            }
        }
    }

    // Rank: score desc, dirs first, then name.
    results.sort_by(|a, b| {
        b.score
            .cmp(&a.score)
            .then_with(|| b.entry.is_dir.cmp(&a.entry.is_dir))
            .then_with(|| a.entry.name.cmp(&b.entry.name))
    });
    results.truncate(opts.limit);
    (results, scanned, truncated)
}

fn contents_snippet(path: &Path, query: &str) -> Option<String> {
    let file = std::fs::File::open(path).ok()?;
    let mut reader = std::io::BufReader::new(file);
    let mut buf = Vec::new();
    reader
        .by_ref()
        .take(512 * 1024)
        .read_to_end(&mut buf)
        .ok()?;
    if buf.contains(&0) {
        return None; // binary
    }
    let text = String::from_utf8_lossy(&buf);
    let q = query.to_lowercase();
    let mut best: Option<(usize, &str)> = None;
    for line in text.lines() {
        if line.to_lowercase().contains(&q) {
            let idx = line.to_lowercase().find(&q).unwrap_or(0);
            if best.map(|(bi, _)| idx < bi).unwrap_or(true) {
                best = Some((idx, line));
            }
        }
    }
    let (idx, line) = best?;
    let start = idx.saturating_sub(60);
    let end = (idx + q.len() + 60).min(line.len());
    let snippet = if start > 0 {
        format!("…{}", &line[start..end])
    } else {
        line[start..end].to_string()
    };
    Some(snippet)
}

pub fn results_to_json(results: &[SearchResult], scanned: usize, truncated: bool) -> Json {
    let matches: Vec<Json> = results
        .iter()
        .map(|r| {
            let mut fields = entry_to_json(&r.entry);
            fields.push(("kind".to_string(), Json::from(r.kind)));
            if let Some(s) = &r.snippet {
                fields.push(("snippet".to_string(), Json::from(s.clone())));
            }
            fields.push(("score".to_string(), Json::from(r.score)));
            Json::Obj(fields)
        })
        .collect();
    Json::Obj(vec![
        ("matches".to_string(), Json::Arr(matches)),
        ("scanned".to_string(), Json::from(scanned)),
        ("truncated".to_string(), Json::from(truncated)),
    ])
}

pub fn entry_to_json(e: &Entry) -> Vec<(String, Json)> {
    vec![
        ("name".to_string(), Json::from(e.name.clone())),
        ("path".to_string(), Json::from(e.path.clone())),
        ("isDir".to_string(), Json::from(e.is_dir)),
        ("isSymlink".to_string(), Json::from(e.is_symlink)),
        ("size".to_string(), Json::from(e.size)),
        ("mtime".to_string(), Json::from(e.mtime)),
        ("mode".to_string(), Json::from(e.mode.clone())),
        ("mime".to_string(), Json::from(e.mime.clone())),
        ("hidden".to_string(), Json::from(e.hidden)),
    ]
}
