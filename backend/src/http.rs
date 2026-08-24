//! Minimal HTTP/1.1 server (std only): request parsing, response writing,
//! keep-alive and chunked streaming.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpStream;

pub const MAX_BODY: usize = 32 * 1024 * 1024;

#[derive(Debug, Clone)]
pub struct Request {
    pub method: String,
    pub path: String,
    pub query: Vec<(String, String)>,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Request {
    pub fn query_param(&self, name: &str) -> Option<String> {
        self.query
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.clone())
    }

    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.as_str())
    }

    /// Parse a JSON body; returns the parsed value or an error string.
    pub fn json_body(&self) -> Result<crate::json::Json, String> {
        let s = std::str::from_utf8(&self.body).map_err(|_| "body is not UTF-8".to_string())?;
        crate::json::parse(s)
    }
}

pub struct Response {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    /// Fixed body (sent with Content-Length).
    pub body: Option<Vec<u8>>,
    /// Streaming writer: called with the stream after headers are sent.
    pub stream: Option<Box<dyn FnOnce(&mut TcpStream) -> std::io::Result<()> + Send>>,
}

impl Response {
    pub fn json(status: u16, value: &crate::json::Json) -> Response {
        let body = format!("{}", value).into_bytes();
        Response {
            status,
            headers: vec![
                ("Content-Type".to_string(), "application/json; charset=utf-8".to_string()),
            ],
            body: Some(body),
            stream: None,
        }
    }

    pub fn bytes(status: u16, content_type: &str, data: Vec<u8>) -> Response {
        Response {
            status,
            headers: vec![("Content-Type".to_string(), content_type.to_string())],
            body: Some(data),
            stream: None,
        }
    }

    pub fn error(status: u16, message: impl Into<String>) -> Response {
        Response::json(
            status,
            &crate::obj! {
                "ok" => false,
                "error" => message.into(),
            },
        )
    }
}

#[derive(Clone)]
pub struct Server {
    pub token: Option<String>,
}

impl Server {
    pub fn new(token: Option<String>) -> Server {
        Server { token }
    }

    pub fn handle_connection(&self, mut stream: TcpStream) -> std::io::Result<()> {
        let _ = stream.set_read_timeout(Some(std::time::Duration::from_secs(60)));
        let _ = stream.set_write_timeout(Some(std::time::Duration::from_secs(120)));
        let mut reader = BufReader::new(stream.try_clone()?);

        loop {
            // Read one request.
            let mut request_line = String::new();
            match reader.read_line(&mut request_line) {
                Ok(0) => return Ok(()), // EOF: client closed
                Ok(_) => {}
                Err(e) => {
                    if e.kind() == std::io::ErrorKind::WouldBlock
                        || e.kind() == std::io::ErrorKind::TimedOut
                    {
                        return Ok(()); // idle keep-alive: drop
                    }
                    return Err(e);
                }
            }
            if request_line.trim().is_empty() {
                continue; // stray CRLF
            }

            let mut headers: Vec<(String, String)> = Vec::new();
            loop {
                let mut line = String::new();
                if reader.read_line(&mut line)? == 0 {
                    return Ok(());
                }
                let trimmed = line.trim_end();
                if trimmed.is_empty() {
                    break;
                }
                if let Some((k, v)) = trimmed.split_once(':') {
                    headers.push((k.trim().to_string(), v.trim().to_string()));
                }
            }

            // Parse request line: METHOD SP PATH SP HTTP/x.y
            let parts: Vec<&str> = request_line.trim().split_whitespace().collect();
            if parts.len() < 3 {
                return Ok(());
            }
            let method = parts[0].to_string();
            let target = parts[1];
            let keep_alive = parts[2] == "HTTP/1.1"
                && headers
                    .iter()
                    .find(|(k, _)| k.eq_ignore_ascii_case("connection"))
                    .map(|(_, v)| !v.eq_ignore_ascii_case("close"))
                    .unwrap_or(true);

            // Split target into path + query.
            let (raw_path, query_str) = match target.split_once('?') {
                Some((p, q)) => (p, q),
                None => (target, ""),
            };
            let path = percent_decode(raw_path);
            let query: Vec<(String, String)> = if query_str.is_empty() {
                Vec::new()
            } else {
                query_str
                    .split('&')
                    .filter_map(|pair| {
                        let (k, v) = match pair.split_once('=') {
                            Some((k, v)) => (k, v),
                            None => (pair, ""),
                        };
                        Some((percent_decode(k), percent_decode(v)))
                    })
                    .collect()
            };

            // Body.
            let mut body: Vec<u8> = Vec::new();
            if let Some(len_str) = headers.iter().find(|(k, _)| k.eq_ignore_ascii_case("content-length")) {
                if let Ok(len) = len_str.1.parse::<usize>() {
                    if len > MAX_BODY {
                        self.respond(
                            &mut stream,
                            Response::error(413, "request body too large"),
                            keep_alive,
                        )?;
                        return Ok(());
                    }
                    body.resize(len, 0);
                    reader.read_exact(&mut body)?;
                }
            }

            let request = Request {
                method,
                path,
                query,
                headers,
                body,
            };

            // Token check (when configured). The demo console page itself is
            // public so the live preview works; the token is embedded in it.
            let is_console = request.path == "/"
                || request.path == "/index.html"
                || request.path == "/console";
            if let Some(token) = &self.token {
                let ok = is_console
                    || request.query_param("token").as_deref() == Some(token.as_str())
                    || request
                        .header("authorization")
                        .map(|h| h.trim_start().strip_prefix("Bearer ").map(|t| t == token))
                        .flatten()
                        .unwrap_or(false);
                if !ok {
                    self.respond(
                        &mut stream,
                        Response::error(401, "missing or invalid token"),
                        keep_alive,
                    )?;
                    return Ok(());
                }
            }

            let response = self.route(&request);
            let streaming = response.stream.is_some();
            self.respond(&mut stream, response, keep_alive)?;
            if streaming {
                // The streaming writer owns the socket until it finishes.
                return Ok(());
            }
            if !keep_alive {
                return Ok(());
            }
        }
    }

