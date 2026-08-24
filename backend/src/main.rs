//! Mariner backend — a zero-dependency filesystem API server.
//!
//! The Flutter frontend (in `app/`) talks to this server over HTTP. The
//! server also serves a small demo console at `/` so the API can be tried
//! in a browser without building the Flutter app.

mod api;
mod commands;
mod config;
mod du;
mod fsops;
mod http;
mod json;
mod mime;
mod open;
mod ops;
mod places;
mod search;
mod trash;
mod webui;

use std::net::TcpListener;
use std::path::PathBuf;
use std::sync::Arc;

fn main() {
    let mut host = String::from("127.0.0.1");
    let mut port: u16 = 8787;
    let mut token: Option<String> = None;
    let mut root: Option<PathBuf> = None;

    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--host" => {
                i += 1;
                host = args.get(i).cloned().unwrap_or_default();
            }
            "--port" => {
                i += 1;
                port = args
                    .get(i)
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(8787);
            }
            "--token" => {
                i += 1;
                token = args.get(i).cloned();
            }
            "--root" => {
                i += 1;
                root = args.get(i).cloned().map(PathBuf::from);
            }
            "--help" | "-h" => {
                println!(
                    "mariner-backend {} — filesystem API server for the Mariner file manager\n\
                     \n\
                     USAGE:\n\
                     \x20 mariner-backend [--host HOST] [--port PORT] [--token TOKEN] [--root DIR]\n\
                     \n\
                     OPTIONS:\n\
                     \x20 --host HOST   bind address (default 127.0.0.1)\n\
                     \x20 --port PORT   listen port (default 8787)\n\
                     \x20 --token TOKEN require this token on every request\n\
                     \x20 --root DIR    restrict all file access to DIR\n",
                    api::VERSION
                );
                return;
            }
            other => {
                eprintln!("unknown argument: {}", other);
                std::process::exit(2);
            }
        }
        i += 1;
    }

    // Auto-generate a token when listening on a non-loopback interface and no
    // explicit token was given.
    if token.is_none() && host != "127.0.0.1" && host != "::1" && host != "localhost" {
        token = Some(generate_token());
    }

    if let Some(r) = root.clone() {
        let canon = std::fs::canonicalize(&r).unwrap_or_else(|e| {
            eprintln!("--root: cannot access {}: {}", r.display(), e);
            std::process::exit(2);
        });
        println!("root: {}", canon.display());
        root = Some(canon);
    }

    let registry = Arc::new(ops::Registry::new());
    api::init(registry.clone(), root.clone());

    let bind = format!("{}:{}", host, port);
    let listener = TcpListener::bind(&bind).unwrap_or_else(|e| {
        eprintln!("cannot bind {}: {}", bind, e);
        std::process::exit(1);
    });
    let server = http::Server::new(token.clone());

    println!("mariner-backend {} listening on http://{}", api::VERSION, bind);
    if let Some(t) = &token {
        println!("token: {} (required on every request)", t);
        println!("console: http://{}:{}/console?token={}", host, port, t);
    } else {
        println!("console: http://{}:{}/", host, port);
    }
    println!("API:     http://{}:{}/api/health", host, port);
    println!("(the Flutter frontend launches this server automatically; Ctrl+C to stop)");

    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                let server = server.clone();
                std::thread::spawn(move || {
                    let _ = server.handle_connection(stream);
                });
            }
            Err(e) => eprintln!("accept error: {}", e),
        }
    }
}

fn generate_token() -> String {
    use std::time::{SystemTime, UNIX_EPOCH};
    let mut seed = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0);
    seed ^= std::process::id() as u64;
    seed ^= (seed << 13) | (seed >> 7);
    let mut out = String::new();
    let chars: &[u8] = b"abcdefghijklmnopqrstuvwxyz0123456789";
    let mut x = seed;
    for _ in 0..24 {
        x = x.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        out.push(chars[(x >> 33) as usize % chars.len()] as char);
    }
    out
}
