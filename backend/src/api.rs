//! API routing and handlers. All routes live under `/api`; `/` serves the
//! demo web console. Requests are processed on a per-connection thread.

use std::path::PathBuf;
use std::sync::{Arc, OnceLock};

use crate::du;
use crate::fsops::{self, SortKey};
use crate::http::{Request, Response};
use crate::json::Json;
use crate::ops::{ConflictPolicy, OpStatus, Registry};
use crate::search;

pub const VERSION: &str = env!("CARGO_PKG_VERSION");

pub struct AppContext {
    pub registry: Arc<Registry>,
    pub root: Option<PathBuf>,
}

static APP: OnceLock<Arc<AppContext>> = OnceLock::new();

pub fn init(registry: Arc<Registry>, root: Option<PathBuf>) {
    let _ = APP.set(Arc::new(AppContext { registry, root }));
}

pub fn set_token(token: Option<String>) {
    crate::webui::set_token(token);
}

fn app() -> &'static AppContext {
    APP.get().expect("AppContext not initialized")
}

/// Unwrap a fallible handler step, returning the error response early.
macro_rules! try_resp {
    ($e:expr) => {
        match $e {
            Ok(v) => v,
            Err(r) => return r,
        }
    };
}

// ---------------------------------------------------------------------------
// Router
// ---------------------------------------------------------------------------

pub fn route(req: &Request) -> Response {
    if req.method == "OPTIONS" {
        return Response {
            status: 204,
            headers: Vec::new(),
            body: None,
            stream: None,
        };
    }
    let path = req.path.as_str();
    let segments: Vec<&str> = path.trim_matches('/').split('/').collect();

    // Demo console.
    if path == "/" || path == "/index.html" || path == "/console" {
        if req.method == "GET" {
            return crate::webui::console_page();
        }
        return Response::error(405, "method not allowed");
    }

    if segments.first() != Some(&"api") {
        return Response::error(404, "not found");
    }

    match (req.method.as_str(), &segments[1..]) {
        ("GET", ["health"]) => ok(Json::obj(vec![
            ("ok".to_string(), Json::from(true)),
            ("name".to_string(), Json::from("mariner-backend")),
            ("version".to_string(), Json::from(VERSION)),
            ("pid".to_string(), Json::from(std::process::id() as i64)),
            ("root".to_string(), Json::from(
                app().root.as_ref().map(|r| r.to_string_lossy().into_owned()).unwrap_or_default(),
            )),
        ])),
        ("GET", ["places"]) => {
            let mut list = crate::places::places();
            list.extend(crate::places::mounts());
            ok(Json::obj(vec![("places".to_string(), Json::Arr(list))]))
        }
        ("GET", ["list"]) => handle_list(req),
        ("GET", ["stat"]) => handle_stat(req),
        ("GET", ["trash"]) => handle_trash_list(),
        ("POST", ["trash", "restore"]) => handle_trash_restore(req),
        ("POST", ["trash", "empty"]) => handle_trash_empty(),
        ("GET", ["search"]) => handle_search_sync(req),
        ("POST", ["search"]) => handle_search_async(req),
        ("GET", ["du"]) => handle_du(req),
        ("GET", ["read"]) => handle_read(req),
        ("GET", ["file"]) => handle_file(req),
        ("GET", ["config"]) => ok(crate::config::load()),
        ("POST", ["config"]) => {
            let body = try_resp!(body_json(req));
            ok(crate::config::merge(&body))
        }
        ("GET", ["ops"]) => {
            let ops: Vec<Json> = app().registry.all().iter().map(|o| o.lock().unwrap().to_json()).collect();
            ok(Json::obj(vec![("ops".to_string(), Json::Arr(ops))]))
        }
        ("GET", ["ops", id]) => match parse_id(id) {
            Some(id) => match app().registry.get(id) {
                Some(op) => ok(op.lock().unwrap().to_json()),
                None => Response::error(404, "no such operation"),
            },
            None => Response::error(400, "bad op id"),
        },
        ("POST", ["ops", id, "cancel"]) => match parse_id(id) {
            Some(id) => {
                app().registry.cancel(id);
                ok(Json::obj(vec![("ok".to_string(), Json::from(true))]))
            }
            None => Response::error(400, "bad op id"),
        },
        ("POST", ["ops", id, "resolve"]) => match parse_id(id) {
            Some(id) => {
                let body = try_resp!(body_json(req));
                let policy = body
                    .get("conflict")
                    .and_then(|v| v.as_str())
                    .map(ConflictPolicy::parse)
                    .unwrap_or(ConflictPolicy::Skip);
                let apply_all = body.get("applyToAll").and_then(|v| v.as_bool()).unwrap_or(false);
                let found = app().registry.resolve(id, policy, apply_all);
                if found {
                    ok(Json::obj(vec![("ok".to_string(), Json::from(true))]))
                } else {
                    Response::error(404, "no such operation")
                }
            }
            None => Response::error(400, "bad op id"),
        },
        ("POST", ["mkdir"]) => handle_mkdir(req),
        ("POST", ["rename"]) => handle_rename(req),
        ("POST", ["delete"]) => handle_delete(req),
        ("POST", ["copy"]) => handle_copy(req),
        ("POST", ["move"]) => handle_move(req),
        ("POST", ["link"]) => handle_link(req),
        ("POST", ["command"]) => handle_command(req),
        ("POST", ["open"]) => handle_open(req),
        _ => Response::error(404, format!("no route for {} {}", req.method, path)),
    }
}

