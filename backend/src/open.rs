//! "Open with the default application" via the platform's opener.

use std::path::Path;

pub fn open_path(path: &Path) -> std::io::Result<()> {
    #[cfg(target_os = "linux")]
    {
        // Prefer xdg-open; fall back to gio/gvfs-open.
        let xdg = std::process::Command::new("xdg-open")
            .arg(path)
            .spawn();
        match xdg {
            Ok(mut child) => {
                let _ = child.wait();
                return Ok(());
            }
            Err(_) => {}
        }
        for opener in ["gio", "gvfs-open"] {
            if let Ok(mut child) = std::process::Command::new(opener)
                .arg("open")
                .arg(path)
                .spawn()
            {
                let _ = child.wait();
                return Ok(());
            }
        }
        Err(std::io::Error::new(
            std::io::ErrorKind::NotFound,
            "no opener found (xdg-open missing)",
        ))
    }

    #[cfg(target_os = "macos")]
    {
        let mut child = std::process::Command::new("open").arg(path).spawn()?;
        let _ = child.wait();
        Ok(())
    }

    #[cfg(target_os = "windows")]
    {
        // `cmd /c start "" <path>` — quotes handled by cmd.
        let _ = std::process::Command::new("cmd")
            .args(["/c", "start", "", path.to_string_lossy().as_ref()])
            .spawn()?;
        Ok(())
    }

    #[cfg(not(any(target_os = "linux", target_os = "macos", target_os = "windows")))]
    {
        Err(std::io::Error::new(
            std::io::ErrorKind::Unsupported,
            "opening files is unsupported on this platform",
        ))
    }
}
