//! MIME type detection: extension table plus light magic-byte sniffing.

use std::path::Path;

pub fn mime_of(path: &Path, is_dir: bool) -> String {
    if is_dir {
        return "inode/directory".to_string();
    }
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| e.to_ascii_lowercase())
        .unwrap_or_default();

    // Magic-byte sniffing for extensionless or common binary files.
    if let Ok(mut f) = std::fs::File::open(path) {
        use std::io::Read;
        let mut head = [0u8; 16];
        let n = f.read(&mut head).unwrap_or(0);
        let h = &head[..n];
        if n >= 8 && h.starts_with(b"\x89PNG\r\n\x1a\n") {
            return "image/png".to_string();
        }
        if n >= 3 && (h.starts_with(b"\xff\xd8\xff")) {
            return "image/jpeg".to_string();
        }
        if n >= 6 && (h.starts_with(b"GIF87a") || h.starts_with(b"GIF89a")) {
            return "image/gif".to_string();
        }
        if n >= 4 && h.starts_with(b"%PDF") {
            return "application/pdf".to_string();
        }
        if n >= 4 && (h.starts_with(b"PK\x03\x04") || h.starts_with(b"PK\x05\x06")) {
            return "application/zip".to_string();
        }
        if n >= 8 && h.starts_with(b"\x1f\x8b") {
            return "application/gzip".to_string();
        }
        if n >= 4 && (h.starts_with(b"OggS")) {
            return "audio/ogg".to_string();
        }
        if n >= 12 && h.starts_with(b"RIFF") && &h[8..12] == b"WEBP" {
            return "image/webp".to_string();
        }
        if n >= 4 && h.starts_with(b"\x00\x00\x01\x00") {
            return "image/x-icon".to_string();
        }
    }

    match ext.as_str() {
        // images
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        "bmp" => "image/bmp",
        "ico" => "image/x-icon",
        "avif" => "image/avif",
        "tif" | "tiff" => "image/tiff",
        // video
        "mp4" | "m4v" => "video/mp4",
        "mkv" => "video/x-matroska",
        "webm" => "video/webm",
        "avi" => "video/x-msvideo",
        "mov" => "video/quicktime",
        "ogv" => "video/ogg",
        "wmv" => "video/x-ms-wmv",
        "flv" => "video/x-flv",
        "mpg" | "mpeg" => "video/mpeg",
        // audio
        "mp3" => "audio/mpeg",
        "wav" => "audio/wav",
        "ogg" | "oga" => "audio/ogg",
        "flac" => "audio/flac",
        "m4a" => "audio/mp4",
        "aac" => "audio/aac",
        "opus" => "audio/opus",
        "mid" | "midi" => "audio/midi",
        // text / code
        "txt" | "text" | "log" => "text/plain",
        "md" | "markdown" => "text/markdown",
        "json" => "application/json",
        "yaml" | "yml" => "application/yaml",
        "toml" => "application/toml",
        "xml" => "application/xml",
        "html" | "htm" => "text/html",
        "css" => "text/css",
        "js" | "mjs" | "cjs" => "application/javascript",
        "ts" | "tsx" => "application/typescript",
        "py" => "text/x-python",
        "rs" => "text/x-rust",
        "c" | "h" => "text/x-c",
        "cpp" | "cc" | "cxx" | "hpp" => "text/x-c++",
        "java" => "text/x-java",
        "go" => "text/x-go",
        "rb" => "text/x-ruby",
        "sh" | "bash" | "zsh" | "fish" => "application/x-shellscript",
        "conf" | "ini" | "cfg" => "text/plain",
        "csv" | "tsv" => "text/csv",
        "sql" => "text/x-sql",
        "php" => "text/x-php",
        "swift" => "text/x-swift",
        "kt" | "kts" => "text/x-kotlin",
        "lua" => "text/x-lua",
        "pl" => "text/x-perl",
        "dart" => "text/x-dart",
        // archives
        "zip" => "application/zip",
        "tar" => "application/x-tar",
        "gz" | "tgz" => "application/gzip",
        "bz2" | "tbz2" => "application/x-bzip2",
        "xz" | "txz" => "application/x-xz",
        "7z" => "application/x-7z-compressed",
        "rar" => "application/vnd.rar",
        "deb" => "application/vnd.debian.binary-package",
        "rpm" => "application/x-rpm",
        "apk" => "application/vnd.android.package-archive",
        "iso" => "application/x-iso9660-image",
        // office
        "pdf" => "application/pdf",
        "doc" => "application/msword",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls" => "application/vnd.ms-excel",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "ppt" => "application/vnd.ms-powerpoint",
        "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "odt" => "application/vnd.oasis.opendocument.text",
        "ods" => "application/vnd.oasis.opendocument.spreadsheet",
        "odp" => "application/vnd.oasis.opendocument.presentation",
        "epub" => "application/epub+zip",
        // executables
        "exe" => "application/x-msdownload",
        "msi" => "application/x-msi",
        "appimage" => "application/x-appimage",
        "desktop" => "application/x-desktop",
        _ => "application/octet-stream",
    }
    .to_string()
}

/// Best-effort human-readable type label for list views.
#[allow(dead_code)]
pub fn type_label(mime: &str) -> String {
    match mime {
        "inode/directory" => "Folder".to_string(),
        "application/octet-stream" => "Binary".to_string(),
        "application/x-desktop" => "Application".to_string(),
        "application/x-shellscript" => "Shell script".to_string(),
        _ => {
            let mut parts = mime.split('/');
            match (parts.next(), parts.next()) {
                (Some(cat), Some(sub)) => {
                    let sub = sub.replace("x-", "");
                    let label = sub.replace('-', " ").replace('+', " ");
                    if let Some(first) = label.chars().next() {
                        let mut out = String::new();
                        out.extend(first.to_uppercase());
                        out.push_str(&label[first.len_utf8()..]);
                        out
                    } else {
                        cat.to_string()
                    }
                }
                _ => mime.to_string(),
            }
        }
    }
}