fn ok(value: Json) -> Response {
    Response::json(200, &value)
}

fn body_json(req: &Request) -> Result<Json, Response> {
    req.json_body()
        .map_err(|e| Response::error(400, format!("bad JSON body: {}", e)))
}

fn parse_id(s: &str) -> Option<u64> {
    s.parse().ok()
}

// ---------------------------------------------------------------------------
// Path helpers
// ---------------------------------------------------------------------------

fn resolve(raw: &str) -> Result<PathBuf, Response> {
    fsops::resolve_path(app().root.as_deref(), raw)
        .map_err(|e| Response::error(404, format!("{}: {}", e, raw)))
}

fn param_path(req: &Request, name: &str) -> Result<PathBuf, Response> {
    match req.query_param(name) {
        Some(p) => resolve(&p),
        None => Err(Response::error(400, format!("missing query param '{}'", name))),
    }
}

fn json_path(v: &Json, key: &str) -> Result<PathBuf, Response> {
    let raw = v
        .get(key)
        .and_then(|s| s.as_str())
        .ok_or_else(|| Response::error(400, format!("missing '{}'", key)))?;
    resolve(raw)
}

// ---------------------------------------------------------------------------
// Handlers
// ---------------------------------------------------------------------------

fn handle_list(req: &Request) -> Response {
    let dir = try_resp!(param_path(req, "path"));
    if !dir.is_dir() {
        return Response::error(404, "not a directory");
    }
    let show_hidden = req.query_param("hidden").map(|v| v == "1" || v == "true").unwrap_or(false);
    let key = match req.query_param("sort").as_deref() {
        Some("size") => SortKey::Size,
        Some("type") => SortKey::Type,
        Some("modified") => SortKey::Modified,
        _ => SortKey::Name,
    };
    let asc = req.query_param("asc").map(|v| v != "0" && v != "false").unwrap_or(true);
    let mut entries = match fsops::list_dir(&dir, show_hidden) {
        Ok(e) => e,
        Err(e) => return Response::error(500, format!("listing failed: {}", e)),
    };
    fsops::sort_entries(&mut entries, &key, asc);
    let entries_json: Vec<Json> = entries.iter().map(search::entry_to_json).map(Json::Obj).collect();
    let (total, free) = fsops::fs_usage(&dir).unwrap_or((0, 0));
    Response::json(
        200,
        &Json::obj(vec![
            ("ok".to_string(), Json::from(true)),
            ("path".to_string(), Json::from(dir.to_string_lossy().into_owned())),
            ("entries".to_string(), Json::Arr(entries_json)),
            ("freeBytes".to_string(), Json::from(free)),
            ("totalBytes".to_string(), Json::from(total)),
        ]),
    )
}

fn handle_stat(req: &Request) -> Response {
    let p = try_resp!(param_path(req, "path"));
    match fsops::stat_entry(&p) {
        Ok(e) => Response::json(200, &Json::Obj(search::entry_to_json(&e))),
        Err(e) => Response::error(404, format!("{}: {}", e, p.display())),
    }
}

fn handle_trash_list() -> Response {
    let items: Vec<Json> = crate::trash::list_trash()
        .iter()
        .map(|t| {
            Json::obj(vec![
                ("name".to_string(), Json::from(t.name.clone())),
                ("path".to_string(), Json::from(t.path.clone())),
                ("origPath".to_string(), Json::from(t.orig_path.clone())),
                ("deletedAt".to_string(), Json::from(t.deleted_at.clone())),
                ("size".to_string(), Json::from(t.size)),
            ])
        })
        .collect();
    ok(Json::obj(vec![("items".to_string(), Json::Arr(items))]))
}