    fn route(&self, request: &Request) -> Response {
        crate::api::route(request)
    }

    fn respond(
        &self,
        stream: &mut TcpStream,
        mut response: Response,
        keep_alive: bool,
    ) -> std::io::Result<()> {
        let status_text = match response.status {
            200 => "OK",
            201 => "Created",
            204 => "No Content",
            400 => "Bad Request",
            401 => "Unauthorized",
            404 => "Not Found",
            409 => "Conflict",
            413 => "Payload Too Large",
            500 => "Internal Server Error",
            _ => "Status",
        };
        let mut head = format!(
            "HTTP/1.1 {} {}\r\n",
            response.status, status_text
        );
        head.push_str("Access-Control-Allow-Origin: *\r\n");
        head.push_str("Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n");
        head.push_str("Access-Control-Allow-Headers: Content-Type, Authorization\r\n");
        head.push_str("Access-Control-Max-Age: 86400\r\n");
        head.push_str(if keep_alive {
            "Connection: keep-alive\r\n"
        } else {
            "Connection: close\r\n"
        });

        if let Some(writer) = response.stream.take() {
            head.push_str("Transfer-Encoding: chunked\r\n");
            for (k, v) in &response.headers {
                head.push_str(&format!("{}: {}\r\n", k, v));
            }
            head.push_str("\r\n");
            stream.write_all(head.as_bytes())?;
            stream.flush()?;
            writer(stream)?;
            return Ok(());
        }

        match response.body.take() {
            Some(body) => {
                head.push_str(&format!("Content-Length: {}\r\n", body.len()));
                for (k, v) in &response.headers {
                    head.push_str(&format!("{}: {}\r\n", k, v));
                }
                head.push_str("\r\n");
                stream.write_all(head.as_bytes())?;
                stream.write_all(&body)?;
                stream.flush()?;
            }
            None => {
                head.push_str("Content-Length: 0\r\n");
                for (k, v) in &response.headers {
                    head.push_str(&format!("{}: {}\r\n", k, v));
                }
                head.push_str("\r\n");
                stream.write_all(head.as_bytes())?;
                stream.flush()?;
            }
        }
        Ok(())
    }
}

/// Write a chunk to a chunked-encoded stream.
pub fn write_chunk(stream: &mut TcpStream, data: &[u8]) -> std::io::Result<()> {
    write!(stream, "{:x}\r\n", data.len())?;
    stream.write_all(data)?;
    stream.write_all(b"\r\n")?;
    stream.flush()?;
    Ok(())
}

pub fn end_chunks(stream: &mut TcpStream) -> std::io::Result<()> {
    stream.write_all(b"0\r\n\r\n")?;
    stream.flush()?;
    Ok(())
}

/// Percent-decode a URL path or query component.
fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' if i + 2 < bytes.len() => {
                let hi = hex_val(bytes.get(i + 1));
                let lo = hex_val(bytes.get(i + 2));
                if let (Some(h), Some(l)) = (hi, lo) {
                    out.push((h << 4) | l);
                    i += 3;
                } else {
                    out.push(bytes[i]);
                    i += 1;
                }
            }
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            b => {
                out.push(b);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: Option<&u8>) -> Option<u8> {
    match b {
        Some(b'0'..=b'9') => Some(b.unwrap() - b'0'),
        Some(b'a'..=b'f') => Some(b.unwrap() - b'a' + 10),
        Some(b'A'..=b'F') => Some(b.unwrap() - b'A' + 10),
        _ => None,
    }
}

/// URL-encode a string (for query values and trash info files).
pub fn url_encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.as_bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(*b as char)
            }
            _ => out.push_str(&format!("%{:02X}", b)),
        }
    }
    out
}
