//! Shell command runner: runs `sh -c <command>` in a folder and streams the
//! merged output back over a chunked HTTP response.

use std::io::BufRead;
use std::net::TcpStream;
use std::path::Path;
use std::process::{Command, Stdio};

use crate::http::{end_chunks, write_chunk};

pub fn run_and_stream(
    stream: &mut TcpStream,
    cwd: &Path,
    command: &str,
) -> std::io::Result<()> {
    let mut child = Command::new("sh")
        .arg("-c")
        .arg(command)
        .current_dir(cwd)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;

    let stdout = child.stdout.take().unwrap();
    let stderr = child.stderr.take().unwrap();

    // Merge both pipes into one line stream.
    let out_reader = std::io::BufReader::new(stdout);
    let err_reader = std::io::BufReader::new(stderr);

    let mut out_lines = out_reader.lines();
    let mut err_lines = err_reader.lines();
    let mut out_done = false;
    let mut err_done = false;

    // Interleave lines from both pipes. This is single-threaded so a
    // chatty stderr could starve stdout; acceptable for a local tool.
    loop {
        if !out_done {
            match out_lines.next() {
                Some(Ok(line)) => {
                    let chunk = format!("{}\n", line);
                    write_chunk(stream, chunk.as_bytes())?;
                    continue;
                }
                _ => out_done = true,
            }
        }
        if !err_done {
            match err_lines.next() {
                Some(Ok(line)) => {
                    let chunk = format!("{}\n", line);
                    write_chunk(stream, chunk.as_bytes())?;
                    continue;
                }
                _ => err_done = true,
            }
        }
        if out_done && err_done {
            break;
        }
    }

    let status = child.wait()?;
    let code = status.code().unwrap_or(-1);
    let tail = if status.success() {
        format!("\n[finished: exit code {}]\n", code)
    } else {
        format!("\n[exited with code {}]\n", code)
    };
    write_chunk(stream, tail.as_bytes())?;
    end_chunks(stream)?;
    Ok(())
}