fn handle_trash_restore(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let paths: Vec<String> = body
        .get("paths")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(|s| s.to_string()))
                .collect()
        })
        .unwrap_or_default();
    let (restored, errors) = crate::trash::restore(&paths);
    ok(Json::obj(vec![
        ("restored".to_string(), Json::Arr(restored.iter().map(|s| Json::from(s.clone())).collect())),
        ("errors".to_string(), Json::Arr(errors.iter().map(|s| Json::from(s.clone())).collect())),
    ]))
}

fn handle_trash_empty() -> Response {
    let reg = app().registry.clone();
    let op_id = reg.start("empty-trash");
    std::thread::spawn(move || {
        match crate::trash::empty_trash() {
            Ok(n) => {
                reg.set_result(op_id, Json::obj(vec![("removed".to_string(), Json::from(n))]));
                reg.finish(op_id, OpStatus::Done, None);
            }
            Err(e) => reg.finish(op_id, OpStatus::Error, Some(&e.to_string())),
        }
    });
    ok(Json::obj(vec![
        ("ok".to_string(), Json::from(true)),
        ("opId".to_string(), Json::from(op_id)),
    ]))
}

fn handle_mkdir(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let p = try_resp!(json_path(&body, "path"));
    match fsops::mkdir(&p) {
        Ok(_) => ok(Json::obj(vec![
            ("ok".to_string(), Json::from(true)),
            ("path".to_string(), Json::from(p.to_string_lossy().into_owned())),
        ])),
        Err(e) => Response::error(409, format!("could not create folder: {}", e)),
    }
}

fn handle_rename(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let from = try_resp!(json_path(&body, "from"));
    let to = try_resp!(json_path(&body, "to"));
    if !from.exists() {
        return Response::error(404, "source does not exist");
    }
    if to.exists() {
        return Response::error(409, "a file with that name already exists");
    }
    if let Some(parent) = to.parent() {
        if !parent.as_os_str().is_empty() && !parent.is_dir() {
            return Response::error(409, "destination folder does not exist");
        }
    }
    match fsops::rename(&from, &to) {
        Ok(_) => ok(Json::obj(vec![
            ("ok".to_string(), Json::from(true)),
            ("from".to_string(), Json::from(from.to_string_lossy().into_owned())),
            ("to".to_string(), Json::from(to.to_string_lossy().into_owned())),
        ])),
        Err(e) => Response::error(409, format!("rename failed: {}", e)),
    }
}

fn handle_delete(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let paths: Vec<PathBuf> = match body.get("paths").and_then(|v| v.as_array()) {
        Some(arr) => {
            let mut out = Vec::new();
            for v in arr {
                if let Some(s) = v.as_str() {
                    if let Ok(p) = resolve(s) {
                        out.push(p);
                    }
                }
            }
            out
        }
        None => return Response::error(400, "missing 'paths'"),
    };
    if paths.is_empty() {
        return Response::error(400, "no paths given");
    }
    let to_trash = body.get("trash").and_then(|v| v.as_bool()).unwrap_or(true);
    let reg = app().registry.clone();
    let op_id = reg.start(if to_trash { "trash" } else { "delete" });
    std::thread::spawn(move || {
        match fsops::delete_paths(&paths, to_trash, Some(&reg), op_id) {
            Ok(summary) => {
                if reg.is_cancelled(op_id) {
                    reg.finish(op_id, OpStatus::Cancelled, None);
                    return;
                }
                reg.set_result(
                    op_id,
                    Json::obj(vec![
                        ("deleted".to_string(), Json::from(summary.deleted)),
                        (
                            "names".to_string(),
                            Json::Arr(summary.deleted_names.iter().map(|n| Json::from(n.clone())).collect()),
                        ),
                        (
                            "errors".to_string(),
                            Json::Arr(summary.errors.iter().map(|n| Json::from(n.clone())).collect()),
                        ),
                    ]),
                );
                reg.finish(op_id, OpStatus::Done, None);
            }
            Err(e) => reg.finish(op_id, OpStatus::Error, Some(&e.to_string())),
        }
    });
    ok(Json::obj(vec![
        ("ok".to_string(), Json::from(true)),
        ("opId".to_string(), Json::from(op_id)),
    ]))
}

fn handle_copy(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let (sources, dest, policy) = try_resp!(parse_sources_dest(&body));
    let apply_all = policy != ConflictPolicy::Ask;
    let reg = app().registry.clone();
    let op_id = reg.start("copy");
    std::thread::spawn(move || {
        match fsops::copy_into(&sources, &dest, Some(&reg), op_id, policy, apply_all) {
            Ok(_) => {
                if reg.is_cancelled(op_id) {
                    reg.finish(op_id, OpStatus::Cancelled, None);
                } else {
                    reg.finish(op_id, OpStatus::Done, None);
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {
                reg.finish(op_id, OpStatus::Cancelled, None);
            }
            Err(e) => reg.finish(op_id, OpStatus::Error, Some(&e.to_string())),
        }
    });
    ok(Json::obj(vec![
        ("ok".to_string(), Json::from(true)),
        ("opId".to_string(), Json::from(op_id)),
    ]))
}

fn handle_move(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let (sources, dest, policy) = try_resp!(parse_sources_dest(&body));
    let apply_all = policy != ConflictPolicy::Ask;
    let reg = app().registry.clone();
    let op_id = reg.start("move");
    std::thread::spawn(move || {
        match fsops::move_into(&sources, &dest, Some(&reg), op_id, policy, apply_all) {
            Ok(_) => {
                if reg.is_cancelled(op_id) {
                    reg.finish(op_id, OpStatus::Cancelled, None);
                } else {
                    reg.finish(op_id, OpStatus::Done, None);
                }
            }
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {
                reg.finish(op_id, OpStatus::Cancelled, None);
            }
            Err(e) => reg.finish(op_id, OpStatus::Error, Some(&e.to_string())),
        }
    });
    ok(Json::obj(vec![
        ("ok".to_string(), Json::from(true)),
        ("opId".to_string(), Json::from(op_id)),
    ]))
}

fn parse_sources_dest(body: &Json) -> Result<(Vec<PathBuf>, PathBuf, ConflictPolicy), Response> {
    let mut sources = Vec::new();
    match body.get("sources").and_then(|v| v.as_array()) {
        Some(arr) => {
            for v in arr {
                if let Some(s) = v.as_str() {
                    if let Ok(p) = resolve(s) {
                        sources.push(p);
                    }
                }
            }
        }
        None => return Err(Response::error(400, "missing 'sources'")),
    }
    if sources.is_empty() {
        return Err(Response::error(400, "no sources given"));
    }
    let dest = json_path(body, "dest")?;
    let policy = body
        .get("conflict")
        .and_then(|v| v.as_str())
        .map(ConflictPolicy::parse)
        .unwrap_or(ConflictPolicy::Ask);
    Ok((sources, dest, policy))
}

fn handle_link(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let target = try_resp!(json_path(&body, "path"));
    let dest_dir = try_resp!(json_path(&body, "destDir"));
    let name = target
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default();
    let mut link_path = dest_dir.join(format!("Link to {}", name));
    let mut n = 1;
    while link_path.exists() {
        link_path = dest_dir.join(format!("Link to {} ({})", name, n));
        n += 1;
    }
    match fsops::create_symlink(&target, &link_path) {
        Ok(_) => ok(Json::obj(vec![
            ("ok".to_string(), Json::from(true)),
            ("path".to_string(), Json::from(link_path.to_string_lossy().into_owned())),
        ])),
        Err(e) => Response::error(409, format!("could not create link: {}", e)),
    }
}

fn handle_search_sync(req: &Request) -> Response {
    let root = try_resp!(param_path(req, "path"));
    let q = req.query_param("q").unwrap_or_default();
    let contents = req.query_param("contents").map(|v| v == "1" || v == "true").unwrap_or(false);
    let limit = req.query_param("limit").and_then(|v| v.parse().ok()).unwrap_or(300);
    let show_hidden = req.query_param("hidden").map(|v| v == "1" || v == "true").unwrap_or(false);
    let opts = search::SearchOptions {
        query: q,
        contents,
        limit,
        max_scanned: 200_000,
        show_hidden,
    };
    let (results, scanned, truncated) = search::search(&root, &opts);
    let mut json = search::results_to_json(&results, scanned, truncated);
    if let Json::Obj(ref mut fields) = json {
        fields.push(("root".to_string(), Json::from(root.to_string_lossy().into_owned())));
    }
    ok(json)
}

fn handle_search_async(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let root = try_resp!(json_path(&body, "path"));
    let q = body.get("q").and_then(|v| v.as_str()).unwrap_or("").to_string();
    let contents = body.get("contents").and_then(|v| v.as_bool()).unwrap_or(false);
    let limit = body.get("limit").and_then(|v| v.as_num()).map(|n| n as usize).unwrap_or(300);
    let show_hidden = body.get("hidden").and_then(|v| v.as_bool()).unwrap_or(false);
    let reg = app().registry.clone();
    let op_id = reg.start("search");
    std::thread::spawn(move || {
        let opts = search::SearchOptions {
            query: q,
            contents,
            limit,
            max_scanned: 200_000,
            show_hidden,
        };
        let (results, scanned, truncated) = search::search(&root, &opts);
        let mut json = search::results_to_json(&results, scanned, truncated);
        if let Json::Obj(ref mut fields) = json {
            fields.push(("root".to_string(), Json::from(root.to_string_lossy().into_owned())));
        }
        reg.set_result(op_id, json);
        reg.finish(op_id, OpStatus::Done, None);
    });
    ok(Json::obj(vec![
        ("ok".to_string(), Json::from(true)),
        ("opId".to_string(), Json::from(op_id)),
    ]))
}

fn handle_du(req: &Request) -> Response {
    let root = try_resp!(param_path(req, "path"));
    if !root.is_dir() {
        return Response::error(404, "not a directory");
    }
    let (node, total, items) = du::scan(&root);
    ok(Json::obj(vec![
        ("path".to_string(), Json::from(root.to_string_lossy().into_owned())),
        ("total".to_string(), Json::from(total)),
        ("items".to_string(), Json::from(items)),
        ("tree".to_string(), du::node_to_json(&node)),
    ]))
}

fn handle_read(req: &Request) -> Response {
    let p = try_resp!(param_path(req, "path"));
    let meta = match std::fs::metadata(&p) {
        Ok(m) => m,
        Err(e) => return Response::error(404, format!("{}", e)),
    };
    if meta.is_dir() {
        return Response::error(400, "is a directory");
    }
    let max = req
        .query_param("max")
        .and_then(|v| v.parse::<usize>().ok())
        .unwrap_or(1024 * 1024);
    let mime = crate::mime::mime_of(&p, false);
    let is_text = mime.starts_with("text/")
        || mime.contains("json")
        || mime.contains("xml")
        || mime.contains("javascript")
        || mime.contains("typescript")
        || mime.contains("shellscript")
        || mime.contains("yaml")
        || mime.contains("toml")
        || mime.contains("x-");
    if !is_text {
        return ok(Json::obj(vec![
            ("binary".to_string(), Json::from(true)),
            ("mime".to_string(), Json::from(mime)),
            ("size".to_string(), Json::from(meta.len())),
        ]));
    }
    let mut data = Vec::new();
    let mut f = match std::fs::File::open(&p) {
        Ok(f) => f,
        Err(e) => return Response::error(500, format!("{}", e)),
    };
    use std::io::Read;
    let n = f.by_ref().take(max as u64 + 1).read_to_end(&mut data).unwrap_or(0);
    let truncated = n > max;
    if truncated {
        data.truncate(max);
    }
    // Decode as UTF-8, lossily.
    let text = String::from_utf8_lossy(&data).into_owned();
    ok(Json::obj(vec![
        ("binary".to_string(), Json::from(false)),
        ("mime".to_string(), Json::from(mime)),
        ("size".to_string(), Json::from(meta.len())),
        ("truncated".to_string(), Json::from(truncated)),
        ("text".to_string(), Json::from(text)),
    ]))
}

fn handle_file(req: &Request) -> Response {
    let p = try_resp!(param_path(req, "path"));
    let meta = match std::fs::metadata(&p) {
        Ok(m) => m,
        Err(e) => return Response::error(404, format!("{}", e)),
    };
    if meta.is_dir() {
        return Response::error(400, "is a directory");
    }
    let max = req
        .query_param("max")
        .and_then(|v| v.parse::<u64>().ok())
        .unwrap_or(64 * 1024 * 1024);
    if meta.len() > max {
        return Response::error(413, "file too large to stream");
    }
    match std::fs::read(&p) {
        Ok(data) => {
            let mime = crate::mime::mime_of(&p, false);
            Response::bytes(200, &mime, data)
        }
        Err(e) => Response::error(500, format!("{}", e)),
    }
}

fn handle_command(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let cwd = try_resp!(json_path(&body, "cwd"));
    let command = body
        .get("command")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    if command.trim().is_empty() {
        return Response::error(400, "empty command");
    }
    if !cwd.is_dir() {
        return Response::error(400, "cwd is not a directory");
    }
    Response {
        status: 200,
        headers: vec![("Content-Type".to_string(), "text/plain; charset=utf-8".to_string())],
        body: None,
        stream: Some(Box::new(move |stream| {
            crate::commands::run_and_stream(stream, &cwd, &command)
        })),
    }
}

fn handle_open(req: &Request) -> Response {
    let body = try_resp!(body_json(req));
    let p = try_resp!(json_path(&body, "path"));
    match crate::open::open_path(&p) {
        Ok(_) => ok(Json::obj(vec![("ok".to_string(), Json::from(true))])),
        Err(e) => Response::error(500, format!("open failed: {}", e)),
    }
}
